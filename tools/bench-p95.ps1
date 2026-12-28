# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Reproducible P95 latency telemetry benchmark wrapper (PowerShell).
#
# Usage:
#   pwsh -NoProfile -File tools/bench-p95.ps1 [-Release] [-Items 2048] [-Iterations 30] `
#     [-JsonOut p95-telemetry.json] [-MarkdownOut p95-summary.md] `
#     [-BudgetFirstScreenMs 250] [-BudgetStartupMs 150] [-BudgetSeekMs 100]

[CmdletBinding()]
param(
    [switch]$Release,
    [int]$Items = 2048,
    [int]$Iterations = 30,
    [string]$JsonOut = "",
    [string]$MarkdownOut = "",
    [Nullable[double]]$BudgetFirstScreenMs = $null,
    [Nullable[double]]$BudgetStartupMs = $null,
    [Nullable[double]]$BudgetSeekMs = $null
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($MarkdownOut) -and -not [string]::IsNullOrWhiteSpace($env:GITHUB_STEP_SUMMARY)) {
    $MarkdownOut = $env:GITHUB_STEP_SUMMARY
}

$cargoArgs = @(
    "run",
    "--manifest-path", "core/Cargo.toml",
    "-p", "fira-core",
    "--example", "bench_p95"
)
if ($Release) {
    $cargoArgs += "--release"
}

$cargoArgs += @(
    "--",
    "--items", "$Items",
    "--iterations", "$Iterations"
)
if (-not [string]::IsNullOrWhiteSpace($JsonOut)) {
    $cargoArgs += @("--json-out", $JsonOut)
}
if (-not [string]::IsNullOrWhiteSpace($MarkdownOut)) {
    $cargoArgs += @("--markdown-out", $MarkdownOut)
}
if ($null -ne $BudgetFirstScreenMs) {
    $cargoArgs += @("--budget-first-screen-ms", "$BudgetFirstScreenMs")
}
if ($null -ne $BudgetStartupMs) {
    $cargoArgs += @("--budget-startup-ms", "$BudgetStartupMs")
}
if ($null -ne $BudgetSeekMs) {
    $cargoArgs += @("--budget-seek-ms", "$BudgetSeekMs")
}

& cargo @cargoArgs
exit $LASTEXITCODE
