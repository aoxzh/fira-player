# LGPL libmpv 合规自检脚本（用于发布前校验打包产物中无 GPL 组件）
# 用法：pwsh -NoProfile -File tools/check-lgpl-mpv.ps1 -BinaryPath app/build/windows/x64/runner/Release/libmpv-2.dll

param(
    [Parameter(Mandatory = $true)]
    [string]$BinaryPath,
    [switch]$RequireBluray
)

if (-not (Test-Path $BinaryPath)) {
    Write-Error "Binary not found: $BinaryPath"
    exit 1
}

$bytes = [System.IO.File]::ReadAllBytes($BinaryPath)
$ascii = [System.Text.Encoding]::ASCII.GetString($bytes)

$forbidden = @('--enable-gpl', 'libx264', 'libx265', 'libxvid', 'libdvdnav', 'libsmbclient', 'gpl=true', 'gpl = true')
$hits = @()
foreach ($token in $forbidden) {
    if ($ascii.Contains($token)) {
        $hits += $token
    }
}
if ([regex]::IsMatch($ascii, '(?m)\bCONFIG_GPL\s*[= ]\s*1\b') -and -not ($hits -contains 'CONFIG_GPL=1')) {
    $hits += 'CONFIG_GPL=1'
}
if ([regex]::IsMatch($ascii, '(?i)(?<![a-z_-])gpl\s*=\s*true\b') -and -not ($hits -contains 'gpl=true')) {
    $hits += 'gpl=true'
}

if ($hits.Count -gt 0) {
    Write-Error "LGPL COMPLIANCE FAILURE in $BinaryPath! Found GPL markers: $($hits -join ', ')"
    Write-Host "Replace this binary with an LGPLv2.1+ (-Dgpl=false / --disable-gpl) build before release. See THIRD_PARTY_NOTICES.md / private/LGPL_LIBMPV.md."
    exit 2
}

if ($RequireBluray) {
    if (-not $ascii.Contains('libbluray') -or -not $ascii.Contains('LIBBLURAY_CP')) {
        Write-Error "BLU-RAY MENU CHECK FAILURE in $BinaryPath! Binary was built without libbluray support."
        exit 3
    }
}

Write-Host "PASS: No GPL build markers detected in $BinaryPath$(if ($RequireBluray) { ' (libbluray HDMV/BD-J verified)' } else { '' })."
exit 0
