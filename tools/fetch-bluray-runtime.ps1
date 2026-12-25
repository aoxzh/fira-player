# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Fetches and installs the LGPLv2.1+ Blu-ray-enabled libmpv runtime for Windows x64:
#   - LGPL libmpv-2.dll (mpv 0.42+ client API 2.7, -Dgpl=false, -Dlibbluray=enabled,
#     libbluray 1.5.2 + libudfread 1.3.0 + libplacebo D3D11 gpu-next)
#   - LGPL libbluray-j2se + libbluray-awt-j2se JARs for BD-J interactive menus
#
# Usage:
#   pwsh -NoProfile -File tools/fetch-bluray-runtime.ps1
#   pwsh -NoProfile -File tools/fetch-bluray-runtime.ps1 -TargetDir app/build/windows/x64/runner/Release

param(
    [string]$TargetDir = '',
    [string]$CacheDir = '',
    [switch]$SkipLgplCheck
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'

if (-not $CacheDir) {
    $CacheDir = Join-Path $app '.dart_tool\fira_bluray_runtime'
}
New-Item -ItemType Directory -Force $CacheDir | Out-Null

# Pinned LGPLv2.1+ upstream artifacts (verified SHA256, zero GPL components).
$mpvUrl = 'https://github.com/zhongfly/mpv-winbuild/releases/download/2026-12-24-af4a2cd749/mpv-dev-lgpl-x86_64-20261224-git-af4a2cd749.7z'
$mpvArchiveSha256 = '5ab4db003d5f4b36f51c73ca6260df5b7f84de719239f05c30d5dd7b860dd51a'
$mpvDllSha256 = 'f68c93abb41042753aab031d1f3912ce8da6c23f3f40201e4cba1568ebfb374b'

$bdjPkgUrls = @(
    'https://geo.mirror.pkgbuild.com/extra/os/x86_64/libbluray-1.5.1-1-x86_64.pkg.tar.zst',
    'https://archive.archlinux.org/packages/l/libbluray/libbluray-1.5.1-1-x86_64.pkg.tar.zst'
)
$bdjPkgSha256 = '69f006d2a282f28fee68b01f617528f04bec475ac67c03e334f03c606b7cb104'
$bdjJ2seSha256 = '0dfff300ca4e79d18267132fce499b487581dff23d2ae264fdfd0323242718cc'
$bdjAwtSha256 = '3e4f273ced50fb58919175457c5c9c211b5019a46880058f99e8cc8dcfa9489c'

function Assert-Sha256 {
    param([string]$Path, [string]$Expected)
    $actual = (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $Expected.ToLowerInvariant()) {
        throw "SHA256 mismatch for $Path`n  Expected: $Expected`n  Actual:   $actual"
    }
}

function Invoke-DownloadWithRetry {
    param([string[]]$Urls, [string]$OutFile, [string]$ExpectedSha256)
    if (Test-Path $OutFile) {
        $existing = (Get-FileHash -Path $OutFile -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($existing -eq $ExpectedSha256.ToLowerInvariant()) {
            return
        }
        Remove-Item -Force $OutFile
    }
    $lastErr = $null
    foreach ($url in $Urls) {
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try {
                Write-Host "Downloading $url (attempt $attempt)..."
                $tmp = "$OutFile.part"
                if (Test-Path $tmp) { Remove-Item -Force $tmp }
                Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -Headers @{ 'User-Agent' = 'FiraPlayer-Build/0.2' }
                Assert-Sha256 -Path $tmp -Expected $ExpectedSha256
                Move-Item -Force $tmp $OutFile
                return
            } catch {
                $lastErr = $_
                Write-Warning "Download failed ($url, attempt $attempt): $_"
                Start-Sleep -Seconds ($attempt * 2)
            }
        }
    }
    throw "Failed to download artifact into ${OutFile}: $lastErr"
}

function Resolve-WindowsBsdtar {
    # Explicitly prefer Windows inbox bsdtar (libarchive, supports .7z and .tar.zst)
    # so Git Bash GNU tar (often prepended to PATH in CI for unzip) never shadows it.
    $sysTar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (Test-Path $sysTar) { return $sysTar }
    $cmd = Get-Command tar -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw 'bsdtar (tar.exe) not found on Windows'
}

function Invoke-ExtractArchive {
    param(
        [string]$ArchivePath,
        [string]$DestDir,
        [string]$MemberPath = ''
    )
    $tarExe = Resolve-WindowsBsdtar
    $tarArgs = @('-xf', $ArchivePath, '-C', $DestDir)
    if ($MemberPath) { $tarArgs += $MemberPath }
    & $tarExe @tarArgs
    if ($LASTEXITCODE -eq 0) { return }

    if ($MemberPath) {
        & $tarExe -xf $ArchivePath -C $DestDir
        if ($LASTEXITCODE -eq 0) { return }
    }

    # Fallback to 7-Zip if installed (pre-installed on GitHub windows-latest runners).
    $sevenZip = (Get-Command 7z -ErrorAction SilentlyContinue).Source
    if (-not $sevenZip -and (Test-Path 'C:\Program Files\7-Zip\7z.exe')) {
        $sevenZip = 'C:\Program Files\7-Zip\7z.exe'
    }
    if ($sevenZip) {
        if ($ArchivePath -match '\.tar\.zst$') {
            & $sevenZip e -y "-o$DestDir" $ArchivePath | Out-Null
            $extractedTar = Get-ChildItem -Path $DestDir -Filter '*.tar' | Select-Object -First 1
            if ($extractedTar) {
                & $sevenZip x -y "-o$DestDir" $extractedTar.FullName | Out-Null
                Remove-Item -Force $extractedTar.FullName -ErrorAction SilentlyContinue
                if ($LASTEXITCODE -eq 0) { return }
            }
        } else {
            & $sevenZip x -y "-o$DestDir" $ArchivePath | Out-Null
            if ($LASTEXITCODE -eq 0) { return }
        }
    }

    throw "Failed to extract $ArchivePath using $tarExe (exit $LASTEXITCODE)"
}

# 1. Fetch & extract LGPL libmpv-2.dll with libbluray + libudfread + D3D11
$mpvArchive = Join-Path $CacheDir 'mpv-dev-lgpl-x86_64-20261224-git-af4a2cd749.7z'
$mpvExtractDir = Join-Path $CacheDir 'mpv-lgpl-extracted'
$cachedDll = Join-Path $mpvExtractDir 'libmpv-2.dll'

if (-not (Test-Path $cachedDll) -or ((Get-FileHash $cachedDll -Algorithm SHA256).Hash.ToLowerInvariant() -ne $mpvDllSha256)) {
    Invoke-DownloadWithRetry -Urls @($mpvUrl) -OutFile $mpvArchive -ExpectedSha256 $mpvArchiveSha256
    if (Test-Path $mpvExtractDir) { Remove-Item -Recurse -Force $mpvExtractDir }
    New-Item -ItemType Directory -Force $mpvExtractDir | Out-Null
    Invoke-ExtractArchive -ArchivePath $mpvArchive -DestDir $mpvExtractDir -MemberPath 'libmpv-2.dll'
    $foundDll = Get-ChildItem -Path $mpvExtractDir -Recurse -Filter 'libmpv-2.dll' | Select-Object -First 1
    if (-not $foundDll) { throw "libmpv-2.dll not found inside $mpvArchive" }
    if ($foundDll.FullName -ne $cachedDll) {
        Copy-Item -Force $foundDll.FullName $cachedDll
    }
    Assert-Sha256 -Path $cachedDll -Expected $mpvDllSha256
}

if (-not $SkipLgplCheck) {
    $lgplScript = Join-Path $PSScriptRoot 'check-lgpl-mpv.ps1'
    & $lgplScript -BinaryPath $cachedDll -RequireBluray
    if ($LASTEXITCODE -ne 0) {
        throw "LGPL / libbluray verification failed for $cachedDll"
    }
}

# 2. Fetch & extract LGPL libbluray-j2se + libbluray-awt-j2se JARs for BD-J menus
$bdjArchive = Join-Path $CacheDir 'libbluray-1.5.1-1-x86_64.pkg.tar.zst'
$bdjExtractDir = Join-Path $CacheDir 'bdj-extracted'
$cachedJ2se = Join-Path $bdjExtractDir 'libbluray-j2se-1.5.1.jar'
$cachedAwt = Join-Path $bdjExtractDir 'libbluray-awt-j2se-1.5.1.jar'

$needJars = (-not (Test-Path $cachedJ2se)) -or (-not (Test-Path $cachedAwt))
if (-not $needJars) {
    $h1 = (Get-FileHash $cachedJ2se -Algorithm SHA256).Hash.ToLowerInvariant()
    $h2 = (Get-FileHash $cachedAwt -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($h1 -ne $bdjJ2seSha256 -or $h2 -ne $bdjAwtSha256) { $needJars = $true }
}

if ($needJars) {
    Invoke-DownloadWithRetry -Urls $bdjPkgUrls -OutFile $bdjArchive -ExpectedSha256 $bdjPkgSha256
    if (Test-Path $bdjExtractDir) { Remove-Item -Recurse -Force $bdjExtractDir }
    New-Item -ItemType Directory -Force $bdjExtractDir | Out-Null
    Invoke-ExtractArchive -ArchivePath $bdjArchive -DestDir $bdjExtractDir -MemberPath 'usr/share/java'
    $j2seSrc = Get-ChildItem -Path $bdjExtractDir -Recurse -Filter 'libbluray-j2se-*.jar' | Select-Object -First 1
    $awtSrc = Get-ChildItem -Path $bdjExtractDir -Recurse -Filter 'libbluray-awt-j2se-*.jar' | Select-Object -First 1
    if (-not $j2seSrc -or -not $awtSrc) {
        throw "BD-J JAR files not found inside $bdjArchive"
    }
    Copy-Item -Force $j2seSrc.FullName $cachedJ2se
    Copy-Item -Force $awtSrc.FullName $cachedAwt
    Assert-Sha256 -Path $cachedJ2se -Expected $bdjJ2seSha256
    Assert-Sha256 -Path $cachedAwt -Expected $bdjAwtSha256
}

# 3. Install into requested TargetDir or all active Windows Flutter build directories
$targets = @()
if ($TargetDir) {
    $resolved = [System.IO.Path]::GetFullPath($TargetDir, (Get-Location).Path)
    New-Item -ItemType Directory -Force $resolved | Out-Null
    $targets += $resolved
} else {
    $candidates = @(
        (Join-Path $app 'build\native_assets\windows'),
        (Join-Path $app 'build\windows\x64\runner\Debug'),
        (Join-Path $app 'build\windows\x64\runner\Release')
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { $targets += $c }
    }
    if ($targets.Count -eq 0) {
        $fallback = Join-Path $app 'build\native_assets\windows'
        New-Item -ItemType Directory -Force $fallback | Out-Null
        $targets += $fallback
    }
}

foreach ($dir in $targets) {
    Copy-Item -Force $cachedDll (Join-Path $dir 'libmpv-2.dll')
    $bdjDir = Join-Path $dir 'bdj'
    New-Item -ItemType Directory -Force $bdjDir | Out-Null
    Copy-Item -Force $cachedJ2se (Join-Path $bdjDir 'libbluray-j2se-1.5.1.jar')
    Copy-Item -Force $cachedAwt (Join-Path $bdjDir 'libbluray-awt-j2se-1.5.1.jar')
    Write-Host "Installed LGPL libmpv-2.dll (libbluray 1.5.2) + BD-J JARs -> $dir"
}
