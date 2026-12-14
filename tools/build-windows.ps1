param(
    [string]$ViseSdk = "",
    [string]$BuildDir = "",
    [string]$Config = "Release",
    [string]$Generator = ""
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot

if (-not $ViseSdk) {
    $candidates = @(
        (Join-Path $repo "..\VISE\sdk\include"),
        (Join-Path $repo "..\vise-pr\sdk\include"),
        (Join-Path $repo "..\vise-core-packages\sdk\include")
    )
    foreach ($candidate in $candidates) {
        if (Test-Path (Join-Path $candidate "vise.hpp")) {
            $ViseSdk = (Resolve-Path $candidate).Path
            break
        }
    }
}

if (-not $ViseSdk) {
    throw "VISE SDK not found. Pass -ViseSdk <path\to\VISE\sdk\include>."
}
if (-not (Test-Path (Join-Path $ViseSdk "vise.hpp"))) {
    throw "$ViseSdk does not contain vise.hpp"
}

# cl.exe, cmake and ninja only exist inside the Visual Studio environment.
if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vswhere)) {
        throw "vswhere.exe not found; run this from a VS developer prompt instead."
    }
    $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $vsPath) { throw "no Visual Studio with the C++ tools found" }
    $vcvars = Join-Path $vsPath "VC\Auxiliary\Build\vcvars64.bat"
    if (-not (Test-Path $vcvars)) { throw "vcvars64.bat not found under $vsPath" }
    cmd /c "`"$vcvars`" >nul && set" | ForEach-Object {
        if ($_ -match "^([^=]+)=(.*)$") {
            Set-Item -Path ("env:" + $matches[1]) -Value $matches[2]
        }
    }
}

if (-not $BuildDir) {
    $BuildDir = Join-Path $repo "native\build"
}

# A cache from another generator is worse than a cold build.
if (Test-Path $BuildDir) {
    Remove-Item -Recurse -Force $BuildDir
}

if ($Generator) {
    cmake -S (Join-Path $repo "native") -B $BuildDir -G $Generator `
        -DCMAKE_BUILD_TYPE=$Config -DVISE_SDK_INCLUDE_DIR="$ViseSdk"
    if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }
    cmake --build $BuildDir
} else {
    # The default Visual Studio generator; no Ninja (its MSVC rule file does not
    # parse with Ninja on this toolchain).
    cmake -S (Join-Path $repo "native") -B $BuildDir -A x64 `
        -DVISE_SDK_INCLUDE_DIR="$ViseSdk"
    if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }
    cmake --build $BuildDir --config $Config
}
if ($LASTEXITCODE -ne 0) { throw "build failed" }

$asi = Join-Path $repo "packages\vise_manuals\plugins\vise-manuals.asi"
if (-not (Test-Path $asi)) { throw "the build did not produce $asi" }

Get-Item $asi | Select-Object FullName, Length, LastWriteTime
Get-FileHash $asi -Algorithm SHA256
