$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot "build-native.ps1")
if ($LASTEXITCODE -ne 0) { throw "Native build failed." }
Push-Location (Join-Path $root "app")
try {
    flutter build apk --release
    if ($LASTEXITCODE -ne 0) { throw "Flutter Android build failed." }
}
finally {
    Pop-Location
}

