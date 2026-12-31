$ErrorActionPreference = "Stop"

$exePath = Join-Path $PSScriptRoot "LunaBox.exe"
if (-not (Test-Path -LiteralPath $exePath)) {
    throw "LunaBox.exe was not found next to this shortcut helper: $PSScriptRoot"
}

$iconPath = Join-Path $PSScriptRoot "LunaBox.ico"
$iconLocation = if (Test-Path -LiteralPath $iconPath) {
    "$iconPath,0"
} else {
    "$exePath,0"
}

$desktop = [Environment]::GetFolderPath("Desktop")
$shortcutPath = Join-Path $desktop "LunaBox.lnk"
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $exePath
$shortcut.WorkingDirectory = $PSScriptRoot
$shortcut.IconLocation = $iconLocation
$shortcut.Description = "LunaBox"
$shortcut.Save()

if (Get-Command ie4uinit.exe -ErrorAction SilentlyContinue) {
    Start-Process ie4uinit.exe -ArgumentList "-show" -WindowStyle Hidden
}

Write-Host "Created/updated desktop shortcut: $shortcutPath"
Write-Host "If the old icon is still displayed, remove the old shortcut and refresh the desktop."
