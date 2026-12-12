# Run from the repository root with pwsh -NoProfile -File tests/TargetSegmentation.Tests.ps1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$requests = [Collections.Generic.List[string]]::new()
$capturedHeaders = [Collections.Generic.List[hashtable]]::new()
function global:Invoke-RestMethod {
    param([string]$Uri, [hashtable]$Headers, [int]$TimeoutSec, $ErrorAction)
    $requests.Add($Uri)
    $capturedHeaders.Add($Headers)
    switch -Wildcard ($Uri) {
        'https://gitlab.com/api/v4/projects/demo%2Fapp' {
            return [pscustomobject]@{ name='app'; description='GitLab desc'; web_url='https://gitlab.com/demo/app'; default_branch='main' }
        }
        'https://gitlab.com/api/v4/projects/demo%2Fapp/languages' { return [pscustomobject]@{ PowerShell=100 } }
        'https://gitlab.com/api/v4/projects/demo%2Fapp/repository/tree*' { return @() }
        'https://gitlab.com/api/v4/projects/demo%2Fapp/*' { return }
        'https://api.github.com/repos/demo/app' {
            return [pscustomobject]@{ name='app'; description='GitHub desc'; html_url='https://github.com/demo/app'; default_branch='main'; language='PowerShell' }
        }
        'https://api.github.com/repos/demo/app/languages' { return [pscustomobject]@{ PowerShell=1000 } }
        'https://api.github.com/repos/demo/app/contents/*' { return @() }
        'https://api.github.com/repos/demo/app/*' { return }
        default { throw "Unexpected mock request $Uri" }
    }
}

$fixture = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
[void][IO.Directory]::CreateDirectory($fixture)
try {
    $profile = Join-Path $fixture 'profile.json'
    $output = Join-Path $fixture 'dist'
    $compiler = Join-Path $PSScriptRoot '../Invoke-ProfileCompiler.ps1'
    Set-Content -LiteralPath $profile -Value '{"name":"Fixture","asciiHeaderFile":""}'
    Set-Content -LiteralPath (Join-Path $fixture 'repositories.json') -Value '{"projects":[{"name":"app","sources":[{"provider":"gitlab","repository":"demo/app","primary":true},{"provider":"github","repository":"demo/app"}]}]}'

    $requests.Clear()
    $capturedHeaders.Clear()
    & $compiler -Configuration $profile -OutputDirectory $output -Target GitHub -Token 'gh-cli-token' -Strict
    if (@($requests | Where-Object { $_ -like 'https://gitlab.com/*' }).Count -ne 0) {
        throw 'GitLab API was called when -Target GitHub was selected.'
    }
    if (@($requests | Where-Object { $_ -like 'https://api.github.com/*' }).Count -eq 0) {
        throw 'GitHub API was not called when -Target GitHub was selected.'
    }
    if ($capturedHeaders[0].Authorization -ne 'Bearer gh-cli-token') {
        throw 'CLI -Token was not sent as Bearer authorization for GitHub.'
    }

    $requests.Clear()
    $capturedHeaders.Clear()
    & $compiler -Configuration $profile -OutputDirectory $output -Target GitLab -Token 'gl-cli-token' -Strict
    if (@($requests | Where-Object { $_ -like 'https://api.github.com/*' }).Count -ne 0) {
        throw 'GitHub API was called when -Target GitLab was selected.'
    }
    if (@($requests | Where-Object { $_ -like 'https://gitlab.com/*' }).Count -eq 0) {
        throw 'GitLab API was not called when -Target GitLab was selected.'
    }
    if ($capturedHeaders[0]['PRIVATE-TOKEN'] -ne 'gl-cli-token') {
        throw 'CLI -Token was not sent as PRIVATE-TOKEN for GitLab.'
    }
} finally {
    [IO.Directory]::Delete($fixture, $true)
}

Write-Host 'Target segmentation tests passed.'
