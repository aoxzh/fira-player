# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Cross-Module Release Gate runner (PowerShell).
#
# Usage:
#   pwsh -NoProfile -File tools/run-release-gate.ps1 [-WithFlutter] [-ReleaseBench] `
#     [-JsonOut p95-telemetry.json] [-MarkdownOut p95-summary.md]

[CmdletBinding()]
param(
    [switch]$WithFlutter,
    [switch]$ReleaseBench,
    [string]$JsonOut = "",
    [string]$MarkdownOut = "",
    [int]$Items = 2048,
    [int]$Iterations = 25,
    [double]$BudgetFirstScreenMs = 600,
    [double]$BudgetStartupMs = 400,
    [double]$BudgetSeekMs = 300
)

$ErrorActionPreference = "Stop"

function Invoke-Checked {
    param([string]$Label, [scriptblock]$Action)
    Write-Host "==> $Label"
    & $Action
    if ($LASTEXITCODE -ne 0) {
        throw "Step failed ($Label) with exit code $LASTEXITCODE"
    }
}

Invoke-Checked "[1/4] Rust library, sync, scanner & VFS scenario tests" {
    cargo test --manifest-path core/Cargo.toml -p fira-library -p fira-sync -p fira-scanner -p fira-vfs
}

Invoke-Checked "[2/4] Rust core & loopback media server scenario tests" {
    cargo test --manifest-path core/Cargo.toml -p fira-core --lib
    if ($LASTEXITCODE -ne 0) { return }
    cargo test --manifest-path core/Cargo.toml -p fira-core --test stream_proxy_e2e
    if ($LASTEXITCODE -ne 0) { return }
    cargo test --manifest-path core/Cargo.toml -p fira-core --test p95_perf_and_release_gate -- --nocapture
}

Invoke-Checked "[3/4] fira-node SyncHub & HTTP integration tests" {
    cargo test --manifest-path core/bins/fira-node/Cargo.toml
}

Invoke-Checked "[4/4] P95 latency telemetry benchmark ($Items items, $Iterations iterations)" {
    $benchArgs = @{
        Items = $Items
        Iterations = $Iterations
        BudgetFirstScreenMs = $BudgetFirstScreenMs
        BudgetStartupMs = $BudgetStartupMs
        BudgetSeekMs = $BudgetSeekMs
    }
    if ($ReleaseBench) { $benchArgs.Release = $true }
    if (-not [string]::IsNullOrWhiteSpace($JsonOut)) { $benchArgs.JsonOut = $JsonOut }
    if (-not [string]::IsNullOrWhiteSpace($MarkdownOut)) { $benchArgs.MarkdownOut = $MarkdownOut }
    & pwsh -NoProfile -File tools/bench-p95.ps1 @benchArgs
}

if ($WithFlutter) {
    Invoke-Checked "[Flutter] Analyze & widget/unit test suite" {
        Push-Location app
        try {
            flutter analyze
            if ($LASTEXITCODE -ne 0) { return }
            flutter test
        } finally {
            Pop-Location
        }
    }
}

Write-Host "PASS: Cross-module release gate & P95 telemetry checks succeeded."
