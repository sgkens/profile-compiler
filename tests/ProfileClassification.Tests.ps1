# Run from the repository root with pwsh -NoProfile -File tests/ProfileClassification.Tests.ps1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$requests = [Collections.Generic.List[string]]::new()
function global:Invoke-RestMethod {
    param([string]$Uri, [hashtable]$Headers, [int]$TimeoutSec, $ErrorAction)
    $requests.Add($Uri)
    $api = 'https://gitlab.com/api/v4/projects/demo%2Fapp'
    switch -Wildcard ($Uri) {
        $api { return [pscustomobject]@{ name='app'; description='Sample'; web_url='https://gitlab.com/demo/app'; default_branch='main' } }
        "$api/languages" { return [pscustomobject]@{ 'C#'=89; HTML=11 } }
        "$api/repository/tree?ref=main&path=&*" {
            return ,@([pscustomobject]@{ path='App.slnx'; type='blob' },[pscustomobject]@{ path='src'; type='tree' })
        }
        "$api/repository/tree?ref=main&path=src&*" {
            return ,@([pscustomobject]@{ path='src/App.Web'; type='tree' })
        }
        "$api/repository/tree?ref=main&path=src%2FApp.Web&*" {
            return ,@([pscustomobject]@{ path='src/App.Web/App.Web.csproj'; type='blob' })
        }
        "$api/repository/files/src%2FApp.Web%2FApp.Web.csproj?ref=main" {
            $xml = '<Project Sdk="Microsoft.NET.Sdk.Web" />'
            $bytes = [byte[]]([Text.Encoding]::Unicode.GetPreamble() + [Text.Encoding]::Unicode.GetBytes($xml))
            return [pscustomobject]@{ encoding='base64'; content=[Convert]::ToBase64String($bytes) }
        }
        "$api/repository/commits?*" { return }
        "$api/repository/tags?*" { return }
        "$api/pipelines?*" { return }
        "$api/releases/permalink/latest" { return }
        default { throw "Unexpected mock request $Uri" }
    }
}

function Write-CustomCatalog([string]$Path, [string]$Label, [string]$Version) {
    $catalog = @{
        schemaVersion=1; catalogVersion=$Version
        definitions=@(
            @{ id='custom.web'; label=$Label; group='service'; kind='type'; rules=@(
                @{ id='custom-web-sdk'; confidence='high'; priority=98; all=@(@{ signals=@('dotnet:web-sdk') }) }
            ) }
        )
    }
    ConvertTo-Json -InputObject $catalog -Depth 12 | Set-Content -LiteralPath $Path -Encoding utf8
}

$fixture = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
[void][IO.Directory]::CreateDirectory($fixture)
try {
    $profile = Join-Path $fixture 'profile.json'
    $output = Join-Path $fixture 'dist'
    $compiler = Join-Path $PSScriptRoot '../Invoke-ProfileCompiler.ps1'
    Set-Content -LiteralPath $profile -Value '{"name":"Fixture","asciiHeaderFile":"","classificationCatalogFile":"profile-catalog.json"}'
    Set-Content -LiteralPath (Join-Path $fixture 'repositories.json') -Value '{"projects":[{"name":"app","sources":[{"provider":"gitlab","repository":"demo/app"}]}]}'
    Write-CustomCatalog (Join-Path $fixture 'profile-catalog.json') 'Organization web service' '2.1.0'
    Write-CustomCatalog (Join-Path $fixture 'cli-catalog.json') 'CLI-selected service' '2.2.0'

    & $compiler -Configuration $profile -OutputDirectory $output -Target All -ExportMetadata -Strict
    $jsonPath = Join-Path $output 'projects.json'
    $project = (Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json).projects[0]
    if ($project.classification.catalogVersion -ne '2.1.0' -or $project.classification.primary.id -ne 'custom.web' -or
        $project.summary -ne 'Organization web service, built with C#') { throw 'The profile catalog did not classify the web project.' }
    if ($project.classification.primary.rules[0].evidence[0].paths[0] -ne 'src/App.Web/App.Web.csproj') {
        throw 'The export omitted the nested manifest provenance.'
    }
    foreach ($target in @('github','gitlab')) {
        $readme = Get-Content -LiteralPath (Join-Path $output "$target/README.md") -Raw
        if ($readme -notmatch 'Organization web service, built with C#') { throw "Custom catalog label missing from the $target README." }
        if ($readme -notmatch '(?m)^# Fixture\r?\n') { throw "Markdown H1 header missing from the $target README." }
        if ($readme -notmatch '(?m)^- \*\*\[app\]\(https://gitlab\.com/demo/app\)\*\* - \*Sample\*  \r?\n  Organization web service, built with C# · \[GitLab\]\(https://gitlab\.com/demo/app\)') {
            throw "Expected Markdown project format missing from the $target README."
        }
        if ($readme -match '<[a-zA-Z!/][^>]*>') { throw "Unexpected HTML tag found in the $target README." }
    }
    if (@($requests | Where-Object { $_ -match '/repository/files/' }).Count -ne 1) { throw 'Expected one .NET manifest download.' }

    $cliCatalog = Join-Path $fixture 'cli-catalog.json'
    & $compiler -Configuration $profile -ClassificationCatalog $cliCatalog -OutputDirectory $output -Target GitLab -ExportMetadata -Strict
    $project = (Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json).projects[0]
    if ($project.classification.catalogVersion -ne '2.2.0' -or $project.summary -ne 'CLI-selected service, built with C#') {
        throw 'The CLI catalog did not override the profile catalog.'
    }
    $global:LASTEXITCODE = 0
    & $compiler -Configuration $profile -ClassificationCatalog $cliCatalog -OutputDirectory $output -Target GitLab -ExportMetadata -Strict -Check
    if ($LASTEXITCODE -ne 0) { throw 'Generated metadata was not reproducible.' }

    Set-Content -LiteralPath (Join-Path $fixture 'bad.json') -Value '{}'
    $requestCount = $requests.Count
    try {
        & $compiler -Configuration $profile -ClassificationCatalog (Join-Path $fixture 'bad.json') -OutputDirectory $output -Target GitHub
        throw 'An invalid catalog was accepted.'
    } catch {
        if ($_.Exception.Message -notlike 'Unsupported or incomplete repository catalog*') { throw }
    }
    if ($requests.Count -ne $requestCount) { throw 'The compiler contacted the provider before validating its catalog.' }
} finally {
    [IO.Directory]::Delete($fixture, $true)
}

Write-Host 'Profile classification integration tests passed.'
