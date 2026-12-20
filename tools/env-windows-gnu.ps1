# Fira Player 开发环境变量（Windows / GNU 工具链，复用自 moonmusic）
#
# 用法（PowerShell）：
#   . .\tools\env-windows-gnu.ps1

if (-not $env:FIRA_CARGO_HOME) {
    if ($env:LEKIS_CARGO_HOME) { $env:FIRA_CARGO_HOME = $env:LEKIS_CARGO_HOME }
    else { $env:FIRA_CARGO_HOME = Join-Path $env:USERPROFILE 'dev\cargo' }
}
if (-not $env:FIRA_RUSTUP_HOME) {
    if ($env:LEKIS_RUSTUP_HOME) { $env:FIRA_RUSTUP_HOME = $env:LEKIS_RUSTUP_HOME }
    else { $env:FIRA_RUSTUP_HOME = Join-Path $env:USERPROFILE 'dev\rustup' }
}
if (-not $env:FIRA_LLVM_MINGW_DIR) {
    $candidate = Get-ChildItem -Path (Join-Path $env:USERPROFILE 'dev\toolchains\llvm-mingw') -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1
    if ($candidate) { $env:FIRA_LLVM_MINGW_DIR = Join-Path $candidate.FullName 'bin' }
}
if (-not $env:FIRA_GNU_DLLTOOL_DIR) {
    foreach ($d in @('C:\msys64\ucrt64\bin', 'C:\msys64\mingw64\bin')) {
        if (Test-Path (Join-Path $d 'dlltool.exe')) { $env:FIRA_GNU_DLLTOOL_DIR = $d; break }
    }
}

$env:CARGO_HOME = $env:FIRA_CARGO_HOME
$env:RUSTUP_HOME = $env:FIRA_RUSTUP_HOME
if (-not $env:RUSTUP_TOOLCHAIN) { $env:RUSTUP_TOOLCHAIN = 'stable-x86_64-pc-windows-gnu' }

$dlltool = $null
if ($env:FIRA_GNU_DLLTOOL_DIR -and (Test-Path (Join-Path $env:FIRA_GNU_DLLTOOL_DIR 'dlltool.exe'))) {
    $dlltool = Join-Path $env:FIRA_GNU_DLLTOOL_DIR 'dlltool.exe'
    if (($env:Path -split ';') -notcontains $env:FIRA_GNU_DLLTOOL_DIR) {
        $env:Path = "$($env:FIRA_GNU_DLLTOOL_DIR);$env:Path"
    }
} elseif ($env:FIRA_LLVM_MINGW_DIR -and (Test-Path (Join-Path $env:FIRA_LLVM_MINGW_DIR 'llvm-dlltool.exe'))) {
    $dlltool = Join-Path $env:FIRA_LLVM_MINGW_DIR 'llvm-dlltool.exe'
    Write-Warning '找不到 GNU dlltool，退回 llvm-dlltool。'
}

if ($dlltool) {
    $env:CARGO_TARGET_X86_64_PC_WINDOWS_GNU_RUSTFLAGS = "-Cdlltool=$dlltool"
}

if ($env:FIRA_LLVM_MINGW_DIR -and (Test-Path $env:FIRA_LLVM_MINGW_DIR)) {
    $mingw = $env:FIRA_LLVM_MINGW_DIR
    $env:CC_x86_64_pc_windows_gnu = "$mingw\x86_64-w64-mingw32-clang.exe"
    $env:CXX_x86_64_pc_windows_gnu = "$mingw\x86_64-w64-mingw32-clang++.exe"
    $env:AR_x86_64_pc_windows_gnu = "$mingw\llvm-ar.exe"
}

$cargoBin = Join-Path $env:CARGO_HOME 'bin'
if (($env:Path -split ';') -notcontains $cargoBin) { $env:Path = "$cargoBin;$env:Path" }
