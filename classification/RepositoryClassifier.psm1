Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot/Public/Import-RepositoryClassificationCatalog.ps1"
. "$PSScriptRoot/Public/Get-RepositoryClassification.ps1"

$defaultCatalog = Import-RepositoryClassificationCatalog -Path (Join-Path $PSScriptRoot 'repository-types.json')

Export-ModuleMember -Function Get-RepositoryClassification, Import-RepositoryClassificationCatalog
