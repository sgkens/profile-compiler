[CmdletBinding()]
param(
    [string]$Configuration,
    [ValidateSet('All','GitLab','GitHub')][string]$Target = 'All',
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'dist'),
    [string]$ClassificationCatalog,
    [string]$Token,
    [switch]$ExportMetadata,
    [switch]$Check,
    [switch]$Strict
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'profile-compiler.psd1') -Force

try {
    Invoke-ProfileCompiler @PSBoundParameters
} catch {
    if ($_.Exception.Message -eq 'Check complete. Generated files differ.') {
        exit 1
    }
    throw
}
