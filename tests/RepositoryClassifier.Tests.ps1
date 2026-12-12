# Run from the repository root with pwsh -NoProfile -File tests/RepositoryClassifier.Tests.ps1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module "$PSScriptRoot/../classification/RepositoryClassifier.psm1"

function Assert-Equal($Actual, $Expected, [string]$Case) {
    if ($Actual -cne $Expected) { throw "$Case expected '$Expected', got '$Actual'" }
}

$desktop = Get-RepositoryClassification -Evidence @{
    paths=@('index.html','vite.config.ts','src-tauri/tauri.conf.json','Dockerfile','pnpm-workspace.yaml')
    languageShares=@{ 'TypeScript'=20; 'TSX'=30; 'Rust'=30; 'HTML'=20 }
}
Assert-Equal $desktop.primary.id 'desktop.tauri' 'Specific desktop type takes precedence'
Assert-Equal (($desktop.types.id) -join ',') 'desktop.tauri,web.vite,web.frontend' 'Secondary software types'
Assert-Equal (($desktop.traits.id) -join ',') 'trait.containerized,trait.workspace' 'Deployment and workspace traits'
Assert-Equal $desktop.primary.rules[0].evidence[0].value 'src-tauri/tauri.conf.json' 'Matched path explanation'
Assert-Equal ($desktop.stack.names -join ',') 'TypeScript,Rust' 'Stack aliases are grouped before ranking'
Assert-Equal $desktop.languageShares['TypeScript'] 50 'Normalized language share'

$extension = Get-RepositoryClassification -Evidence @{
    manifests=@{ 'manifest.json'=@{ manifest_version=3; name='Sample'; version='1.0' } }
}
Assert-Equal $extension.primary.id 'extension.browser' 'Browser extension manifest'

$unknown = Get-RepositoryClassification -Evidence @{
    paths=@('generated/report.html','vendor/project.godot','Dockerfile','manifest.json')
    languageShares=@{ HTML=82; TypeScript=18 }
    manifests=@{ 'package.json'=@{ bin=@{}; exports=@{} }; 'manifest.json'=@{ name='Ordinary manifest' } }
}
Assert-Equal $unknown.primary $null 'Incidental files and empty manifest entries'
Assert-Equal $unknown.traits[0].id 'trait.containerized' 'Docker support without an image classification'

$package = Get-RepositoryClassification -Evidence @{
    paths=@('vite.config.ts','index.html')
    manifests=@{ 'package.json'=@{ devDependencies=@{ next='1' }; private=$true; exports='./src/index.ts' } }
}
Assert-Equal $package.primary.id 'web.vite' 'Development dependency does not imply runtime framework'
Assert-Equal $package.types.Count 1 'Private package export is not a standalone type'

$override = Get-RepositoryClassification -Evidence @{ paths=@('index.html','vite.config.ts') } -Category 'git-mirroring'
Assert-Equal $override.primary.id 'tool.git-mirroring' 'Legacy category alias'
Assert-Equal $override.primary.origin 'configured' 'Override provenance'
Assert-Equal $override.types[0].id 'web.vite' 'Inferences retained with override'
Assert-Equal (Get-RepositoryClassification -Evidence @{} -Category 'internal-utility').primary.label 'Internal utility' 'Custom category'

$cases = @(
    @{ Id='mobile.flutter'; Paths=@('pubspec.yaml','.metadata','ios') }
    @{ Id='game.unity'; Paths=@('Assets','Packages','ProjectSettings') }
    @{ Id='data.dbt'; Paths=@('dbt_project.yml') }
    @{ Id='infra.helm'; Paths=@('Chart.yaml','values.yaml') }
    @{ Id='docs.mkdocs'; Paths=@('mkdocs.yml') }
    @{ Id='library.rust'; Paths=@('Cargo.toml','src/lib.rs') }
    @{ Id='project.dotnet'; Paths=@('Program.cs','Sample.csproj') }
)
foreach ($case in $cases) {
    $result = Get-RepositoryClassification -Evidence @{ paths=$case.Paths }
    Assert-Equal $result.primary.id $case.Id "Representative $($case.Id) classification"
}

$dotnet = Get-RepositoryClassification -Evidence @{
    manifests=@{
        'src/Site/Site.csproj'='<Project Sdk="Microsoft.NET.Sdk.Web" />'
        'src/Desktop/Desktop.csproj'='<Project><Sdk Name="Microsoft.NET.Sdk"/><PropertyGroup><OutputType>WinExe</OutputType><UseWPF>true</UseWPF></PropertyGroup></Project>'
        'src/Data/Data.fsproj'='<Project Sdk="Microsoft.NET.Sdk" xmlns="http://schemas.microsoft.com/developer/msbuild/2003"><PropertyGroup><OutputType>Library</OutputType><UseWPF>true</UseWPF></PropertyGroup></Project>'
        'test/Site.Tests/Site.Tests.csproj'='<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><PackAsTool>true</PackAsTool><IsTestProject>true</IsTestProject></PropertyGroup></Project>'
    }
}
Assert-Equal $dotnet.primary.id 'desktop.wpf' 'Specific .NET desktop project'
Assert-Equal ($dotnet.primary.rules[0].evidence[0].paths -join ',') 'src/Desktop/Desktop.csproj' 'Manifest provenance isolated to the executable'
Assert-Equal (($dotnet.types | Where-Object id -eq 'service.aspnet').rules[0].evidence[0].paths -join ',') 'src/Site/Site.csproj' 'ASP.NET SDK provenance'
Assert-Equal (($dotnet.types | Where-Object id -eq 'library.dotnet').rules[0].evidence[0].paths -join ',') 'src/Data/Data.fsproj' 'Namespaced MSBuild library'
Assert-Equal $dotnet.traits[0].id 'trait.dotnet-tests' '.NET test trait'
Assert-Equal @($dotnet.types | Where-Object id -eq 'cli.command-line').Count 0 'Test project is not a CLI tool'

$unresolved = Get-RepositoryClassification -Evidence @{
    paths=@('Conditional.csproj','Malformed.csproj','Unsafe.fsproj')
    manifests=@{
        'Conditional.csproj'='<Project><PropertyGroup><OutputType>Exe</OutputType></PropertyGroup><PropertyGroup Condition="false"><UseWPF>true</UseWPF></PropertyGroup></Project>'
        'Malformed.csproj'='<Project><Broken></Project>'
        'Unsafe.fsproj'='<!DOCTYPE Project [<!ENTITY flag "true">]><Project><PropertyGroup><PackAsTool>&flag;</PackAsTool></PropertyGroup></Project>'
    }
}
Assert-Equal ($unresolved.types.id -join ',') 'project.dotnet' 'Conditional properties and unsupported XML stay generic'

$blazor = Get-RepositoryClassification -Evidence @{ manifests=@{ 'Client.csproj'='<Project Sdk="Microsoft.NET.Sdk.BlazorWebAssembly/9.0.0" />' } }
Assert-Equal $blazor.primary.id 'web.blazor-wasm' 'Versioned SDK declaration'

$fixture = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
[void][IO.Directory]::CreateDirectory($fixture)
try {
    $catalog = Join-Path $fixture 'catalog.json'
    $evidence = Join-Path $fixture 'evidence.json'
    $custom = @{
        schemaVersion=1; catalogVersion='2.0.0'; stackPolicy=@{ dominantMin=70 }
        definitions=@(
            @{id='custom.z'; label='Z'; group='custom'; kind='type'; rules=@(@{id='custom-z'; confidence='high'; priority=90; all=@(@{paths=@('config/*.spec')})})}
            @{id='custom.a'; label='A'; group='custom'; kind='type'; rules=@(@{id='custom-a'; confidence='high'; priority=90; all=@(@{paths=@('config/*.spec')})})}
        )
    }
    ConvertTo-Json -InputObject $custom -Depth 12 | Set-Content -LiteralPath $catalog -Encoding utf8
    '{"paths":["config/nested/test.spec","config/main.spec"],"languageShares":{"Go":72,"Rust":28}}' | Set-Content -LiteralPath $evidence -Encoding utf8
    $loaded = Import-RepositoryClassificationCatalog -Path $catalog
    $result = Get-RepositoryClassification -EvidencePath $evidence -Catalog $loaded
    Assert-Equal $result.catalogVersion '2.0.0' 'Custom catalog version'
    Assert-Equal $result.primary.id 'custom.a' 'Stable tie break independent of catalog order'
    Assert-Equal $result.primary.rules[0].evidence.Count 1 'Glob does not cross path segments'
    Assert-Equal ($result.stack.names -join ',') 'Go' 'Custom stack policy'
    $custom.definitions[1].rules[0].id = 'custom-z'
    ConvertTo-Json -InputObject $custom -Depth 12 | Set-Content -LiteralPath $catalog -Encoding utf8
    try {
        $null = Get-RepositoryClassification -EvidencePath $evidence -CatalogPath $catalog
        throw 'Duplicate rule ID was accepted'
    } catch {
        if ($_.Exception.Message -notlike 'Invalid or duplicate repository rule*') { throw }
    }
} finally {
    [IO.Directory]::Delete($fixture, $true)
}

Write-Host 'Repository classifier tests passed.'
