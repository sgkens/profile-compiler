[CmdletBinding()]
param(
    [string]$Configuration = (Join-Path $PSScriptRoot 'config/profile.json'),
    [ValidateSet('All','GitLab','GitHub')][string]$Target = 'All',
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'dist'),
    [switch]$Check,
    [switch]$Strict
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing configuration: $Path" }
    return Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json -Depth 100
}
function Get-Property($Object, [string]$Name, $Default = $null) {
    if ($null -ne $Object -and $Object.PSObject.Properties[$Name]) { return $Object.$Name }
    return $Default
}
function Encode-Path([string]$Path) {
    return (($Path -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
}
function Format-Date($Value) {
    if (-not $Value) { return $null }
    try { return ([datetimeoffset]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture)).ToUniversalTime().ToString('dd MMM yyyy', [Globalization.CultureInfo]::InvariantCulture) }
    catch { return $null }
}
function Escape-Html($Value) {
    if ($null -eq $Value) { return '' }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value).Trim()
}
function Escape-Attribute($Value) {
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}
function Get-Icon($Icons, [string]$Key, [int]$Size = 15) {
    $entry = Get-Property (Get-Property $Icons 'icons') $Key
    if (-not $entry) { return '' }
    $file = Get-Property $entry 'file'
    if (-not $file -or $file -match '(^/|(^|/)\.\.(/|$)|[?#])') { return '' }
    $base = [string](Get-Property $Icons 'baseUrl' '')
    if ($base -notmatch '^https://') { return '' }
    $url = $base.TrimEnd('/') + '/' + (Encode-Path $file)
    $title = Get-Property $entry 'title' $Key
    $entryWidth = Get-Property $entry 'width'
    $entryHeight = Get-Property $entry 'height'
    if ($entryWidth -and $entryHeight) {
        return '<img src="{0}" alt="{1}" width="{2}" height="{3}">' -f (Escape-Attribute $url), (Escape-Attribute $title), [int]$entryWidth, [int]$entryHeight
    } elseif ($entryHeight) {
        return '<img src="{0}" alt="{1}" height="{2}">' -f (Escape-Attribute $url), (Escape-Attribute $title), [int]$entryHeight
    } else {
        return '<img src="{0}" alt="{1}" width="{2}" height="{2}">' -f (Escape-Attribute $url), (Escape-Attribute $title), $Size
    }
}
function Invoke-ProfileApi([string]$Url, [string]$Provider, [string]$Credential) {
    $headers = @{ 'User-Agent' = 'profile-compiler/0.1'; 'Accept' = 'application/json' }
    if ($Provider -eq 'github') { $headers.Accept = 'application/vnd.github+json' }
    if ($Credential) {
        $token = [Environment]::GetEnvironmentVariable($Credential)
        if ($token) {
            if ($Provider -eq 'gitlab') { $headers['PRIVATE-TOKEN'] = $token }
            else { $headers.Authorization = "Bearer $token" }
        }
    }
    try { return Invoke-RestMethod -Uri $Url -Headers $headers -TimeoutSec 20 -ErrorAction Stop }
    catch {
        $status = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
        if ($status -notin @(404,409)) {
            $reason = if ($status) { "HTTP $status" } else { $_.Exception.Message }
            Write-Warning "$Provider request failed ($reason): $Url"
            if ($Strict) { throw }
        }
        return $null
    }
}
function Get-Source($Source) {
    $provider = ([string]$Source.provider).ToLowerInvariant()
    $path = [string]$Source.repository
    if ($provider -notin @('gitlab','github') -or $path -notmatch '^[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)+$' -or $path -match '(^|/)\.\.?(\/|$)') {
        throw "Invalid provider or repository: $provider/$path"
    }
    $defaultCredential = if ($provider -eq 'gitlab') { 'GITLAB_TOKEN' } else { 'GITHUB_TOKEN' }
    $credential = [string](Get-Property $Source 'credential' $defaultCredential)
    $hostUrl = if ($provider -eq 'gitlab') { 'https://gitlab.com' } else { 'https://github.com' }
    $api = if ($provider -eq 'gitlab') { 'https://gitlab.com/api/v4/projects/' + [uri]::EscapeDataString($path) } else { 'https://api.github.com/repos/' + (Encode-Path $path) }
    $result = [ordered]@{ Provider=$provider; Repository=$path; Url="$hostUrl/$path"; Title=$null; Description=$null; LastCommitTitle=$null; LastCommitDate=$null; LastCommitSha=$null; PipelineStatus='none'; PipelineUrl=$null; LatestTag=$null; LatestRelease=$null; LatestReleaseUrl=$null }
    $repo = Invoke-ProfileApi $api $provider $credential
    if (-not $repo) { return [pscustomobject]$result }
    $result.Title = $repo.name
    $result.Description = $repo.description
    if ($provider -eq 'gitlab' -and $repo.web_url) { $result.Url = $repo.web_url }
    if ($provider -eq 'github' -and $repo.html_url) { $result.Url = $repo.html_url }
    $branch = $repo.default_branch
    if (-not $branch) { return [pscustomobject]$result }
    if ($provider -eq 'gitlab') {
        $commits = Invoke-ProfileApi "$api/repository/commits?ref_name=$([uri]::EscapeDataString($branch))&per_page=1" $provider $credential
        $pipeline = Invoke-ProfileApi "$api/pipelines?ref=$([uri]::EscapeDataString($branch))&per_page=1" $provider $credential
        $tags = Invoke-ProfileApi "$api/repository/tags?order_by=updated&sort=desc&per_page=1" $provider $credential
        $release = Invoke-ProfileApi "$api/releases/permalink/latest" $provider $credential
        if ($commits) { $result.LastCommitSha=$commits[0].id; $result.LastCommitTitle=$commits[0].title; $result.LastCommitDate=$commits[0].committed_date }
        if ($pipeline) { $result.PipelineStatus=$pipeline[0].status; $result.PipelineUrl=$pipeline[0].web_url }
        if ($tags) { $result.LatestTag=$tags[0].name }
        if ($release) { $result.LatestRelease=$release.name; $result.LatestReleaseUrl=$result.Url.TrimEnd('/') + '/-/releases/' + [uri]::EscapeDataString($release.tag_name) }
    } else {
        $commits = Invoke-ProfileApi "$api/commits?sha=$([uri]::EscapeDataString($branch))&per_page=1" $provider $credential
        $runs = Invoke-ProfileApi "$api/actions/runs?branch=$([uri]::EscapeDataString($branch))&per_page=1" $provider $credential
        $tags = Invoke-ProfileApi "$api/tags?per_page=1" $provider $credential
        $release = Invoke-ProfileApi "$api/releases/latest" $provider $credential
        if ($commits) { $result.LastCommitSha=$commits[0].sha; $result.LastCommitTitle=([string]$commits[0].commit.message -split "`n")[0]; $result.LastCommitDate=$commits[0].commit.committer.date }
        if ($runs -and $runs.workflow_runs -and $runs.workflow_runs.Count) {
            $run = $runs.workflow_runs[0]
            $result.PipelineStatus = if ($run.status -ne 'completed') { 'running' } elseif ($run.conclusion) { $run.conclusion } else { 'unknown' }
            $result.PipelineUrl = $run.html_url
        }
        if ($tags) { $result.LatestTag=$tags[0].name }
        if ($release) { $result.LatestRelease=$release.name; if (-not $result.LatestRelease) { $result.LatestRelease=$release.tag_name }; $result.LatestReleaseUrl=$release.html_url }
    }
    return [pscustomobject]$result
}
function Get-Project($Item) {
    $sources = @(Get-Property $Item 'sources' @())
    if (-not $sources.Count) { throw "Project '$($Item.name)' has no sources" }
    $data = @($sources | ForEach-Object { Get-Source $_ })
    $primaryIndex = 0
    for ($i=0; $i -lt $sources.Count; $i++) { if ((Get-Property $sources[$i] 'primary' $false) -eq $true) { $primaryIndex=$i; break } }
    for ($i=0; $i -lt $data.Count; $i++) { $data[$i] | Add-Member -NotePropertyName IsPrimary -NotePropertyValue ($i -eq $primaryIndex) -Force }
    $primary = $data[$primaryIndex]
    $metadata = $primary
    if (-not $metadata.Title) {
        $available = @($data | Where-Object Title | Select-Object -First 1)
        if ($available.Count) { $metadata = $available[0] }
    }
    $namespace = [string](Get-Property $Item 'namespace' (($primary.Repository -split '/')[0]))
    $iconsValue = Get-Property $Item 'icons'
    if ($null -eq $iconsValue) {
        # Back-compat: a single legacy `icon` string is treated as a one-element list.
        $legacyIcon = [string](Get-Property $Item 'icon' '')
        $icons = if ($legacyIcon) { @($legacyIcon) } else { @() }
    } else {
        $icons = @($iconsValue | Where-Object { $_ })
    }
    return [pscustomobject]@{ Name=[string](Get-Property $Item 'name' ($primary.Repository -split '/')[-1]); Namespace=$namespace; Status=[string](Get-Property $Item 'status' 'development'); Category=[string](Get-Property $Item 'category' 'other'); Icons=$icons; Featured=[bool](Get-Property $Item 'featured' $false); Title=[string](Get-Property $Item 'title' $metadata.Title); Description=[string](Get-Property $Item 'description' $metadata.Description); LastCommitTitle=$metadata.LastCommitTitle; LastCommitDate=$metadata.LastCommitDate; LastCommitSha=$metadata.LastCommitSha; PipelineStatus=$primary.PipelineStatus; PipelineUrl=$primary.PipelineUrl; LatestTag=$metadata.LatestTag; LatestRelease=$metadata.LatestRelease; LatestReleaseUrl=$metadata.LatestReleaseUrl; Sources=$data; Primary=$primary }
}
function Render-Project($Project, $Icons, [string]$Platform) {
    $title = if ($Project.Title) { $Project.Title } else { $Project.Name }
    $link = $Project.Primary.Url
    $statusIcon = Get-Icon $Icons "status-$($Project.Status)" 16
    $iconsHtml = [collections.generic.list[string]]::new()
    foreach ($iconKey in $Project.Icons) {
        $rendered = Get-Icon $Icons $iconKey 16
        if ($rendered) { $iconsHtml.Add($rendered) }
    }
    # A release or tag already implies "released"; the literal status word is only
    # useful when there's no version signal to carry that meaning (see ASSET-E001/UI-E003).
    $hasVersionSignal = [bool]$Project.LatestRelease -or [bool]$Project.LatestTag
    $parts = [collections.generic.list[string]]::new()
    $targetProvider = if ($Platform) { $Platform.ToLowerInvariant() } else { '' }
    $orderedSources = @($Project.Sources | Sort-Object -Property @{ Expression = { if ($targetProvider -and $_.Provider -eq $targetProvider) { 0 } else { 1 } } })
    foreach ($source in $orderedSources) {
        $providerIcon = Get-Icon $Icons $source.Provider 14
        $label = if ($providerIcon) { $providerIcon } else { Escape-Html $source.Provider }
        if (-not $source.IsPrimary) {
            $mirrorIcon = Get-Icon $Icons 'mirror' 14
            if ($mirrorIcon) { $label = "$mirrorIcon $label" }
        }
        $parts.Add(('<a href="{0}">{1}</a>' -f (Escape-Attribute $source.Url), $label))
    }
    if (-not $hasVersionSignal) {
        $parts.Add((Escape-Html $Project.Status))
    }
    if ($Project.PipelineStatus -ne 'none') {
        $ciIcon = Get-Icon $Icons "pipeline-$($Project.PipelineStatus)" 14
        $ciText = Escape-Html $Project.PipelineStatus
        $ciContent = if ($ciIcon) { "$ciIcon $ciText" } else { $ciText }
        if ($Project.PipelineUrl) {
            $parts.Add(('<a href="{0}">{1}</a>' -f (Escape-Attribute $Project.PipelineUrl), $ciContent))
        } else {
            $parts.Add($ciContent)
        }
    }
    if ($Project.LatestRelease) {
        $cleanRelease = [string]$Project.LatestRelease -replace '(?i)^release[:\s]\s*', ''
        if (-not $cleanRelease) { $cleanRelease = [string]$Project.LatestRelease }
        $escapedRelease = Escape-Html $cleanRelease
        $releaseIcon = Get-Icon $Icons 'release' 16
        $releaseContent = if ($releaseIcon) { "$releaseIcon $escapedRelease" } else { "release $escapedRelease" }
        if ($Project.LatestReleaseUrl) {
            $parts.Add(('<a href="{0}">{1}</a>' -f (Escape-Attribute $Project.LatestReleaseUrl), $releaseContent))
        } else {
            $parts.Add($releaseContent)
        }
    } elseif ($Project.LatestTag) {
        $parts.Add('tag ' + (Escape-Html $Project.LatestTag))
    }
    if ($Project.LastCommitDate) {
        $parts.Add('updated ' + (Format-Date $Project.LastCommitDate))
    }
    $prefixList = [collections.generic.list[string]]::new()
    if ($statusIcon) { $prefixList.Add($statusIcon) }
    foreach ($renderedIcon in $iconsHtml) { $prefixList.Add($renderedIcon) }
    $prefixHtml = if ($prefixList.Count) { ($prefixList -join ' ') + ' ' } else { '' }
    $titleHtml = '<a href="{0}"><strong>{1}</strong></a>' -f (Escape-Attribute $link), (Escape-Html $title)
    $description = Escape-Html $Project.Description
    $descHtml = if ($description) { "`n    $description<br>" } else { '' }
    $subHtml = '<small>' + ($parts -join ' · ') + '</small>'
    return "  <li>`n    $prefixHtml$titleHtml<br>$descHtml`n    $subHtml`n  </li>"
}
function ConvertTo-AsciiBannerSvg([string]$Text, [string]$Color = '#334155') {
    $rawLines = @($Text.Trim("`r`n") -split "`r?`n")
    if (-not $rawLines.Count) { return $null }
    $maxLen = ($rawLines | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum
    $fontSize = 14
    $lineHeight = [math]::Round($fontSize * 1.3, 2)
    # 0.62em is a safe upper-bound character-advance estimate across common monospace stacks
    # (Menlo/Consolas/SFMono run slightly narrower); better to pad than clip.
    $charWidth = [math]::Round($fontSize * 0.62, 2)
    $paddingX = 6
    $paddingY = 6
    $width = [math]::Ceiling(($maxLen * $charWidth) + ($paddingX * 2))
    $height = [math]::Ceiling(($rawLines.Count * $lineHeight) + ($paddingY * 2))
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + $width + ' ' + $height + '" role="img">')
    [void]$sb.Append('<text x="' + $paddingX + '" y="' + ($paddingY + $fontSize) + '" xml:space="preserve" font-family="ui-monospace,SFMono-Regular,Menlo,Consolas,monospace" font-size="' + $fontSize + '" fill="' + $Color + '">')
    for ($i = 0; $i -lt $rawLines.Count; $i++) {
        $escaped = [System.Net.WebUtility]::HtmlEncode($rawLines[$i])
        $dy = if ($i -eq 0) { '0' } else { [string]$lineHeight }
        [void]$sb.Append('<tspan x="' + $paddingX + '" dy="' + $dy + '">' + $escaped + '</tspan>')
    }
    [void]$sb.Append('</text></svg>')
    return $sb.ToString() + "`n"
}
function Render-Profile($Profile, $Projects, $Icons, [string]$Platform, [string]$AsciiHeader = $null) {
    $lines = [collections.generic.list[string]]::new()
    $name = [string](Get-Property $Profile 'name' 'Projects')
    # A hosted <img> banner (generated at build time by ConvertTo-AsciiBannerSvg) positions each
    # line with explicit SVG coordinates instead of relying on the host's `<pre>` line-height,
    # which GitHub sets to 1.45 and breaks the tight vertical adjacency this art depends on
    # (see RENDER-E004). Falls back to <pre>/<h1> when no base URL is configured to host it.
    $bannerUrl = $null
    if (-not [string]::IsNullOrWhiteSpace($AsciiHeader) -and [string](Get-Property $Icons 'baseUrl' '') -match '^https://') {
        $bannerUrl = ([string]$Icons.baseUrl).TrimEnd('/') + '/banner.svg'
    }
    if ($bannerUrl) {
        $lines.Add('<img src="' + (Escape-Attribute $bannerUrl) + '" alt="' + (Escape-Attribute $name) + '">')
    } elseif (-not [string]::IsNullOrWhiteSpace($AsciiHeader)) {
        $lines.Add("<pre>`n" + [System.Net.WebUtility]::HtmlEncode($AsciiHeader.Trim("`r`n")) + "`n</pre>")
    } elseif ($name -match '[\r\n]') {
        $lines.Add("<pre>`n" + [System.Net.WebUtility]::HtmlEncode($name.Trim("`r`n").TrimEnd()) + "`n</pre>")
    } else {
        $lines.Add('<h1>' + (Escape-Html $name) + '</h1>')
    }
    $lines.Add('')
    $tagline = Get-Property $Profile 'tagline'
    if ($tagline) {
        $lines.Add('<p>' + (Escape-Html $tagline) + '</p>')
        $lines.Add('')
    }
    $featuredTitle = [string](Get-Property $Profile 'featuredTitle' (Get-Property $Profile 'featuresTitle' (Get-Property (Get-Property $Profile 'titles') 'featured' (Get-Property (Get-Property $Profile 'titles') 'features' 'Featured'))))
    if (-not $featuredTitle) { $featuredTitle = 'Featured' }
    $projectsTitle = [string](Get-Property $Profile 'projectsTitle' (Get-Property $Profile 'projectTitle' (Get-Property (Get-Property $Profile 'titles') 'projects' (Get-Property (Get-Property $Profile 'titles') 'project' 'Projects'))))
    if (-not $projectsTitle) { $projectsTitle = 'Projects' }
    $featured = @($Projects | Where-Object Featured | Sort-Object -Property @{ Expression={ if ($_.LastCommitDate) { [datetimeoffset]$_.LastCommitDate } else { [datetimeoffset]::MinValue } }; Descending=$true })
    if ($featured.Count) {
        $lines.Add('<h2>' + (Escape-Html $featuredTitle) + '</h2>')
        $lines.Add('<ul>')
        foreach ($project in $featured) {
            $lines.Add((Render-Project $project $Icons $Platform))
        }
        $lines.Add('</ul>')
        $lines.Add('')
    }
    $lines.Add('<h2>' + (Escape-Html $projectsTitle) + '</h2>')
    foreach ($group in @($Projects | Group-Object Namespace | Sort-Object Name)) {
        $lines.Add('<h3>' + (Escape-Html $group.Name) + '</h3>')
        $lines.Add('<ul>')
        foreach ($project in @($group.Group | Sort-Object -Property @{ Expression={ if ($_.LastCommitDate) { [datetimeoffset]$_.LastCommitDate } else { [datetimeoffset]::MinValue } }; Descending=$true }, Name)) {
            $lines.Add((Render-Project $project $Icons $Platform))
        }
        $lines.Add('</ul>')
        $lines.Add('')
    }
    $heatmap = Get-Property $Profile 'heatmap'
    if ((Get-Property $heatmap 'enabled' $false) -and (Get-Property $heatmap 'url') -match '^https://') {
        $lines.Add('<h2>Activity</h2>')
        $lines.Add('<p><img src="' + (Escape-Attribute $heatmap.url) + '" alt="Activity heatmap"></p>')
        $lines.Add('')
    }
    $lines.Add('<p><small>Generated by profile-compiler · ' + (Escape-Html $Platform) + '</small></p>')
    return ($lines -join "`n") + "`n"
}

$configDir = Split-Path -Parent (Resolve-Path -LiteralPath $Configuration)
$profile = Read-JsonFile $Configuration
$repositoryPath = Join-Path $configDir ([string](Get-Property $profile 'repositoriesFile' 'repositories.json'))
$iconPath = Join-Path $configDir ([string](Get-Property $profile 'iconsFile' 'icons.json'))
$repoConfig = Read-JsonFile $repositoryPath
$icons = Read-JsonFile $iconPath
$asciiHeaderSetting = Get-Property $profile 'asciiHeaderFile' $null
$asciiHeader = $null
$asciiHeaderCandidate = if ($asciiHeaderSetting) { [string]$asciiHeaderSetting } else { 'ascii-header.txt' }
$asciiHeaderPath = Join-Path $configDir $asciiHeaderCandidate
if (Test-Path -LiteralPath $asciiHeaderPath -PathType Leaf) {
    $asciiHeader = [System.IO.File]::ReadAllText($asciiHeaderPath, [System.Text.Encoding]::UTF8)
} elseif ($asciiHeaderSetting) {
    Write-Warning "ASCII header file not found: $asciiHeaderPath"
    if ($Strict) { throw "Missing header file: $asciiHeaderPath" }
}
$projects = [collections.generic.list[object]]::new()
$seen = [collections.generic.hashset[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($item in @($repoConfig.projects)) {
    if ((Get-Property $item 'enabled' $true) -eq $false) { continue }
    $key = [string](Get-Property $item 'namespace' '') + '/' + [string](Get-Property $item 'name' '')
    if (-not $seen.Add($key)) { throw "Duplicate project: $key" }
    $projects.Add((Get-Project $item))
}
$different = $false
if ($asciiHeader) {
    $bannerPath = Join-Path (Join-Path $PSScriptRoot 'resources') 'banner.svg'
    $bannerSvg = ConvertTo-AsciiBannerSvg $asciiHeader
    $oldBanner = if (Test-Path -LiteralPath $bannerPath) { Get-Content -LiteralPath $bannerPath -Raw -Encoding utf8 } else { $null }
    if ($oldBanner -cne $bannerSvg) {
        $different = $true
        if (-not $Check) {
            [IO.File]::WriteAllText($bannerPath, $bannerSvg, [Text.UTF8Encoding]::new($false))
            Write-Host "Wrote $bannerPath"
        } else { Write-Host "Changed: $bannerPath" }
    } else { Write-Host "Unchanged: $bannerPath" }
}
$targets = if ($Target -eq 'All') { @('GitLab','GitHub') } else { @($Target) }
foreach ($platform in $targets) {
    $path = Join-Path (Join-Path $OutputDirectory $platform.ToLowerInvariant()) 'README.md'
    $content = Render-Profile $profile $projects $icons $platform $asciiHeader
    $old = if (Test-Path -LiteralPath $path) { Get-Content -LiteralPath $path -Raw -Encoding utf8 } else { $null }
    if ($old -cne $content) {
        $different = $true
        if (-not $Check) {
            New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
            [IO.File]::WriteAllText($path, $content, [Text.UTF8Encoding]::new($false))
            Write-Host "Wrote $path"
        } else { Write-Host "Changed: $path" }
    } else { Write-Host "Unchanged: $path" }
}
if ($Check -and $different) { exit 1 }
