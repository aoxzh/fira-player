# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Builds a stripped minimal OpenJDK 21 LTS JRE (Azul Zulu / Eclipse Temurin) via `jlink`
# for zero-setup Blu-ray BD-J interactive disc menus.
#
# Hard requirements:
#   - MUST use Java 21 LTS (NEVER Java 24+ due to JEP 486 SecurityManager removal,
#     which breaks libbluray BD-J Xlet sandboxing).
#   - Kept as an isolated `bdj/jre/` runtime directory (OpenJDK GPLv2 + Classpath
#     Exception, with `legal/` preserved; never statically linked into MPL-2.0 code).
#
# Usage:
#   pwsh -NoProfile -File tools/build-bdj-jre.ps1
#   pwsh -NoProfile -File tools/build-bdj-jre.ps1 -TargetDir app/build/windows/x64/runner/Release
#   pwsh -NoProfile -File tools/build-bdj-jre.ps1 -OutputDir dist/custom/bdj/jre -Force
#   pwsh -NoProfile -File tools/build-bdj-jre.ps1 -DryRun

param(
    [string]$TargetDir = '',
    [string]$OutputDir = '',
    [string]$JdkHome = '',
    [switch]$Force,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'

$requiredModules = @(
    'java.base',
    'java.desktop',
    'java.logging',
    'java.xml',
    'java.datatransfer',
    'java.naming',
    'java.prefs'
)
$modulesCsv = $requiredModules -join ','

function Get-JdkVersionInfo {
    param([string]$HomeDir)
    if (-not $HomeDir -or -not (Test-Path $HomeDir)) { return $null }
    $jlinkExe = Join-Path $HomeDir 'bin\jlink.exe'
    $releaseFile = Join-Path $HomeDir 'release'
    if (-not (Test-Path $jlinkExe) -or -not (Test-Path $releaseFile)) { return $null }

    $content = Get-Content -Raw -Path $releaseFile
    $verMatch = [regex]::Match($content, 'JAVA_VERSION="([^"]+)"')
    if (-not $verMatch.Success) { return $null }
    $verString = $verMatch.Groups[1].Value
    $majorMatch = [regex]::Match($verString, '^(\d+)')
    if (-not $majorMatch.Success) { return $null }
    $major = [int]$majorMatch.Groups[1].Value

    return [pscustomobject]@{
        Home      = (Resolve-Path $HomeDir).Path
        Jlink     = (Resolve-Path $jlinkExe).Path
        Version   = $verString
        Major     = $major
    }
}

function Resolve-Jdk21 {
    param([string]$ExplicitHome)

    $rejected = @()

    if ($ExplicitHome) {
        $info = Get-JdkVersionInfo -HomeDir $ExplicitHome
        if (-not $info) {
            throw "Explicit -JdkHome does not contain bin\jlink.exe and release: $ExplicitHome"
        }
        if ($info.Major -ge 24) {
            throw "JDK $($info.Version) at $($info.Home) is Java 24+, which removed SecurityManager (JEP 486) and breaks libbluray BD-J. Install OpenJDK 21 LTS (Azul Zulu / Eclipse Temurin)."
        }
        if ($info.Major -ne 21) {
            throw "BD-J jlink build requires Java 21 LTS (found Java $($info.Version) at $($info.Home))."
        }
        return $info
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($envName in @('JAVA_HOME_21_X64', 'JAVA_HOME_21_ARM64', 'JAVA_HOME')) {
        $val = [System.Environment]::GetEnvironmentVariable($envName)
        if ($val) { $candidates.Add($val) }
    }

    $jlinkCmd = Get-Command jlink.exe -ErrorAction SilentlyContinue
    if ($jlinkCmd -and $jlinkCmd.Source) {
        $binDir = Split-Path -Parent $jlinkCmd.Source
        if ((Split-Path -Leaf $binDir) -ieq 'bin') {
            $candidates.Add((Split-Path -Parent $binDir))
        }
    }

    $programFiles = $env:ProgramFiles
    $localAppData = $env:LOCALAPPDATA
    $scanRoots = @()
    if ($programFiles) {
        $scanRoots += @(
            (Join-Path $programFiles 'Eclipse Adoptium'),
            (Join-Path $programFiles 'AdoptOpenJDK'),
            (Join-Path $programFiles 'Java'),
            (Join-Path $programFiles 'Microsoft'),
            (Join-Path $programFiles 'Zulu')
        )
    }
    if ($localAppData) {
        $scanRoots += @(
            (Join-Path $localAppData 'Programs\Zulu'),
            (Join-Path $localAppData 'Programs\Eclipse Adoptium')
        )
    }

    foreach ($scanRoot in $scanRoots) {
        if (-not (Test-Path $scanRoot)) { continue }
        Get-ChildItem -Path $scanRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $candidates.Add($_.FullName)
        }
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($cand in $candidates) {
        if (-not $cand) { continue }
        if (-not $seen.Add($cand)) { continue }
        $info = Get-JdkVersionInfo -HomeDir $cand
        if (-not $info) { continue }
        if ($info.Major -eq 21) {
            return $info
        }
        $rejected += "$($info.Version) ($($info.Home))"
    }

    $detail = if ($rejected.Count -gt 0) {
        " Found non-21 JDK(s): $($rejected -join '; ')."
    } else {
        " No JDK with jlink.exe was found."
    }
    throw "OpenJDK 21 LTS (Azul Zulu / Eclipse Temurin) is required for BD-J jlink (Java 24+ removed SecurityManager under JEP 486).$detail Set -JdkHome or JAVA_HOME to a JDK 21 installation."
}

if (-not $OutputDir) {
    if (-not $TargetDir) {
        $TargetDir = Join-Path $app 'build\windows\x64\runner\Release'
    }
    $resolvedTarget = [System.IO.Path]::GetFullPath($TargetDir, (Get-Location).Path)
    $OutputDir = Join-Path $resolvedTarget 'bdj\jre'
} else {
    $OutputDir = [System.IO.Path]::GetFullPath($OutputDir, (Get-Location).Path)
}

$jlinkArgs = @(
    '--add-modules', $modulesCsv,
    '--strip-debug',
    '--no-man-pages',
    '--no-header-files',
    '--compress=zip-6',
    '--output', $OutputDir
)

if ($DryRun) {
    Write-Host "[DryRun] Target JRE output: $OutputDir"
    Write-Host "[DryRun] Required modules:  $modulesCsv"
    try {
        $jdk = Resolve-Jdk21 -ExplicitHome $JdkHome
        Write-Host "[DryRun] Resolved JDK 21:   $($jdk.Version) ($($jdk.Home))"
        Write-Host "[DryRun] Command:           `"$($jdk.Jlink)`" $($jlinkArgs -join ' ')"
    } catch {
        Write-Host "[DryRun] JDK 21 check:      $_"
        Write-Host "[DryRun] Command template:  jlink $($jlinkArgs -join ' ')"
    }
    exit 0
}

# Skip rebuild if an existing valid Java 21 JRE is already installed (unless -Force).
$existingJvm = Join-Path $OutputDir 'bin\server\jvm.dll'
$existingRelease = Join-Path $OutputDir 'release'
$existingLegal = Join-Path $OutputDir 'legal'
if (-not $Force -and (Test-Path $existingJvm) -and (Test-Path $existingRelease) -and (Test-Path $existingLegal)) {
    $existingContent = Get-Content -Raw -Path $existingRelease
    if ($existingContent -match 'JAVA_VERSION="21(\.|")') {
        $mb = [math]::Round(((Get-ChildItem -Path $OutputDir -Recurse -File | Measure-Object -Property Length -Sum).Sum / 1MB), 1)
        Write-Host "Existing minimal BD-J JRE 21 already present at $OutputDir ($mb MB); skipping jlink (use -Force to rebuild)."
        exit 0
    }
}

$jdk = Resolve-Jdk21 -ExplicitHome $JdkHome
Write-Host "Building minimal BD-J JRE $($jdk.Version) using $($jdk.Jlink) ..."

$parentDir = Split-Path -Parent $OutputDir
New-Item -ItemType Directory -Force $parentDir | Out-Null

$stageDir = "$OutputDir.tmp"
if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }

$stageArgs = @(
    '--add-modules', $modulesCsv,
    '--strip-debug',
    '--no-man-pages',
    '--no-header-files',
    '--compress=zip-6',
    '--output', $stageDir
)

& $jdk.Jlink @stageArgs
if ($LASTEXITCODE -ne 0) {
    if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
    throw "jlink failed with exit code $LASTEXITCODE"
}

$stageJvm = Join-Path $stageDir 'bin\server\jvm.dll'
$stageRelease = Join-Path $stageDir 'release'
$stageLegal = Join-Path $stageDir 'legal'
if (-not (Test-Path $stageJvm)) {
    throw "jlink output is missing bin\server\jvm.dll: $stageDir"
}
if (-not (Test-Path $stageRelease)) {
    throw "jlink output is missing release metadata: $stageDir"
}
$stageReleaseText = Get-Content -Raw -Path $stageRelease
if ($stageReleaseText -notmatch 'JAVA_VERSION="21(\.|")') {
    if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
    throw "jlink output is not Java 21 LTS: $stageReleaseText"
}
if (-not (Test-Path $stageLegal)) {
    if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
    throw "OpenJDK legal/ directory missing in $stageDir (required for GPLv2+CE compliance)"
}

if (Test-Path $OutputDir) { Remove-Item -Recurse -Force $OutputDir }
Move-Item -Force $stageDir $OutputDir

$totalBytes = (Get-ChildItem -Path $OutputDir -Recurse -File | Measure-Object -Property Length -Sum).Sum
$sizeMb = [math]::Round($totalBytes / 1MB, 1)
Write-Host "PASS: Built minimal BD-J JRE $($jdk.Version) -> $OutputDir ($sizeMb MB, separate GPLv2+CE runtime)"
exit 0
