Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'classification/RepositoryClassifier.psm1')

function Read-ConfigFile([string]$Path) {
    # Reads a JSON or YAML (.yml/.yaml) configuration file into PSCustomObjects.
    if (-not [System.IO.File]::Exists($Path)) { throw "Missing configuration: $Path" }
    $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    $extension = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($extension -notin @('.yml','.yaml')) { return $text | ConvertFrom-Json -Depth 100 }
    if (-not (Get-Command ConvertFrom-Yaml -ErrorAction SilentlyContinue)) {
        try { Import-Module powershell-yaml -ErrorAction Stop }
        catch { throw "YAML configuration requires the powershell-yaml module (Install-Module powershell-yaml -Scope CurrentUser): $Path" }
    }
    $data = ConvertFrom-Yaml -Yaml $text -Ordered
    if ($null -eq $data) { throw "Empty configuration: $Path" }
    # ConvertFrom-Yaml returns (ordered) hashtables; a JSON round trip normalizes them to the
    # PSCustomObject shape that Get-Property and every PSObject.Properties lookup expect.
    return $data | ConvertTo-Json -Depth 100 -Compress | ConvertFrom-Json -Depth 100
}
function Resolve-ConfigFile([string]$Directory, $Setting, [string]$BaseName) {
    # An explicit setting wins; otherwise probe <BaseName>.yml, .yaml, then .json.
    if ($Setting) { return [System.IO.Path]::Combine($Directory, [string]$Setting) }
    $found = [collections.generic.list[string]]::new()
    foreach ($extension in @('.yml','.yaml','.json')) {
        $candidate = [System.IO.Path]::Combine($Directory, $BaseName + $extension)
        if ([System.IO.File]::Exists($candidate)) { $found.Add($candidate) }
    }
    if (-not $found.Count) { return [System.IO.Path]::Combine($Directory, $BaseName + '.yml') }
    if ($found.Count -gt 1) { Write-Warning "Multiple $BaseName configuration files found; using $($found[0])" }
    return $found[0]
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
function Escape-MarkdownText($Value, [switch]$LinkText, [switch]$Italic) {
    if ($null -eq $Value) { return '' }
    $text = (([string]$Value) -replace '\r?\n', ' ').Trim()
    if (-not $text) { return '' }
    if ($LinkText) {
        $text = $text -replace '([\[\]\\])', '\$1'
    }
    if ($Italic) {
        $text = $text -replace '([\\*])', '\$1'
    }
    return $text
}
function Format-MarkdownLink([string]$Text, [string]$Url) {
    $safeText = Escape-MarkdownText $Text -LinkText
    $safeUrl = ([string]$Url).Trim() -replace ' ', '%20' -replace '\(', '%28' -replace '\)', '%29'
    return '[{0}]({1})' -f $safeText, $safeUrl
}
function Write-BuildProgress([string]$Message) {
    $percent = [math]::Floor(100 * $progress.Completed / $progress.Total)
    Write-Host ('[{0,3}%] {1}' -f $percent, ($Message -replace '[\x00-\x1F\x7F]', ' '))
}
function Invoke-ProfileApi([string]$Url, $Source, [string]$Data) {
    $provider = $Source.Provider
    Write-BuildProgress "Fetching $Data from $provider/$($Source.Repository)"
    $headers = @{ 'User-Agent' = 'profile-compiler/0.1'; 'Accept' = 'application/json' }
    if ($provider -eq 'github') { $headers.Accept = 'application/vnd.github+json' }
    $token = if ($script:Token) {
        $script:Token
    } elseif ($Source.Credential) {
        [Environment]::GetEnvironmentVariable($Source.Credential)
    } else {
        $null
    }
    if ($token) {
        if ($Provider -eq 'gitlab') { $headers['PRIVATE-TOKEN'] = $token }
        else { $headers.Authorization = "Bearer $token" }
    }
    try {
        if ($script:RestMethodInvoker) {
            return & $script:RestMethodInvoker -Uri $Url -Headers $headers -TimeoutSec 20 -ErrorAction Stop
        }
        return Microsoft.PowerShell.Utility\Invoke-RestMethod -Uri $Url -Headers $headers -TimeoutSec 20 -ErrorAction Stop
    }
    catch {
        $response = Get-Property $_.Exception 'Response'
        $status = if ($response) { [int]$response.StatusCode } else { 0 }
        if ($status -notin @(404,409)) {
            $reason = if ($status) { "HTTP $status" } else { $_.Exception.Message }
            if ($status -eq 403 -and $provider -eq 'github' -and -not $token) {
                $reason += " - rate limited; set $($Source.Credential) for 5,000 req/hr"
            }
            Write-Warning "$Provider request failed ($reason): $Url"
            if ($Strict) { throw }
        }
        return $null
    }
}
function New-SourceObject($Source) {
    $provider = ([string]$Source.provider).ToLowerInvariant()
    $path = [string]$Source.repository
    if ($provider -notin @('gitlab','github') -or $path -notmatch '^[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)+$' -or $path -match '(^|/)\.\.?(\/|$)') {
        throw "Invalid provider or repository: $provider/$path"
    }
    $defaultCredential = if ($provider -eq 'gitlab') { 'GITLAB_TOKEN' } else { 'GITHUB_TOKEN' }
    $credential = [string](Get-Property $Source 'credential' $defaultCredential)
    $hostUrl = if ($provider -eq 'gitlab') { 'https://gitlab.com' } else { 'https://github.com' }
    $api = if ($provider -eq 'gitlab') { 'https://gitlab.com/api/v4/projects/' + [uri]::EscapeDataString($path) } else { 'https://api.github.com/repos/' + (Encode-Path $path) }
    return [pscustomobject]@{
        Provider=$provider; Repository=$path; Url="$hostUrl/$path"; Api=$api; Credential=$credential; Branch=$null; Language=$null
        Title=$null; Description=$null; LastCommitTitle=$null; LastCommitDate=$null; LastCommitSha=$null
        PipelineStatus='none'; PipelineUrl=$null; LatestTag=$null; LatestRelease=$null; LatestReleaseUrl=$null; LatestReleaseDate=$null
    }
}
function Get-Source($Source) {
    $result = New-SourceObject $Source
    $provider = $result.Provider
    $api = $result.Api
    $repo = Invoke-ProfileApi $api $result 'repository metadata'
    if (-not $repo) { return $result }
    $result.Title = Get-Property $repo 'name'
    $result.Description = Get-Property $repo 'description'
    $result.Language = Get-Property $repo 'language'
    $repoUrl = Get-Property $repo $(if ($provider -eq 'gitlab') { 'web_url' } else { 'html_url' })
    if ($repoUrl) { $result.Url = $repoUrl }
    $result.Branch = Get-Property $repo 'default_branch'
    if (-not $result.Branch) { return $result }
    $branch = [uri]::EscapeDataString($result.Branch)
    if ($provider -eq 'gitlab') {
        $commits = Invoke-ProfileApi "$api/repository/commits?ref_name=$branch&per_page=1" $result 'latest commit'
        $pipeline = Invoke-ProfileApi "$api/pipelines?ref=$branch&per_page=1" $result 'latest pipeline'
        $tags = Invoke-ProfileApi "$api/repository/tags?order_by=updated&sort=desc&per_page=1" $result 'latest tag'
        $release = Invoke-ProfileApi "$api/releases/permalink/latest" $result 'latest release'
        if ($commits) { $result.LastCommitSha=$commits[0].id; $result.LastCommitTitle=$commits[0].title; $result.LastCommitDate=$commits[0].committed_date }
        if ($pipeline) { $result.PipelineStatus=$pipeline[0].status; $result.PipelineUrl=$pipeline[0].web_url }
        if ($tags) { $result.LatestTag=$tags[0].name }
        if ($release) {
            $result.LatestRelease=$release.name
            $result.LatestReleaseUrl=$result.Url.TrimEnd('/') + '/-/releases/' + [uri]::EscapeDataString($release.tag_name)
            $result.LatestReleaseDate=(Get-Property $release 'released_at' (Get-Property $release 'created_at'))
        }
    } else {
        $commits = Invoke-ProfileApi "$api/commits?sha=$branch&per_page=1" $result 'latest commit'
        $runs = Invoke-ProfileApi "$api/actions/runs?branch=$branch&per_page=1" $result 'latest workflow run'
        $tags = Invoke-ProfileApi "$api/tags?per_page=1" $result 'latest tag'
        $release = Invoke-ProfileApi "$api/releases/latest" $result 'latest release'
        if ($commits) { $result.LastCommitSha=$commits[0].sha; $result.LastCommitTitle=([string]$commits[0].commit.message -split "`n")[0]; $result.LastCommitDate=$commits[0].commit.committer.date }
        if ($runs -and $runs.workflow_runs -and $runs.workflow_runs.Count) {
            $run = $runs.workflow_runs[0]
            $result.PipelineStatus = if ($run.status -ne 'completed') { 'running' } elseif ($run.conclusion) { $run.conclusion } else { 'unknown' }
            $result.PipelineUrl = $run.html_url
        }
        if ($tags) { $result.LatestTag=$tags[0].name }
        if ($release) {
            $result.LatestRelease=$release.name
            if (-not $result.LatestRelease) { $result.LatestRelease=$release.tag_name }
            $result.LatestReleaseUrl=$release.html_url
            $result.LatestReleaseDate=(Get-Property $release 'published_at' (Get-Property $release 'created_at'))
        }
    }
    return $result
}
function Get-LanguageName([string]$Name) {
    switch ($Name) {
        'TSX' { 'TypeScript' }
        'JSX' { 'JavaScript' }
        default { $Name }
    }
}

function Get-LanguageShares($Source) {
    if (-not $Source.Branch) { return }
    $languages = Invoke-ProfileApi "$($Source.Api)/languages" $Source 'language breakdown'
    if (-not $languages) { return }
    $weights = @{}
    $total = 0.0
    foreach ($property in $languages.PSObject.Properties) {
        if ($property.Value -is [ValueType] -and [double]$property.Value -gt 0) {
            $weights[$property.Name] = [double]$property.Value
            $total += [double]$property.Value
        }
    }
    if ($Source.Provider -eq 'gitlab') { $total = 100 }
    foreach ($entry in $weights.GetEnumerator()) {
        [pscustomobject]@{ Name=$entry.Key; Share=(100 * $entry.Value / $total) }
    }
}

function Get-RepositoryEntries($Source, [string]$Directory = '') {
    $branch = [uri]::EscapeDataString($Source.Branch)
    $label = if ($Directory) { "files in $Directory" } else { 'repository root files' }
    if ($Source.Provider -eq 'github') {
        $path = Encode-Path $Directory
        $entries = Invoke-ProfileApi "$($Source.Api)/contents/${path}?ref=$branch" $Source $label
        foreach ($entry in $entries) { if (Get-Property $entry 'path') { $entry } }
        return
    }
    $path = [uri]::EscapeDataString($Directory)
    $page = 1
    do {
        $entries = Invoke-ProfileApi "$($Source.Api)/repository/tree?ref=$branch&path=$path&per_page=100&page=$page" $Source $label
        foreach ($entry in $entries) { if (Get-Property $entry 'path') { $entry } }
        $page++
    } while ($null -ne $entries -and @($entries).Count -eq 100)
}

function Get-RepositoryManifestText($Source, [string]$Path) {
    $branch = [uri]::EscapeDataString($Source.Branch)
    $url = if ($Source.Provider -eq 'github') {
        $encodedPath = Encode-Path $Path
        "$($Source.Api)/contents/${encodedPath}?ref=$branch"
    } else {
        $encodedPath = [uri]::EscapeDataString($Path)
        "$($Source.Api)/repository/files/${encodedPath}?ref=$branch"
    }
    $file = Invoke-ProfileApi $url $Source $Path
    $content = Get-Property $file 'content'
    if ((Get-Property $file 'encoding') -ne 'base64' -or -not $content -or $content.Length -gt 360000) { return }
    try {
        $bytes = [Convert]::FromBase64String($content)
        if ($bytes.Length -gt 262144) { return }
        $reader = [IO.StreamReader]::new([IO.MemoryStream]::new($bytes), [Text.Encoding]::UTF8, $true)
        try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
    } catch {
        Write-BuildProgress "Could not read $Path from $($Source.Provider)/$($Source.Repository)"
    }
}

function Get-ProjectEvidence($Source, $Languages, [bool]$InspectFiles) {
    $shares = [ordered]@{}
    foreach ($language in $Languages) { $shares[$language.Name] = $language.Share }
    $root = @()
    $paths = @()
    $manifests = @{}
    if ($InspectFiles -and $Source.Branch) {
        $rootEntries = @(Get-RepositoryEntries $Source)
        $root = @($rootEntries | ForEach-Object path)
        $projectFilePattern = '\.(csproj|fsproj|vbproj)$'
        $dotnetLayout = ($root -match '\.(csproj|fsproj|vbproj|sln|slnx)$') -or
            ('Directory.Build.props' -cin $root) -or
            @($Languages | Where-Object { $_.Name -in @('C#','F#','Visual Basic .NET') -and $_.Share -ge 25 }).Count -gt 0
        $srcEntries = @(if ('src' -cin $root -and ($dotnetLayout -or 'Cargo.toml' -cin $root -or 'package.json' -cin $root)) {
            Get-RepositoryEntries $Source 'src'
        })
        $paths = @(
            $root
            $srcEntries | ForEach-Object path
            if ('src-tauri' -cin $root) { Get-RepositoryEntries $Source 'src-tauri' | ForEach-Object path }
            if ('config' -cin $root -and 'Gemfile' -cin $root) { Get-RepositoryEntries $Source 'config' | ForEach-Object path }
            if ($ExportMetadata -and '.github' -cin $root) { Get-RepositoryEntries $Source '.github/workflows' | ForEach-Object path }
        )
        foreach ($file in @('package.json','manifest.json')) {
            if ($file -cin $root) {
                $text = Get-RepositoryManifestText $Source $file
                if ($text) {
                    try { $manifests[$file] = ConvertFrom-Json -InputObject $text -Depth 30 }
                    catch { Write-BuildProgress "Could not parse $file from $($Source.Provider)/$($Source.Repository)" }
                }
            }
        }
        if ($dotnetLayout) {
            $supportProject = '(^|[/._-])(tests?|fixtures?|examples?|samples?|docs?|benchmarks?)([/._-]|$)'
            $generatedPath = '(^|/)(obj|bin|vendor|node_modules|\.[^/]+)(/|$)'
            $projectPaths = @($paths -match $projectFilePattern | Where-Object { $_ -notmatch $generatedPath })
            if (@($projectPaths -notmatch $supportProject).Count -lt 3) {
                $dirs = @(
                    foreach ($entry in @($srcEntries | Sort-Object -Culture en-US -CaseSensitive path) + @($rootEntries | Sort-Object -Culture en-US -CaseSensitive path)) {
                        if ((Get-Property $entry 'type') -in @('dir','tree') -and $entry.path -cne 'src' -and
                            $entry.path -notmatch $generatedPath -and $entry.path -notmatch $supportProject) { $entry.path }
                    }
                )
                foreach ($directory in ($dirs | Select-Object -First 3)) {
                    $children = @(Get-RepositoryEntries $Source $directory | ForEach-Object path)
                    $paths += $children
                    $projectPaths += @($children -match $projectFilePattern | Where-Object { $_ -notmatch $generatedPath })
                    if (@($projectPaths -notmatch $supportProject).Count -ge 3) { break }
                }
            }
            $projectOrder = @{ Expression = { [int]($_ -match $supportProject) } }
            foreach ($file in ($projectPaths | Sort-Object -Culture en-US -CaseSensitive -Unique -Property $projectOrder, { $_ } | Select-Object -First 3)) {
                $text = Get-RepositoryManifestText $Source $file
                if ($text) { $manifests[$file] = $text }
            }
        }
    }
    return @{ paths=$paths; rootPathCount=$root.Count; languageShares=$shares; manifests=$manifests }
}

function Get-ProjectSummary($Item, $Source) {
    $category = ([string](Get-Property $Item 'category')).Trim()
    $stack = @((Get-Property $Item 'stack') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { ([string]$_).Trim() })
    $inferType = -not $category -or $category -eq 'other'
    $languages = @(if ($ExportMetadata -or -not $stack.Count -or $inferType) { Get-LanguageShares $Source })
    $evidence = Get-ProjectEvidence $Source $languages ($ExportMetadata -or $inferType)
    $classification = Get-RepositoryClassification -Evidence $evidence -Category $category @script:classificationOptions
    $type = Get-Property $classification.primary 'label'
    $basis = if ($stack.Count) { 'configured' } else { 'unknown' }
    $primarily = $false
    if (-not $stack.Count) {
        if ($classification.stack.names.Count) {
            $stack = $classification.stack.names
            $primarily = $classification.stack.primarily
            $basis = 'language-shares'
        } elseif (-not $classification.languageShares.Count) {
            $legacyNames = @{ powershell='PowerShell'; javascript='JavaScript'; typescript='TypeScript'; sql='SQL'; dotnet='.NET'; rust='Rust'; zig='Zig'; gnubash='Shell'; nodejs='Node.js'; tauri='Tauri'; docker='Docker'; 'eleventy-light'='Eleventy'; hugo='Hugo'; jekyll='Jekyll' }
            $legacyIcons = @(Get-Property $Item 'icons' (Get-Property $Item 'icon'))
            $stack = @(foreach ($icon in $legacyIcons) { if ($icon -and $legacyNames.ContainsKey([string]$icon)) { $legacyNames[[string]$icon] } })
            if ($stack.Count) {
                $basis = 'legacy-icons'
            } elseif ($Source.Language) {
                $stack = @(Get-LanguageName $Source.Language)
                $primarily = $true
                $basis = 'provider-language'
            }
        }
    }
    $label = $type
    if ($stack.Count -and -not ($type -and $stack.Count -eq 1 -and $type -match ('(?<!\w)' + [regex]::Escape($stack[0]) + '(?!\w)'))) {
        $stackText = if ($stack.Count -gt 1) { ($stack[0..($stack.Count - 2)] -join ', ') + ' and ' + $stack[-1] } else { $stack[0] }
        $phrase = if ($primarily) { "primarily $stackText" } else { "built with $stackText" }
        $label = if ($type) { "$type, $phrase" } else { $phrase.Substring(0,1).ToUpperInvariant() + $phrase.Substring(1) }
    }
    return [pscustomobject]@{
        Text=$label; Classification=$classification; Stack=$stack; StackBasis=$basis; StackPrimarily=$primarily
        EvidenceCoverage=[ordered]@{
            repositoryMetadataAvailable=[bool]$Source.Title
            rootPathsObserved=$evidence.rootPathCount
            pathsObserved=$evidence.paths.Count
            languageBreakdownAvailable=($classification.languageShares.Count -gt 0)
            manifestsRead=@($evidence.manifests.Keys | Sort-Object -Culture en-US -CaseSensitive)
        }
    }
}

function Get-Project($Item) {
    $sources = @(Get-Property $Item 'sources' @())
    if (-not $sources.Count) { throw "Project '$($Item.name)' has no sources" }
    $activeProvider = if ($Target -ne 'All') { $Target.ToLowerInvariant() } else { $null }
    $data = @($sources | ForEach-Object {
        $provider = ([string](Get-Property $_ 'provider' '')).ToLowerInvariant()
        if (-not $activeProvider -or $provider -eq $activeProvider) { Get-Source $_ }
        else { New-SourceObject $_ }
    })
    $primaryIndex = 0
    if ($activeProvider) {
        for ($i=0; $i -lt $data.Count; $i++) {
            if ($data[$i].Provider -eq $activeProvider -and (Get-Property $sources[$i] 'primary' $false) -eq $true) { $primaryIndex=$i; break }
            if ($data[$i].Provider -eq $activeProvider -and $data[$primaryIndex].Provider -ne $activeProvider) { $primaryIndex=$i }
        }
    } else {
        for ($i=0; $i -lt $sources.Count; $i++) { if ((Get-Property $sources[$i] 'primary' $false) -eq $true) { $primaryIndex=$i; break } }
    }
    $primary = $data[$primaryIndex]
    $metadata = $primary
    if (-not $metadata.Title) {
        $available = @($data | Where-Object Title | Select-Object -First 1)
        if ($available.Count) { $metadata = $available[0] }
    }
    $namespace = [string](Get-Property $Item 'namespace' (($primary.Repository -split '/')[0]))
    $summary = Get-ProjectSummary $Item $metadata
    return [pscustomobject]@{
        Name=[string](Get-Property $Item 'name' ($primary.Repository -split '/')[-1]); Namespace=$namespace
        Status=[string](Get-Property $Item 'status' 'development'); Summary=$summary.Text; Featured=[bool](Get-Property $Item 'featured' $false)
        Title=[string](Get-Property $Item 'title' $metadata.Title); Description=[string](Get-Property $Item 'description' $metadata.Description)
        LastCommitTitle=$metadata.LastCommitTitle; LastCommitDate=$metadata.LastCommitDate; LastCommitSha=$metadata.LastCommitSha
        PipelineStatus=$primary.PipelineStatus; PipelineUrl=$primary.PipelineUrl
        LatestTag=$metadata.LatestTag; LatestRelease=$metadata.LatestRelease; LatestReleaseUrl=$metadata.LatestReleaseUrl; LatestReleaseDate=$metadata.LatestReleaseDate
        Sources=$data; Primary=$primary; SummaryData=$summary; EvidenceSource=$metadata
    }
}
function Render-Project($Project, [string]$Platform) {
    $title = if ($Project.Title) { $Project.Title } else { $Project.Name }
    $link = $Project.Primary.Url
    $hasVersionSignal = [bool]$Project.LatestRelease -or [bool]$Project.LatestTag
    $parts = [collections.generic.list[string]]::new()
    if ($Project.Summary) { $parts.Add((Escape-MarkdownText $Project.Summary)) }
    $targetProvider = if ($Platform) { $Platform.ToLowerInvariant() } else { '' }
    $orderedSources = @($Project.Sources | Sort-Object -Property @{ Expression = { if ($targetProvider -and $_.Provider -eq $targetProvider) { 0 } else { 1 } } })
    foreach ($source in $orderedSources) {
        $label = if ($source.Provider -eq 'github') { 'GitHub' } else { 'GitLab' }
        $parts.Add((Format-MarkdownLink $label $source.Url))
    }
    if (-not $hasVersionSignal -and $Project.Status) {
        $status = if ($Project.Status -eq 'development') { '🚧 In development' } else { $Project.Status }
        $parts.Add((Escape-MarkdownText $status))
    }
    if ($Project.PipelineStatus -ne 'none') {
        $ciContent = 'CI ' + (Escape-MarkdownText ($Project.PipelineStatus -replace '_', ' '))
        if ($Project.PipelineUrl) {
            $parts.Add((Format-MarkdownLink $ciContent $Project.PipelineUrl))
        } else {
            $parts.Add($ciContent)
        }
    }
    if ($Project.LatestRelease) {
        $cleanRelease = [string]$Project.LatestRelease -replace '(?i)^release[:\s]\s*', ''
        if (-not $cleanRelease) { $cleanRelease = [string]$Project.LatestRelease }
        $releaseContent = 'release ' + (Escape-MarkdownText $cleanRelease)
        $releaseMd = if ($Project.LatestReleaseUrl) {
            Format-MarkdownLink $releaseContent $Project.LatestReleaseUrl
        } else {
            $releaseContent
        }
        $parts.Add("✅ $releaseMd")
    } elseif ($Project.LatestTag) {
        $parts.Add('tag ' + (Escape-MarkdownText $Project.LatestTag))
    }
    if ($Project.LastCommitDate) {
        $parts.Add('updated ' + (Format-Date $Project.LastCommitDate))
    }
    $titleMd = '**' + (Format-MarkdownLink $title $link) + '**'
    $description = Escape-MarkdownText $Project.Description -Italic
    $descMd = if ($description) { " - *$description*" } else { '' }
    $head = "- $titleMd$descMd"
    if (-not $parts.Count) { return $head }
    return "$head  `n  " + ($parts -join ' · ')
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
function Get-CommitTimestamp($Project) {
    if (-not $Project -or -not $Project.LastCommitDate) { return [datetimeoffset]::MinValue }
    try { return [datetimeoffset]$Project.LastCommitDate }
    catch { return [datetimeoffset]::MinValue }
}
function Get-ProjectGroups($Projects, $Profile) {
    # Orders namespace groups for the Projects section. `groups.personal` namespaces merge into
    # one group (key `personal`) that leads by default; `groups.order` lists group keys
    # (namespaces, or `personal` to move it) in display order; unlisted groups follow
    # alphabetically.
    $settings = Get-Property $Profile 'groups'
    $personal = [collections.generic.hashset[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($ns in @(Get-Property $settings 'personal' @())) { if ($ns) { [void]$personal.Add([string]$ns) } }
    $personalTitle = [string](Get-Property $settings 'personalTitle' 'Personal')
    $titles = Get-Property $settings 'titles'
    $byKey = [ordered]@{}
    foreach ($project in $Projects) {
        $key = if ($personal.Contains($project.Namespace)) { 'personal' } else { ([string]$project.Namespace).ToLowerInvariant() }
        if (-not $byKey.Contains($key)) {
            $title = if ($key -eq 'personal') { $personalTitle } else { [string](Get-Property $titles $project.Namespace $project.Namespace) }
            $byKey[$key] = [pscustomobject]@{ Key = $key; Title = $title; Projects = [collections.generic.list[object]]::new() }
        }
        $byKey[$key].Projects.Add($project)
    }
    $order = [collections.generic.list[string]]::new()
    foreach ($entry in @(Get-Property $settings 'order' @())) { if ($entry) { $order.Add(([string]$entry).ToLowerInvariant()) } }
    if ($personal.Count -and -not $order.Contains('personal')) { $order.Insert(0, 'personal') }
    $result = [collections.generic.list[object]]::new()
    foreach ($key in $order) {
        if ($byKey.Contains($key)) { $result.Add($byKey[$key]); $byKey.Remove($key) }
        else { Write-Warning "groups.order entry '$key' matches no project group" }
    }
    foreach ($key in @($byKey.Keys | Sort-Object -Property @{ Expression={
        $latest = [datetimeoffset]::MinValue
        foreach ($p in $byKey[$_].Projects) {
            $ts = Get-CommitTimestamp $p
            if ($ts -gt $latest) { $latest = $ts }
        }
        $latest
    }; Descending=$true }, { $_ })) { $result.Add($byKey[$key]) }
    return $result
}
function ConvertTo-BannerImage($Item, [string]$Label) {
    # Renders one image (a single banner or one tile) as `<img>`, wrapped in `<a>` when linked.
    # Returns the HTML, or throws a message naming $Label when the entry is invalid.
    $url = [string](Get-Property $Item 'url' '')
    $link = [string](Get-Property $Item 'link' '')
    if ($url -notmatch '^https://[^\s"<>]+$') { throw "${Label}: url must be an https:// URL" }
    if ($link -and $link -notmatch '^https://[^\s"<>]+$') { throw "${Label}: link must be an https:// URL" }
    $img = '<img src="' + (Escape-Attribute $url) + '" alt="' + (Escape-Attribute (Get-Property $Item 'alt' 'banner')) + '"'
    $width = Get-Property $Item 'width'
    $height = Get-Property $Item 'height'
    if ($width) { $img += ' width="' + [int]$width + '"' }
    if ($height) { $img += ' height="' + [int]$height + '"' }
    $img += '>'
    if ($link) { $img = '<a href="' + (Escape-Attribute $link) + '">' + $img + '</a>' }
    return $img
}
function Get-ProfileBanners($Profile, $BannerConfig = $null) {
    # Normalizes `banners.yml` and `profile` `banners` entries (externally hosted images such as
    # flamedx SVGs) keyed by placement slot. Single-image banners without HTML-only attributes
    # (`align`, `width`, `height`) render as pure Markdown; aligned, sized, or tiled banners render
    # as HTML. Invalid entries are skipped with a warning, or throw under -Strict.
    $result = [collections.generic.list[object]]::new()
    $entries = @(@(Get-Property $BannerConfig 'banners' @()) + @(Get-Property $Profile 'banners' @()))
    $index = -1
    foreach ($item in $entries) {
        $index++
        $label = "banners[$index]"
        try {
            $placement = ([string](Get-Property $item 'placement' 'after:header')).Trim()
            $align = ([string](Get-Property $item 'align' '')).ToLowerInvariant()
            $targets = @(Get-Property $item 'targets' @('github','gitlab') | ForEach-Object { ([string]$_).ToLowerInvariant() })
            if ($placement -notmatch '^(before|after):(header|profile|featured|projects|group:[A-Za-z0-9_.-]+|released|activity|footer)$') { throw "${label}: invalid placement '$placement'" }
            $slot = $Matches[1].ToLowerInvariant() + ':' + $Matches[2].ToLowerInvariant()
            if ($align -and $align -notin @('left','center','right')) { throw "${label}: align must be left, center or right" }
            if (-not $targets.Count -or @($targets | Where-Object { $_ -notin @('github','gitlab') }).Count) { throw "${label}: targets may only contain github and gitlab" }
            $rendered = $null
            if ($item.PSObject.Properties['tiles']) {
                if (Get-Property $item 'url') { throw "${label}: set either url or tiles, not both" }
                $tiles = @($item.tiles)
                if (-not $tiles.Count) { throw "${label}: tiles must not be empty" }
                # Tiles are joined with no whitespace: any space or newline between inline images
                # renders as a visible gap and breaks the alignment the tiles are designed for.
                $body = [System.Text.StringBuilder]::new()
                for ($t = 0; $t -lt $tiles.Count; $t++) {
                    [void]$body.Append((ConvertTo-BannerImage $tiles[$t] "$label.tiles[$t]"))
                }
                $open = if ($align) { '<p align="' + $align + '">' } else { '<p>' }
                $rendered = $open + $body.ToString() + '</p>'
            } else {
                $width = Get-Property $item 'width'
                $height = Get-Property $item 'height'
                if (-not $align -and -not $width -and -not $height) {
                    $url = [string](Get-Property $item 'url' '')
                    $link = [string](Get-Property $item 'link' '')
                    if ($url -notmatch '^https://[^\s"<>]+$') { throw "${label}: url must be an https:// URL" }
                    if ($link -and $link -notmatch '^https://[^\s"<>]+$') { throw "${label}: link must be an https:// URL" }
                    $alt = Escape-MarkdownText (Get-Property $item 'alt' 'banner') -LinkText
                    $rendered = "![$alt]($url)"
                    if ($link) { $rendered = "[$rendered]($link)" }
                } else {
                    $body = ConvertTo-BannerImage $item $label
                    $open = if ($align) { '<p align="' + $align + '">' } else { '<p>' }
                    $rendered = $open + $body + '</p>'
                }
            }
        } catch {
            if ($Strict) { throw }
            Write-Warning "$($_.Exception.Message); skipped"
            continue
        }
        $result.Add([pscustomobject]@{ Slot = $slot; Targets = $targets; Html = $rendered })
    }
    return $result
}
function Add-BannerSlot($Lines, $Banners, [string]$Platform, [string]$Slot) {
    $platformKey = $Platform.ToLowerInvariant()
    foreach ($banner in $Banners) {
        if ($banner.Slot -ne $Slot -or $platformKey -notin $banner.Targets) { continue }
        $Lines.Add($banner.Html)
        $Lines.Add('')
    }
}
function Render-Profile($Profile, $Projects, $Icons, [string]$Platform, [string]$AsciiHeader = $null, $Banners = @(), $Groups = @(), [string]$HeaderImageUrl = $null) {
    $lines = [collections.generic.list[string]]::new()
    $name = [string](Get-Property $Profile 'name' 'Projects')
    if ($HeaderImageUrl) {
        $lines.Add('![' + (Escape-MarkdownText $name -LinkText) + '](' + $HeaderImageUrl + ')')
        $lines.Add('')
    }
    Add-BannerSlot $lines $Banners $Platform 'before:header'
    # A hosted <img> banner (generated at build time by ConvertTo-AsciiBannerSvg) positions each
    # line with explicit SVG coordinates instead of relying on the host's `<pre>` line-height,
    # which GitHub sets to 1.45 and breaks the tight vertical adjacency this art depends on
    # (see RENDER-E004). Falls back to <pre>/<h1> when no base URL is configured to host it.
    $bannerUrl = $null
    if (-not [string]::IsNullOrWhiteSpace($AsciiHeader) -and [string](Get-Property $Icons 'baseUrl' '') -match '^https://') {
        $bannerUrl = ([string]$Icons.baseUrl).TrimEnd('/') + '/banner.svg'
    }
    if ($bannerUrl) {
        $lines.Add('![' + (Escape-MarkdownText $name -LinkText) + '](' + $bannerUrl + ')')
    } elseif (-not [string]::IsNullOrWhiteSpace($AsciiHeader)) {
        $ascii = $AsciiHeader.Trim("`r`n")
        $fence = if ($ascii -match '```') { '````' } else { '```' }
        $lines.Add("$fence`n$ascii`n$fence")
    } elseif ($name -match '[\r\n]') {
        $ascii = $name.Trim("`r`n").TrimEnd()
        $fence = if ($ascii -match '```') { '````' } else { '```' }
        $lines.Add("$fence`n$ascii`n$fence")
    } else {
        $lines.Add('# ' + (Escape-MarkdownText $name))
    }
    $lines.Add('')
    $tagline = Get-Property $Profile 'tagline'
    if ($tagline) {
        $lines.Add((Escape-MarkdownText $tagline))
        $lines.Add('')
    }
    Add-BannerSlot $lines $Banners $Platform 'after:header'
    Add-BannerSlot $lines $Banners $Platform 'before:profile'
    $featuredTitle = [string](Get-Property $Profile 'featuredTitle' (Get-Property $Profile 'featuresTitle' (Get-Property (Get-Property $Profile 'titles') 'featured' (Get-Property (Get-Property $Profile 'titles') 'features' 'Featured'))))
    if (-not $featuredTitle) { $featuredTitle = 'Featured' }
    $projectsTitle = [string](Get-Property $Profile 'projectsTitle' (Get-Property $Profile 'projectTitle' (Get-Property (Get-Property $Profile 'titles') 'projects' (Get-Property (Get-Property $Profile 'titles') 'project' 'Projects'))))
    if (-not $projectsTitle) { $projectsTitle = 'Projects' }
    $featured = @($Projects | Where-Object Featured | Sort-Object -Property @{ Expression={ Get-CommitTimestamp $_ }; Descending=$true }, Name)
    Add-BannerSlot $lines $Banners $Platform 'before:featured'
    if ($featured.Count) {
        $lines.Add('## ' + (Escape-MarkdownText $featuredTitle))
        $lines.Add('')
        foreach ($project in $featured) {
            $lines.Add((Render-Project $project $Platform))
        }
        $lines.Add('')
    }
    Add-BannerSlot $lines $Banners $Platform 'after:featured'
    Add-BannerSlot $lines $Banners $Platform 'before:projects'
    $lines.Add('## ' + (Escape-MarkdownText $projectsTitle))
    $lines.Add('')
    foreach ($group in $Groups) {
        $groupSlot = 'group:' + $group.Key
        Add-BannerSlot $lines $Banners $Platform "before:$groupSlot"
        $lines.Add('### ' + (Escape-MarkdownText $group.Title))
        $lines.Add('')
        foreach ($project in @($group.Projects | Sort-Object -Property @{ Expression={ Get-CommitTimestamp $_ }; Descending=$true }, Name)) {
            $lines.Add((Render-Project $project $Platform))
        }
        $lines.Add('')
        Add-BannerSlot $lines $Banners $Platform "after:$groupSlot"
    }
    Add-BannerSlot $lines $Banners $Platform 'after:projects'
    $releasedTitle = [string](Get-Property $Profile 'releasedLogTitle' (Get-Property (Get-Property $Profile 'titles') 'releasedLog' 'Released Log'))
    if (-not $releasedTitle) { $releasedTitle = 'Released Log' }
    $released = @(
        $Projects |
            Where-Object { $_.LatestRelease } |
            Sort-Object -Property @{ Expression={
                $d = if ($_.LatestReleaseDate) { $_.LatestReleaseDate } else { $_.LastCommitDate }
                if ($d) { [datetimeoffset]$d } else { [datetimeoffset]::MinValue }
            }; Descending=$true }, Name |
            Select-Object -First 10
    )
    Add-BannerSlot $lines $Banners $Platform 'before:released'
    if ($released.Count) {
        $lines.Add('## ' + (Escape-MarkdownText $releasedTitle))
        $lines.Add('')
        foreach ($project in $released) {
            $title = if ($project.Title) { $project.Title } else { $project.Name }
            $titleMd = '**' + (Format-MarkdownLink $title $project.Primary.Url) + '**'
            $cleanRelease = [string]$project.LatestRelease -replace '(?i)^release[:\s]\s*', ''
            if (-not $cleanRelease) { $cleanRelease = [string]$project.LatestRelease }
            $releaseMd = if ($project.LatestReleaseUrl) {
                Format-MarkdownLink $cleanRelease $project.LatestReleaseUrl
            } else {
                Escape-MarkdownText $cleanRelease
            }
            $releaseDate = Format-Date $(if ($project.LatestReleaseDate) { $project.LatestReleaseDate } else { $project.LastCommitDate })
            $dateSuffix = if ($releaseDate) { " · $releaseDate" } else { '' }
            $lines.Add("- $titleMd - ✅ $releaseMd$dateSuffix")
        }
        $lines.Add('')
    }
    Add-BannerSlot $lines $Banners $Platform 'after:released'
    Add-BannerSlot $lines $Banners $Platform 'before:activity'
    $heatmap = Get-Property $Profile 'heatmap'
    if ((Get-Property $heatmap 'enabled' $false) -and (Get-Property $heatmap 'url') -match '^https://') {
        $lines.Add('## Activity')
        $lines.Add('')
        $lines.Add('![Activity heatmap](' + (([string]$heatmap.url).Trim()) + ')')
        $lines.Add('')
    }
    Add-BannerSlot $lines $Banners $Platform 'after:activity'
    Add-BannerSlot $lines $Banners $Platform 'after:profile'
    Add-BannerSlot $lines $Banners $Platform 'before:footer'
    $footerConfig = Get-Property $Profile 'footer'
    $showFooter = [bool](Get-Property $footerConfig 'enabled' (Get-Property $Profile 'showFooter' $true))
    if ($showFooter) {
        $lines.Add('*Generated by [profile-compiler](https://github.com/sgkens/profile-compiler) · ' + (Escape-MarkdownText $Platform -Italic) + '*')
    } elseif ($lines.Count -and $lines[-1] -eq '') {
        $lines.RemoveAt($lines.Count - 1)
    }
    $footerBanners = [collections.generic.list[string]]::new()
    Add-BannerSlot $footerBanners $Banners $Platform 'after:footer'
    if ($footerBanners.Count) {
        $lines.Add('')
        $footerBanners.RemoveAt($footerBanners.Count - 1)
        $lines.AddRange($footerBanners)
    }
    return ($lines -join "`n") + "`n"
}

function Invoke-ProfileCompiler {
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

    $script:Strict = [bool]$Strict
    $script:Target = $Target
    $script:Token = $Token
    $script:ExportMetadata = [bool]$ExportMetadata
    $script:RestMethodInvoker = $PSCmdlet.SessionState.InvokeCommand.GetCommand('Invoke-RestMethod', [System.Management.Automation.CommandTypes]::Function)

    $progress = @{ Completed = 0; Total = 1 }
    $script:progress = $progress
Write-BuildProgress 'Loading configuration'
if (-not $Configuration) {
    $Configuration = Resolve-ConfigFile (Join-Path $PSScriptRoot '.config') $null 'profile'
    if (-not [System.IO.File]::Exists($Configuration)) {
        throw "Missing configuration: $Configuration. Copy config.example to .config or pass -Configuration."
    }
}
$Configuration = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Configuration)
$OutputDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
$configDir = [System.IO.Path]::GetDirectoryName($Configuration)
$profile = Read-ConfigFile $Configuration
    $script:classificationOptions = @{}
    if (-not $ClassificationCatalog) {
        $catalogSetting = Get-Property $profile 'classificationCatalogFile'
        if ($catalogSetting) { $ClassificationCatalog = [IO.Path]::Combine($configDir, [string]$catalogSetting) }
    }
    if ($ClassificationCatalog) {
        $script:classificationOptions['Catalog'] = Import-RepositoryClassificationCatalog -Path $ClassificationCatalog
    }
$repositoryPath = Resolve-ConfigFile $configDir (Get-Property $profile 'repositoriesFile') 'repositories'
$repoConfig = Read-ConfigFile $repositoryPath
$asciiHeaderSetting = Get-Property $profile 'asciiHeaderFile' $null
$asciiHeader = $null
$bannerConfig = $null
$bannersFile = Get-Property $profile 'bannersFile'
$bannerConfigPath = Resolve-ConfigFile $configDir $bannersFile 'banners'
if ($bannersFile -or [System.IO.File]::Exists($bannerConfigPath)) {
    $bannerConfig = Read-ConfigFile $bannerConfigPath
} else {
    $iconsFile = Get-Property $profile 'iconsFile'
    $iconPath = Resolve-ConfigFile $configDir $iconsFile 'icons'
    if ($iconsFile -or [System.IO.File]::Exists($iconPath)) { $bannerConfig = Read-ConfigFile $iconPath }
}
$headerImageUrl = $null
foreach ($ext in @('svg', 'png', 'webp')) {
    $headerImgPath = Join-Path $configDir "header.$ext"
    if (Test-Path -LiteralPath $headerImgPath -PathType Leaf) {
        $baseUrl = [string](Get-Property $bannerConfig 'baseUrl' '')
        $headerImageUrl = if ($baseUrl -match '^https://') { $baseUrl.TrimEnd('/') + "/header.$ext" } else { "header.$ext" }
        break
    }
}
if ($asciiHeaderSetting -ne '') {
    $asciiHeaderCandidate = if ($asciiHeaderSetting) { [string]$asciiHeaderSetting } else { 'ascii-header.txt' }
    $asciiHeaderPath = Join-Path $configDir $asciiHeaderCandidate
    if (Test-Path -LiteralPath $asciiHeaderPath -PathType Leaf) {
        $asciiHeader = [System.IO.File]::ReadAllText($asciiHeaderPath, [System.Text.Encoding]::UTF8)
    } elseif ($asciiHeaderSetting) {
        Write-Warning "ASCII header file not found: $asciiHeaderPath"
        if ($Strict) { throw "Missing header file: $asciiHeaderPath" }
    }
}
if (-not $asciiHeader) {
    $headerTxtPath = Join-Path $configDir 'header.txt'
    if (Test-Path -LiteralPath $headerTxtPath -PathType Leaf) {
        $asciiHeader = [System.IO.File]::ReadAllText($headerTxtPath, [System.Text.Encoding]::UTF8)
    }
}
$items = @((Get-Property $repoConfig 'projects') | Where-Object { $null -ne $_ -and (Get-Property $_ 'enabled' $true) -ne $false })
$targets = if ($Target -eq 'All') { @('GitLab','GitHub') } else { @($Target) }
$progress.Total = 1 + $items.Count + @($targets).Count + [int][bool]$asciiHeader + [int][bool]$ExportMetadata
$progress.Completed++
$projects = [collections.generic.list[object]]::new()
$seen = [collections.generic.hashset[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($item in $items) {
    $key = [string](Get-Property $item 'namespace' '') + '/' + [string](Get-Property $item 'name' '')
    if (-not $seen.Add($key)) { throw "Duplicate project: $key" }
    Write-BuildProgress "Resolving project $($projects.Count + 1)/$($items.Count) $key"
    $projects.Add((Get-Project $item))
    $progress.Completed++
}
$banners = Get-ProfileBanners $profile $bannerConfig
$groups = Get-ProjectGroups $projects $profile
$groupKeys = [collections.generic.hashset[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($group in $groups) { [void]$groupKeys.Add($group.Key) }
foreach ($banner in $banners) {
    if ($banner.Slot -match ':group:(.+)$' -and -not $groupKeys.Contains($Matches[1])) {
        Write-Warning "Banner placement '$($banner.Slot)' matches no project group; it will not render"
    }
}
$different = $false
if ($asciiHeader) {
    Write-BuildProgress 'Rendering ASCII banner'
    $bannerPath = Join-Path (Join-Path $PSScriptRoot 'resources') 'banner.svg'
    $bannerSvg = ConvertTo-AsciiBannerSvg $asciiHeader
    $oldBanner = if (Test-Path -LiteralPath $bannerPath) { Get-Content -LiteralPath $bannerPath -Raw -Encoding utf8 } else { $null }
    if ($oldBanner -cne $bannerSvg) {
        $different = $true
        if (-not $Check) {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($bannerPath))
            [IO.File]::WriteAllText($bannerPath, $bannerSvg, [Text.UTF8Encoding]::new($false))
            Write-BuildProgress "Wrote $bannerPath"
        } else { Write-BuildProgress "Changed $bannerPath" }
    } else { Write-BuildProgress "Unchanged $bannerPath" }
    $progress.Completed++
}
foreach ($platform in $targets) {
    Write-BuildProgress "Rendering $platform profile"
    $path = Join-Path (Join-Path $OutputDirectory $platform.ToLowerInvariant()) 'README.md'
    $content = Render-Profile $profile $projects $bannerConfig $platform $asciiHeader $banners $groups $headerImageUrl
    $old = if (Test-Path -LiteralPath $path) { Get-Content -LiteralPath $path -Raw -Encoding utf8 } else { $null }
    if ($old -cne $content) {
        $different = $true
        if (-not $Check) {
            New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
            [IO.File]::WriteAllText($path, $content, [Text.UTF8Encoding]::new($false))
            Write-BuildProgress "Wrote $path"
        } else { Write-BuildProgress "Changed $path" }
    } else { Write-BuildProgress "Unchanged $path" }
    $progress.Completed++
}
if ($ExportMetadata) {
    Write-BuildProgress 'Rendering project metadata JSON'
    $metadataPath = Join-Path $OutputDirectory 'projects.json'
    $metadata = [ordered]@{ schemaVersion=1; projects=@(foreach ($project in $projects) {
        [ordered]@{
            name=$project.Name; namespace=$project.Namespace; title=$project.Title; summary=$project.Summary
            source=[ordered]@{ provider=$project.EvidenceSource.Provider; repository=$project.EvidenceSource.Repository; branch=$project.EvidenceSource.Branch }
            evidenceCoverage=$project.SummaryData.EvidenceCoverage
            stack=$project.SummaryData.Stack; stackBasis=$project.SummaryData.StackBasis; stackPrimarily=$project.SummaryData.StackPrimarily
            classification=$project.SummaryData.Classification
        }
    }) }
    $content = (ConvertTo-Json -InputObject $metadata -Depth 16) + "`n"
    $old = if (Test-Path -LiteralPath $metadataPath) { Get-Content -LiteralPath $metadataPath -Raw -Encoding utf8 } else { $null }
    if ($old -cne $content) {
        $different = $true
        if ($Check) { Write-BuildProgress "Changed $metadataPath" }
        else {
            [IO.File]::WriteAllText($metadataPath, $content, [Text.UTF8Encoding]::new($false))
            Write-BuildProgress "Wrote $metadataPath"
        }
    } else { Write-BuildProgress "Unchanged $metadataPath" }
    $progress.Completed++
}
    if ($Check -and $different) {
        Write-BuildProgress 'Check complete. Generated files differ.'
        throw 'Check complete. Generated files differ.'
    }
    Write-BuildProgress $(if ($Check) { 'Check complete. Generated files match.' } else { 'Build complete.' })
}

Export-ModuleMember -Function Invoke-ProfileCompiler
