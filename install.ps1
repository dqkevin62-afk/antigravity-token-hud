$ErrorActionPreference = "Stop"

$srcDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$targetDir = Join-Path $env:USERPROFILE ".gemini\config\plugins\token-hud"

Write-Host "Installing Google Antigravity Token HUD by DQ..." -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $targetDir | Out-Null

foreach ($item in @("plugin.json", "assets", "lib", "hud", "sidecars", "skills")) {
    $from = Join-Path $srcDir $item
    if (Test-Path $from) {
        Copy-Item $from (Join-Path $targetDir $item) -Recurse -Force
    }
}

# Create Windows Startup shortcut for auto-start
$launchVbs = Join-Path $targetDir "hud\launch_hud.vbs"
$startupLnk = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup\TokenHUD.lnk"
$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($startupLnk)
$sc.TargetPath = "wscript.exe"
$sc.Arguments = "`"$launchVbs`""
$sc.WorkingDirectory = Split-Path $launchVbs
$sc.Description = "Google Antigravity Token HUD by DQ"
$sc.Save()

Write-Host "Installed to: $targetDir" -ForegroundColor Green
Write-Host "Launching HUD..." -ForegroundColor Cyan
Start-Process "wscript.exe" -ArgumentList "`"$launchVbs`""
Write-Host "Done! Look at the bottom-left corner of your screen." -ForegroundColor Green
