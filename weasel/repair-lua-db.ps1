# 万象拼音 Lua 统计/提示/替换/排序库（LevelDB）损坏修复与空闲会话回收（便携版）
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File ".\weasel\repair-lua-db.ps1"
#   加 -Force 强制重建全部 Lua 库；加 -AtLogon 供登录自启用；加 -RecycleNow 立即优雅重启服务
param([switch]$Force, [switch]$AtLogon, [switch]$RecycleNow)

$ErrorActionPreference = 'SilentlyContinue'
$weaselDir  = $PSScriptRoot
$rootDir    = Split-Path -Parent $weaselDir
$weaselExe  = Join-Path $weaselDir 'WeaselServer.exe'
$regUserDir = (Get-ItemProperty 'HKCU:\Software\Rime\Weasel' -Name 'RimeUserDir' -EA 0).RimeUserDir
$defaultSettingDir = Join-Path $rootDir 'setting'
$settingDir = if ($regUserDir -and (Test-Path $regUserDir)) { $regUserDir } else { $defaultSettingDir }
$logFile    = Join-Path $rootDir 'lua-db-repair.log'

$candidates = @(
    'lua\replacer.userdb',
    'lua\sequence.userdb',
    'lua\stats.userdb',
    'lua\tips.userdb',
    'build\replacer.userdb',
    'build\tips.userdb',
    'replacer.userdb',
    'sequence.userdb',
    'stats.userdb',
    'tips.userdb',
    'context_reorder.userdb'
)

function Get-TargetDirs {
    $targets = @()
    foreach ($rel in $candidates) {
        $d = Join-Path $settingDir $rel
        if (-not (Test-Path $d)) { continue }
        if ($Force) {
            $targets += $rel
            continue
        }
        $curFile = Join-Path $d 'CURRENT'
        if (-not (Test-Path $curFile)) {
            if ((Get-ChildItem $d -Force -EA 0).Count -gt 0) {
                $targets += $rel
            }
            continue
        }
        $cur = (Get-Content $curFile -EA 0 | Select-Object -First 1)
        if ($cur) { $cur = $cur.Trim() }
        if (-not $cur -or -not (Test-Path (Join-Path $d $cur))) {
            $targets += $rel
        }
    }
    return $targets
}

function Get-UserIdleSeconds {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WeaselIdleHelper {
    [StructLayout(LayoutKind.Sequential)]
    struct LASTINPUTINFO {
        public uint cbSize;
        public uint dwTime;
    }
    [DllImport("user32.dll")]
    static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    public static double GetIdleSeconds() {
        LASTINPUTINFO lii = new LASTINPUTINFO();
        lii.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        if (!GetLastInputInfo(ref lii)) return 0;
        uint diff = unchecked((uint)Environment.TickCount - lii.dwTime);
        return diff / 1000.0;
    }
}
'@ -EA 0
    try { return [WeaselIdleHelper]::GetIdleSeconds() } catch { return 0 }
}

function Stop-WeaselGracefully {
    $procs = @(Get-Process WeaselServer -EA 0)
    if ($procs.Count -eq 0) { return }
    if (Test-Path $weaselExe) {
        Start-Process -FilePath $weaselExe -ArgumentList '/quit' -WindowStyle Hidden -EA 0 | Out-Null
        for ($i = 0; $i -lt 15; $i++) {
            Start-Sleep -Milliseconds 200
            if (-not (Get-Process WeaselServer -EA 0)) { return }
        }
    }
    Get-Process WeaselServer -EA 0 | Stop-Process -Force
    Start-Sleep -Milliseconds 600
}

$broken = @(Get-TargetDirs)
if ($AtLogon) {
    if ($broken.Count -eq 0) {
        if (-not (Get-Process WeaselServer -EA 0) -and (Test-Path $weaselExe)) {
            Start-Process $weaselExe
        }
        exit 0
    }
    if (Get-Process WeaselServer -EA 0) { exit 0 }
}

if ($broken.Count -eq 0) {
    $ws = Get-Process WeaselServer -EA 0 | Select-Object -First 1
    if (-not $ws) {
        if ($RecycleNow -and (Test-Path $weaselExe)) {
            Start-Process $weaselExe
        }
        exit 0
    }
    $threadCount = $ws.Threads.Count
    $uptimeHours = ((Get-Date) - $ws.StartTime).TotalHours
    $shouldRecycle = $RecycleNow.IsPresent
    if (-not $shouldRecycle -and ($threadCount -gt 40 -or $uptimeHours -ge 18)) {
        $idleSec = Get-UserIdleSeconds
        if ($idleSec -ge 300) {
            $shouldRecycle = $true
        }
    }
    if (-not $shouldRecycle) { exit 0 }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Stop-WeaselGracefully
    Start-Process $weaselExe
    "recycled $stamp (threads=$threadCount, uptimeHours=$([math]::Round($uptimeHours, 1)))" | Out-File $logFile -Append
    exit 0
}

Stop-WeaselGracefully

$stamp  = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup = Join-Path $rootDir "lua-db-backup-$stamp"
New-Item -ItemType Directory -Force -Path $backup | Out-Null

foreach ($rel in $broken) {
    $p = Join-Path $settingDir $rel
    if (Test-Path $p) {
        $safeName = $rel -replace '[\\/]', '_'
        Move-Item $p (Join-Path $backup $safeName) -Force
    }
}

Start-Process $weaselExe
"repaired $stamp ($($broken -join ', ')) -> $backup" | Out-File $logFile -Append
