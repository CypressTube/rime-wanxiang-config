# 安全部署（便携版）：先优雅停止 WeaselServer，再执行 WeaselDeployer 编译，最后重启服务并自检
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File ".\weasel\deploy-safe.ps1"

$ErrorActionPreference = 'SilentlyContinue'
$weaselDir   = $PSScriptRoot
$weaselExe   = Join-Path $weaselDir 'WeaselServer.exe'
$deployerExe = Join-Path $weaselDir 'WeaselDeployer.exe'
$repairPs1   = Join-Path $weaselDir 'repair-lua-db.ps1'

if (Get-Process WeaselServer -EA 0) {
    if (Test-Path $weaselExe) {
        Start-Process -FilePath $weaselExe -ArgumentList '/quit' -WindowStyle Hidden -EA 0 | Out-Null
        for ($i = 0; $i -lt 15; $i++) {
            Start-Sleep -Milliseconds 200
            if (-not (Get-Process WeaselServer -EA 0)) { break }
        }
    }
    Get-Process WeaselServer -EA 0 | Stop-Process -Force
    Start-Sleep -Milliseconds 600
}

& $deployerExe /deploy
Start-Sleep -Milliseconds 1500

Get-Process WeaselServer -EA 0 | Stop-Process -Force
Start-Sleep -Milliseconds 400
Start-Process $weaselExe

Start-Sleep -Milliseconds 1500
& powershell -NoProfile -ExecutionPolicy Bypass -File $repairPs1
