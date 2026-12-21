# 一键初始化 / 恢复 Rime（小狼毫 0.17.4 + 万象拼音定制防卡顿版）
# 用法：
#   .\setup.ps1                       # 绑定 setting 用户目录并编译部署启动服务
#   .\setup.ps1 -DownloadGram         # 同时自动下载万象 LTS 语法模型 wanxiang-lts-zh-hans.gram (~400MB)
#   .\setup.ps1 -InstallIME           # 新机器首次安装注册 Windows 输入法组件（需管理员权限确认）
param(
    [switch]$DownloadGram,
    [switch]$InstallIME
)

$ErrorActionPreference = 'Stop'
$rootDir    = $PSScriptRoot
$settingDir = Join-Path $rootDir 'setting'
$weaselDir  = Join-Path $rootDir 'weasel'
$gramPath   = Join-Path $settingDir 'wanxiang-lts-zh-hans.gram'
$gramUrl    = 'https://github.com/amzxyz/RIME-LMDG/releases/download/LTS/wanxiang-lts-zh-hans.gram'

Write-Host "[1/4] 配置小狼毫用户目录 RimeUserDir -> $settingDir" -ForegroundColor Cyan
$regPath = 'HKCU:\Software\Rime\Weasel'
if (-not (Test-Path $regPath)) {
    New-Item -Path $regPath -Force | Out-Null
}
Set-ItemProperty -Path $regPath -Name 'RimeUserDir' -Value $settingDir

if ($DownloadGram) {
    if (Test-Path $gramPath) {
        Write-Host "[2/4] 已存在语法模型: $gramPath" -ForegroundColor Green
    } else {
        Write-Host "[2/4] 正在下载语法模型 wanxiang-lts-zh-hans.gram (~400MB)..." -ForegroundColor Cyan
        $curlExe = Join-Path $weaselDir 'curl.exe'
        if (Test-Path $curlExe) {
            & $curlExe -fL --retry 3 -o $gramPath $gramUrl
            if ($LASTEXITCODE -ne 0) { throw "下载语法模型失败 (exit $LASTEXITCODE)" }
        } else {
            Invoke-WebRequest -Uri $gramUrl -OutFile $gramPath
        }
        Write-Host "      语法模型下载完成: $gramPath" -ForegroundColor Green
    }
} else {
    if (-not (Test-Path $gramPath)) {
        Write-Host "[2/4] 提示: 当前未包含 wanxiang-lts-zh-hans.gram（可稍后拷贝至 setting\ 或运行 .\setup.ps1 -DownloadGram 下载）" -ForegroundColor Yellow
    } else {
        Write-Host "[2/4] 已检测到语法模型: $gramPath" -ForegroundColor Green
    }
}

if ($InstallIME) {
    $setupExe = Join-Path $weaselDir 'WeaselSetup.exe'
    Write-Host "[3/4] 正在调用 WeaselSetup.exe 注册系统输入法..." -ForegroundColor Cyan
    Start-Process -FilePath $setupExe -ArgumentList '/i' -Verb RunAs -Wait
} else {
    Write-Host "[3/4] 跳过系统 IME 注册（新机器首次安装可加 -InstallIME）" -ForegroundColor DarkGray
}

Write-Host "[4/4] 正在执行安全部署编译并启动 WeaselServer..." -ForegroundColor Cyan
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $weaselDir 'deploy-safe.ps1')
Write-Host "初始化与部署完成！" -ForegroundColor Green
