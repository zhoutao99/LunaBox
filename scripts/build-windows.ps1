$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot "build-native.ps1") -SkipAndroid
if ($LASTEXITCODE -ne 0) { throw "Native build failed." }
Push-Location (Join-Path $root "app")
try {
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "Flutter Windows build failed." }
    $releaseDir = Join-Path $root "app\build\windows\x64\runner\Release"
    Copy-Item (Join-Path $PSScriptRoot "Create-Desktop-Shortcut.ps1") $releaseDir -Force
    Copy-Item (Join-Path $PSScriptRoot "Create-Desktop-Shortcut.cmd") $releaseDir -Force
    Copy-Item (Join-Path $root "app\windows\runner\resources\app_icon.ico") (Join-Path $releaseDir "LunaBox.ico") -Force
}
finally {
    Pop-Location
}
