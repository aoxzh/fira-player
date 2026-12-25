# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# 把 Windows release 构建打成免安装 zip：
#   dist/fira-player-<版本>-windows-x64.zip 和同名 .sha256（dist/ 不提交）。
#
# 用法：
#   tools/package-windows.ps1                        # flutter build windows --release，然后打包
#   tools/package-windows.ps1 -SkipBuild             # 只打包已有的 app/build/windows/x64/runner/Release
#   tools/package-windows.ps1 -InDir <Release 目录>   # 打包另一份构建（默认即上述 Release 目录）
#   tools/package-windows.ps1 -SkipZip               # 只整理出 staging 目录、不压缩（查漏文件用）
#   tools/package-windows.ps1 -Version 0.1.0-beta.2
#
# 版本默认取 app/pubspec.yaml 的 version 行，去掉 +build 后缀；-Version 优先。
# release.yml 使用 -SkipBuild -Version $env:VERSION 调用此脚本，请保持参数名兼容。
#
# Release 目录整体复制进 zip（含 data/、flutter_windows.dll、fira_bridge.dll、插件 DLL 与
# 动态链接的 LGPL libmpv*.dll），默认附带 VC++ 2015-2022 运行库（msvcp140 / vcruntime140 /
# vcruntime140_1）并执行 tools/check-lgpl-mpv.ps1 合规门禁。

param(
    [string]$InDir = '',
    [switch]$SkipBuild,
    [string]$Version = '',
    [string]$OutDir = '',
    [switch]$SkipZip,
    [switch]$NoVCRuntime,
    [switch]$SkipLgplCheck,
    [switch]$SkipBlurayRuntime,
    [switch]$SkipBdjJre
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'
if (-not $OutDir) { $OutDir = Join-Path $root 'dist' }
if (-not $InDir) { $InDir = Join-Path $app 'build\windows\x64\runner\Release' }
$InDir = [System.IO.Path]::GetFullPath($InDir, (Get-Location).Path)

if (-not $Version) {
    $line = Select-String -Path (Join-Path $app 'pubspec.yaml') -Pattern '^version:\s*(\S+)' | Select-Object -First 1
    if (-not $line) { throw 'app/pubspec.yaml 里没有 version' }
    # 0.1.0-beta.2+3 → 0.1.0-beta.2
    $Version = ($line.Matches[0].Groups[1].Value -split '\+')[0]
}

if (-not $SkipBuild) {
    $flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
    if (-not $flutter) {
        $dev = if ($env:FIRA_DEV_ROOT) { $env:FIRA_DEV_ROOT } else { Join-Path $env:USERPROFILE 'dev' }
        $flutter = Join-Path $dev 'toolchains\flutter\bin\flutter.bat'
        if (-not (Test-Path $flutter)) { throw "找不到 flutter：PATH 上没有，$flutter 也不存在" }
    }
    Push-Location $app
    try {
        & $flutter build windows --release
        if ($LASTEXITCODE -ne 0) { throw "flutter build windows 失败（退出码 $LASTEXITCODE）" }
    } finally {
        Pop-Location
    }
}

foreach ($f in 'fira_player.exe', 'fira_bridge.dll', 'flutter_windows.dll', 'data') {
    if (-not (Test-Path (Join-Path $InDir $f))) { throw "release 目录不完整，缺少 $f：$InDir" }
}

if (-not $SkipBlurayRuntime) {
    $fetchBluray = Join-Path $PSScriptRoot 'fetch-bluray-runtime.ps1'
    if (Test-Path $fetchBluray) {
        & $fetchBluray -TargetDir $InDir
        if ($LASTEXITCODE -ne 0) { throw "Failed to install LGPL Blu-ray libmpv runtime into $InDir" }
    }
    foreach ($jar in 'bdj\libbluray-j2se-1.5.1.jar', 'bdj\libbluray-awt-j2se-1.5.1.jar') {
        if (-not (Test-Path (Join-Path $InDir $jar))) {
            throw "Missing required BD-J JAR in Windows release bundle: $jar"
        }
    }
}

if (-not $SkipBdjJre) {
    $buildJre = Join-Path $PSScriptRoot 'build-bdj-jre.ps1'
    if (Test-Path $buildJre) {
        & $buildJre -TargetDir $InDir
        if ($LASTEXITCODE -ne 0) { throw "Failed to build minimal BD-J JRE 21 into $InDir" }
    }
    $jvmDll = Join-Path $InDir 'bdj\jre\bin\server\jvm.dll'
    $jreRelease = Join-Path $InDir 'bdj\jre\release'
    if (-not (Test-Path $jvmDll) -or -not (Test-Path $jreRelease)) {
        throw "Missing bundled BD-J JRE 21 runtime in Windows release bundle ($InDir\bdj\jre)"
    }
    if ((Get-Content -Raw -Path $jreRelease) -notmatch 'JAVA_VERSION="21\.') {
        throw "Bundled BD-J JRE is not Java 21 LTS ($jreRelease)"
    }
}

if (-not $SkipLgplCheck) {
    $mpv = @(Get-ChildItem -Path $InDir -Filter 'libmpv*.dll' -ErrorAction SilentlyContinue)
    if ($mpv.Count -eq 0) {
        throw "Expected libmpv DLL in Windows release bundle ($InDir); refusing to skip LGPL gate."
    }
    $lgplScript = Join-Path $PSScriptRoot 'check-lgpl-mpv.ps1'
    foreach ($dll in $mpv) {
        if ($SkipBlurayRuntime) {
            & $lgplScript -BinaryPath $dll.FullName
        } else {
            & $lgplScript -BinaryPath $dll.FullName -RequireBluray
        }
        if ($LASTEXITCODE -ne 0) { throw "LGPL compliance check failed for $($dll.FullName) (exit code $LASTEXITCODE)" }
    }
}

$name = "fira-player-$Version-windows-x64"
$staging = Join-Path $OutDir $name
$zip = Join-Path $OutDir "$name.zip"
$sha = Join-Path $OutDir "$name.zip.sha256"
New-Item -ItemType Directory -Force $OutDir | Out-Null
foreach ($stale in $staging, $zip, $sha) {
    if (Test-Path $stale) { Remove-Item -Recurse -Force $stale }
}

# zip 里多一层 fira-player-<版本>-windows-x64\ 目录，解压时不会把文件撒一地。
Copy-Item -Recurse $InDir $staging
# 构建残留（调试符号、导入库）不进包。
Get-ChildItem $staging -Recurse -File -Include '*.pdb', '*.lib', '*.exp', '*.ilk' | Remove-Item -Force

if (-not $NoVCRuntime) {
    $sys = Join-Path $env:SystemRoot 'System32'
    foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
        $src = Join-Path $sys $dll
        if (Test-Path $src) {
            Copy-Item $src $staging -Force
        } else {
            Write-Warning "没找到 $src，zip 里不带它（目标机器需要装 VC++ 2015-2022 运行库）"
        }
    }
}

if ($SkipZip) {
    Write-Host "已整理到 $staging（-SkipZip：没有压缩，也没有算 SHA256）"
    return
}

Compress-Archive -Path $staging -DestinationPath $zip -CompressionLevel Optimal
Remove-Item -Recurse -Force $staging

$size = [math]::Round((Get-Item $zip).Length / 1MB, 1)
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
# sha256sum 的格式（<哈希>␠␠<文件名>），Linux/macOS 上 shasum -a 256 -c 能直接校验。
[System.IO.File]::WriteAllText($sha, "$hash  $name.zip`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host "打包完成：$zip（$size MB）"
Write-Host "SHA256  $hash"
Write-Host "校验值：$sha"
