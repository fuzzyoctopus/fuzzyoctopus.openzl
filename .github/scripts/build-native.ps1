param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('win-x64', 'win-arm64', 'linux-x64')]
    [string]$Rid,

    [Parameter(Mandatory = $true)]
    [string]$OutputDir,

    [string]$WorkDir = (Join-Path ([System.IO.Path]::GetTempPath()) "openzl-build-$Rid")
)

$ErrorActionPreference = 'Stop'

function Invoke-Checked {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$WorkingDirectory = (Get-Location).Path
    )
    Write-Host ">> $FilePath $($Arguments -join ' ')"
    Push-Location $WorkingDirectory
    try {
        & $FilePath @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "Command failed with exit code ${LASTEXITCODE}: $FilePath $($Arguments -join ' ')"
        }
    } finally {
        Pop-Location
    }
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$upstream = Get-Content (Join-Path $repoRoot 'openzl-upstream.json') -Raw | ConvertFrom-Json
$repository = $upstream.repository
$revision = $upstream.revision

$workPath = [System.IO.Path]::GetFullPath($WorkDir)
$sourcePath = Join-Path $workPath 'source'
$buildPath = Join-Path $workPath 'build'
$stagePath = [System.IO.Path]::GetFullPath($OutputDir)

New-Item -ItemType Directory -Path $workPath -Force | Out-Null

if (-not (Test-Path $sourcePath)) {
    Invoke-Checked git @('clone', '--filter=blob:none', '--no-checkout', $repository, $sourcePath) $workPath
    Invoke-Checked git @('checkout', '--detach', $revision) $sourcePath
}

$commit = (& git -C $sourcePath rev-parse HEAD).Trim()
$expected = (& git -C $sourcePath rev-parse "$revision^{commit}").Trim()
if ($commit -ne $expected) {
    throw "Checked-out commit '$commit' does not match expected '$expected'."
}

$versionHeader = Get-Content (Join-Path $sourcePath 'include/openzl/zl_version.h') -Raw
function Get-VersionPart([string]$name) {
    $m = [regex]::Match($versionHeader, "#define\s+ZL_LIBRARY_VERSION_${name}\s+(\d+)")
    if (-not $m.Success) { throw "Could not parse ZL_LIBRARY_VERSION_$name from zl_version.h" }
    return $m.Groups[1].Value
}
$version = "$(Get-VersionPart 'MAJOR').$(Get-VersionPart 'MINOR').$(Get-VersionPart 'PATCH')"
Write-Host "Building OpenZL $version ($commit) for $Rid..."

$configureArgs = [System.Collections.Generic.List[string]]@(
    '-S', $sourcePath,
    '-B', $buildPath,
    '-DCMAKE_BUILD_TYPE=Release',
    '-DOPENZL_BUILD_TESTS=OFF',
    '-DOPENZL_BUILD_EXAMPLES=OFF',
    '-DOPENZL_BUILD_SHARED_LIBS=ON',
    '-DBUILD_SHARED_LIBS=ON',
    '-DZSTD_BUILD_SHARED=OFF',
    '-DOPENZL_BUILD_CLI=OFF',
    '-DOPENZL_BUILD_CPP=OFF',
    '-DOPENZL_BUILD_TOOLS=OFF',
    '-DOPENZL_BUILD_CUSTOM_PARSERS=OFF',
    '-DOPENZL_CPP_INSTALL=OFF',
    '-DCMAKE_POSITION_INDEPENDENT_CODE=ON',
    '-DCMAKE_WINDOWS_EXPORT_ALL_SYMBOLS=ON'
)

$isWinTarget = $Rid.StartsWith('win-')
if ($isWinTarget) {
    $configureArgs.Add('-G')
    $configureArgs.Add('Ninja')
    $configureArgs.Add('-DCMAKE_C_COMPILER=clang-cl')
    $configureArgs.Add('-DCMAKE_CXX_COMPILER=clang-cl')
    if ($Rid -eq 'win-arm64') {
        $configureArgs.Add('-DCMAKE_SYSTEM_NAME=Windows')
        $configureArgs.Add('-DCMAKE_SYSTEM_PROCESSOR=ARM64')
    }
}

Invoke-Checked cmake $configureArgs.ToArray() $workPath

$jobs = [Math]::Min([Environment]::ProcessorCount, 8)
Invoke-Checked cmake @('--build', $buildPath, '--config', 'Release', '--target', 'openzl', '--parallel', "$jobs") $workPath

$libName = if ($isWinTarget) { 'openzl.dll' } else { 'libopenzl.so' }
$builtFiles = @(Get-ChildItem -Path $buildPath -Recurse -File -Filter $libName)
if ($builtFiles.Count -ne 1) {
    throw "Expected exactly 1 '$libName' in '$buildPath', found $($builtFiles.Count)."
}

New-Item -ItemType Directory -Path $stagePath -Force | Out-Null
$stagedLib = Join-Path $stagePath $libName
Copy-Item -Path $builtFiles[0].FullName -Destination $stagedLib -Force

if (-not $isWinTarget) {
    Invoke-Checked chmod @('755', $stagedLib) $stagePath
}

$licensesDir = Join-Path $stagePath 'licenses'
New-Item -ItemType Directory -Path $licensesDir -Force | Out-Null
Copy-Item -Path (Join-Path $sourcePath 'LICENSE') -Destination (Join-Path $licensesDir 'OpenZL.txt') -Force
Copy-Item -Path (Join-Path $sourcePath 'deps/zstd/LICENSE') -Destination (Join-Path $licensesDir 'Zstandard.txt') -Force
Copy-Item -Path (Join-Path $sourcePath 'deps/lz4/lib/LICENSE') -Destination (Join-Path $licensesDir 'LZ4.txt') -Force

$sha = (Get-FileHash -Path $stagedLib -Algorithm SHA256).Hash.ToLowerInvariant()
$sourceTxt = @"
Upstream: $repository
Commit: $commit
Runtime: $Rid
Version: $version
SHA256 ($libName): $sha
"@
Set-Content -Path (Join-Path $stagePath 'SOURCE.txt') -Value $sourceTxt -NoNewline:$false -Encoding utf8

Write-Host "Staged $Rid ($libName, SHA256=$sha) to $stagePath"
