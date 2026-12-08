$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$upstreamJsonPath = Join-Path $repoRoot 'openzl-upstream.json'
$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("openzl-sync-" + [Guid]::NewGuid().ToString('N'))

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Write-Utf8Lf {
    param([string]$Path, [string]$Content)
    $normalized = $Content -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($Path, $normalized, $utf8NoBom)
}

function Invoke-Git {
    param([string[]]$Arguments)
    & git @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "git $($Arguments -join ' ') failed with exit code $LASTEXITCODE"
    }
}

function Sync-DirectoryExcludingCsproj {
    param(
        [string]$SourceDir,
        [string]$DestDir
    )

    # Remove existing files except .csproj so deleted upstream files don't linger
    Get-ChildItem -Path $DestDir -Recurse -File | Where-Object { $_.Extension -ne '.csproj' } | Remove-Item -Force

    # Remove now-empty subdirectories
    Get-ChildItem -Path $DestDir -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
        if (-not (Get-ChildItem -Path $_.FullName -Force)) {
            Remove-Item -Path $_.FullName -Force
        }
    }

    # Copy all upstream files except .csproj
    $sourceFull = (Resolve-Path $SourceDir).Path
    Get-ChildItem -Path $sourceFull -Recurse -File | Where-Object { $_.Extension -ne '.csproj' } | ForEach-Object {
        $relative = $_.FullName.Substring($sourceFull.Length).TrimStart('\', '/')
        $target = Join-Path $DestDir $relative
        $targetDir = Split-Path -Parent $target
        if (-not (Test-Path $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        $content = [System.IO.File]::ReadAllText($_.FullName)
        Write-Utf8Lf -Path $target -Content $content
    }
}

function Sync-PackageVersion {
    param(
        [string]$SourceCsproj,
        [string]$DestCsproj,
        [string]$PackageName
    )
    $srcContent = Get-Content -Path $SourceCsproj -Raw
    $m = [regex]::Match($srcContent, "<PackageReference\s+Include=`"$([regex]::Escape($PackageName))`"\s+Version=`"([^`"]+)`"")
    if (-not $m.Success) { return }

    $upstreamVersion = $m.Groups[1].Value
    $destContent = Get-Content -Path $DestCsproj -Raw
    $updated = [regex]::Replace(
        $destContent,
        "(<PackageReference\s+Include=`"$([regex]::Escape($PackageName))`"\s+Version=`")([^`"]+)(`")",
        "`${1}$upstreamVersion`${3}"
    )
    if ($updated -ne $destContent) {
        Write-Utf8Lf -Path $DestCsproj -Content $updated
        Write-Host "Updated $PackageName version in $(Split-Path -Leaf $DestCsproj) to $upstreamVersion"
    }
}

New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
try {
    # 1. Sync pinned facebook/openzl commit from soenneker.openzl.runner
    $runnerDir = Join-Path $tempRoot 'runner'
    Write-Host 'Cloning soenneker/soenneker.openzl.runner...'
    Invoke-Git @('clone', '--depth', '1', 'https://github.com/soenneker/soenneker.openzl.runner.git', $runnerDir)
    $runnerSha = (& git -C $runnerDir rev-parse HEAD).Trim()

    $constantsContent = Get-Content -Path (Join-Path $runnerDir 'src/Soenneker.OpenZl.Runner/Constants.cs') -Raw
    $repoMatch = [regex]::Match($constantsContent, 'public\s+const\s+string\s+Repository\s*=\s*"([^"]+)"')
    $revMatch = [regex]::Match($constantsContent, 'public\s+const\s+string\s+Revision\s*=\s*"([^"]+)"')
    if (-not $repoMatch.Success -or -not $revMatch.Success) {
        throw 'Could not parse Repository/Revision from soenneker.openzl.runner Constants.cs.'
    }
    $openZlRepo = $repoMatch.Groups[1].Value
    $openZlRev = $revMatch.Groups[1].Value

    # 2. Sync C# sources and tests from soenneker.openzl.util
    $utilDir = Join-Path $tempRoot 'util'
    Write-Host 'Cloning soenneker/soenneker.openzl.util...'
    Invoke-Git @('clone', '--depth', '1', 'https://github.com/soenneker/soenneker.openzl.util.git', $utilDir)
    $utilSha = (& git -C $utilDir rev-parse HEAD).Trim()

    Sync-DirectoryExcludingCsproj `
        -SourceDir (Join-Path $utilDir 'src/Soenneker.OpenZl.Util') `
        -DestDir (Join-Path $repoRoot 'src/FuzzyOctopus.OpenZl.Util')

    Sync-DirectoryExcludingCsproj `
        -SourceDir (Join-Path $utilDir 'test/Soenneker.OpenZl.Util.Tests') `
        -DestDir (Join-Path $repoRoot 'test/FuzzyOctopus.OpenZl.Util.Tests')

    # Keep shared NuGet dependency versions aligned with upstream
    Sync-PackageVersion `
        -SourceCsproj (Join-Path $utilDir 'src/Soenneker.OpenZl.Util/Soenneker.OpenZl.Util.csproj') `
        -DestCsproj (Join-Path $repoRoot 'src/FuzzyOctopus.OpenZl.Util/FuzzyOctopus.OpenZl.Util.csproj') `
        -PackageName 'Soenneker.Gen.EnumValues'

    Sync-PackageVersion `
        -SourceCsproj (Join-Path $utilDir 'test/Soenneker.OpenZl.Util.Tests/Soenneker.OpenZl.Util.Tests.csproj') `
        -DestCsproj (Join-Path $repoRoot 'test/FuzzyOctopus.OpenZl.Util.Tests/FuzzyOctopus.OpenZl.Util.Tests.csproj') `
        -PackageName 'TUnit'

    # 3. Re-apply Windows ARM64 support patch to OpenZlUtil.cs
    $openZlUtilPath = Join-Path $repoRoot 'src/FuzzyOctopus.OpenZl.Util/OpenZlUtil.cs'
    $utilContent = Get-Content -Path $openZlUtilPath -Raw
    if ($utilContent -match 'Architecture\.Arm64') {
        Write-Host 'Upstream OpenZlUtil.cs already includes Architecture.Arm64; no patch needed.'
    } else {
        $pattern = 'if\s*\(\s*RuntimeInformation\.ProcessArchitecture\s*!=\s*Architecture\.X64\s*\|\|\s*\(!OperatingSystem\.IsWindows\(\)\s*&&\s*!OperatingSystem\.IsLinux\(\)\)\s*\)\s*throw\s+new\s+PlatformNotSupportedException\([^)]*\);'
        if ($utilContent -notmatch $pattern) {
            throw 'Could not locate expected x64-only platform guard in OpenZlUtil.cs. Upstream constructor may have changed; manual review required.'
        }

        $replacement = @"
bool supported =
            (OperatingSystem.IsWindows() && RuntimeInformation.ProcessArchitecture is Architecture.X64 or Architecture.Arm64) ||
            (OperatingSystem.IsLinux() && RuntimeInformation.ProcessArchitecture == Architecture.X64);

        if (!supported)
            throw new PlatformNotSupportedException("Bundled OpenZL libraries support Windows x64, Windows ARM64, and glibc Linux x64.");
"@
        $patched = [regex]::Replace($utilContent, $pattern, $replacement, 1)
        Write-Utf8Lf -Path $openZlUtilPath -Content $patched
        Write-Host 'Re-applied Windows ARM64 patch to OpenZlUtil.cs.'
    }

    # 4. Update openzl-upstream.json (deterministic 2-space LF JSON across PS 5.1 and PS 7)
    $json = @"
{
  "repository": "$openZlRepo",
  "revision": "$openZlRev",
  "soennekerRunnerRevision": "$runnerSha",
  "soennekerUtilRevision": "$utilSha"
}
"@
    Write-Utf8Lf -Path $upstreamJsonPath -Content ($json + "`n")

    Write-Host "Sync complete:"
    Write-Host "  facebook/openzl:           $openZlRev"
    Write-Host "  soenneker.openzl.runner:   $runnerSha"
    Write-Host "  soenneker.openzl.util:     $utilSha"
} finally {
    if (Test-Path $tempRoot) {
        Remove-Item -Recurse -Force $tempRoot
    }
}
