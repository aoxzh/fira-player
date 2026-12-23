# Windows LGPL libmpv 升级与合规替换脚本
# 用途：将 media_kit_libs_windows_video 默认自带的 2023-09-24 旧版 libmpv-2.dll 替换为
#       用户指定的现代 2025/2026 LGPLv2.1+ (--disable-gpl / -Dgpl=false) libmpv-2.dll，
#       并自动调用 tools/check-lgpl-mpv.ps1 校验零 GPL 符号。
#
# 用法示例：
#   pwsh -NoProfile -File tools/update-lgpl-mpv.ps1 `
#     -SourceDll "D:\downloads\mpv-dev-x86_64-lgpl\libmpv-2.dll" `
#     -BuildDir "app/build/windows/x64/runner/Release"

param(
    [Parameter(Mandatory = $true)]
    [string]$SourceDll,

    [Parameter(Mandatory = $false)]
    [string]$BuildDir = "app/build/windows/x64/runner/Release"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $SourceDll)) {
    Write-Error "Source libmpv DLL not found: $SourceDll"
    exit 1
}

$checkScript = Join-Path $PSScriptRoot "check-lgpl-mpv.ps1"
Write-Host "Running LGPL compliance audit on $SourceDll ..."
& pwsh -NoProfile -File $checkScript -BinaryPath $SourceDll
if ($LASTEXITCODE -ne 0) {
    Write-Error "Aborted: $SourceDll failed LGPL compliance check."
    exit $LASTEXITCODE
}

if (-not (Test-Path $BuildDir)) {
    New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null
}

$destDll = Join-Path $BuildDir "libmpv-2.dll"
Copy-Item -Path $SourceDll -Destination $destDll -Force
$hash = (Get-FileHash -Path $destDll -Algorithm SHA256).Hash
Write-Host "PASS: Installed LGPL libmpv-2.dll to $destDll"
Write-Host "SHA256: $hash"
exit 0
