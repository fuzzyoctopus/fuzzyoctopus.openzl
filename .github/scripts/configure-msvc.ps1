param(
    [ValidateSet('amd64', 'arm64')]
    [string]$Arch = 'amd64'
)

$ErrorActionPreference = 'Stop'

$component = if ($Arch -eq 'arm64') {
    'Microsoft.VisualStudio.Component.VC.Tools.ARM64'
} else {
    'Microsoft.VisualStudio.Component.VC.Tools.x86.x64'
}

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$installation = & $vswhere -latest -products '*' -requires $component -property installationPath
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($installation)) {
    throw "Could not locate Visual Studio with $component."
}

$hostArch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
Write-Host "Using Visual Studio at '$installation' (HostArch=$hostArch, Arch=$Arch)"

$previousEnvironment = @{}
Get-ChildItem Env: | ForEach-Object { $previousEnvironment[$_.Name] = $_.Value }

$developerShell = Join-Path $installation 'Common7/Tools/Launch-VsDevShell.ps1'
& $developerShell -Arch $Arch -HostArch $hostArch -SkipAutomaticLocation

# Ensure clang-cl is on PATH (check VS LLVM bundle if not already available)
if (-not (Get-Command clang-cl -ErrorAction SilentlyContinue)) {
    $llvmCandidates = @(
        (Join-Path $installation 'VC/Tools/Llvm/ARM64/bin'),
        (Join-Path $installation 'VC/Tools/Llvm/x64/bin'),
        (Join-Path $installation 'VC/Tools/Llvm/bin'),
        (Join-Path $env:ProgramFiles 'LLVM/bin')
    )
    foreach ($candidate in $llvmCandidates) {
        if (Test-Path (Join-Path $candidate 'clang-cl.exe')) {
            $env:PATH = "$candidate;$env:PATH"
            break
        }
    }
}

# Ensure ninja is on PATH (check VS bundled ninja if not already available)
if (-not (Get-Command ninja -ErrorAction SilentlyContinue)) {
    $ninjaCandidate = Join-Path $installation 'Common7/IDE/CommonExtensions/Microsoft/CMake/Ninja'
    if (Test-Path (Join-Path $ninjaCandidate 'ninja.exe')) {
        $env:PATH = "$ninjaCandidate;$env:PATH"
    }
}

if ($env:GITHUB_ENV) {
    foreach ($variable in Get-ChildItem Env:) {
        if ($variable.Name -notmatch '^(GITHUB_|RUNNER_)' -and
            $previousEnvironment[$variable.Name] -cne $variable.Value) {
            "$($variable.Name)=$($variable.Value)" | Out-File -FilePath $env:GITHUB_ENV -Encoding utf8 -Append
        }
    }
}

foreach ($tool in 'clang-cl', 'cmake', 'ninja') {
    $cmd = Get-Command $tool -ErrorAction Stop
    Write-Host "$($cmd.Name): $($cmd.Source)"
}
