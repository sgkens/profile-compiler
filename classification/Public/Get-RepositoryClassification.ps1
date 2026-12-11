function Get-RepositoryValue($Object, [string]$Key) {
    if ($Object -is [System.Collections.IDictionary]) { return $Object[$Key] }
    if ($null -ne $Object -and $Object.PSObject.Properties[$Key]) { return $Object.$Key }
}

function Test-RepositoryManifestValue($Object, [string]$Key) {
    $value = Get-RepositoryValue $Object $Key
    if ($value -is [System.Collections.IDictionary] -or $value -is [System.Collections.IList]) { return $value.Count -gt 0 }
    if ($value -is [pscustomobject]) { return @($value.PSObject.Properties).Count -gt 0 }
    return ($value -is [string] -and -not [string]::IsNullOrWhiteSpace($value))
}

function Get-NpmManifestSignals($Package) {
    foreach ($section in @('dependencies','devDependencies','optionalDependencies')) {
        $dependencies = Get-RepositoryValue $package $section
        if ($null -eq $dependencies) { continue }
        $names = if ($dependencies -is [System.Collections.IDictionary]) { $dependencies.Keys } else { $dependencies.PSObject.Properties | ForEach-Object Name }
        foreach ($name in $names) {
            "npm:dependency:$name"
            if ($section -ne 'devDependencies') { "npm:runtime:$name" }
        }
    }
    if (Test-RepositoryManifestValue $package 'main') { 'npm:main' }
    if (Test-RepositoryManifestValue $package 'bin') { 'npm:bin' }
    if (Test-RepositoryManifestValue $package 'workspaces') { 'npm:workspaces' }
    if ((Test-RepositoryManifestValue $package 'exports') -and (Get-RepositoryValue $package 'private') -ne $true) { 'npm:public-exports' }
    if (Get-RepositoryValue (Get-RepositoryValue $package 'engines') 'vscode') {
        'npm:engine:vscode'
        if (Test-RepositoryManifestValue $package 'contributes') { 'vscode:contributes' }
        if (Test-RepositoryManifestValue $package 'activationEvents') { 'vscode:activation-events' }
        if (Test-RepositoryManifestValue $package 'main') { 'vscode:extension-entry' }
    }
}

function Get-DotNetProjectSignals($Content) {
    if ($Content -isnot [string] -or $Content.Length -gt 262144) { return }
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.MaxCharactersInDocument = 262144
    $settings.CloseInput = $true
    $reader = [Xml.XmlReader]::Create([IO.StringReader]::new($Content), $settings)
    try {
        $document = [Xml.XmlDocument]::new()
        $document.XmlResolver = $null
        $document.Load($reader)
    } catch [System.Xml.XmlException] {
        return
    } finally {
        $reader.Dispose()
    }
    $project = $document.DocumentElement
    if ($null -eq $project -or $project.LocalName -cne 'Project') { return }
    'dotnet:project-manifest'

    # Read literal project declarations. MSBuild imports, expressions and conditions require evaluation.
    $properties = @{}
    foreach ($element in $project.SelectNodes("*[local-name()='PropertyGroup' and not(@Condition)]/*[not(@Condition) and not(*)]")) {
        $properties[$element.LocalName] = $element.InnerText.Trim()
    }
    if ($properties['IsTestProject'] -eq 'true' -or $project.SelectSingleNode("*[local-name()='ItemGroup' and not(@Condition)]/*[local-name()='PackageReference' and not(@Condition) and @Include='Microsoft.NET.Test.Sdk']")) {
        'dotnet:test-project'
        return
    }
    $sdkDeclarations = @(
        $project.GetAttribute('Sdk') -split ';'
        foreach ($sdk in $project.SelectNodes("*[local-name()='Sdk' and not(@Condition)]")) { $sdk.GetAttribute('Name') }
    )
    $sdks = @($sdkDeclarations | ForEach-Object { (($_ -split '/', 2)[0]).Trim() })
    if ('Microsoft.NET.Sdk.Web' -in $sdks) { 'dotnet:web-sdk' }
    if ('Microsoft.NET.Sdk.Worker' -in $sdks) { 'dotnet:worker-sdk' }
    if ('Microsoft.NET.Sdk.BlazorWebAssembly' -in $sdks) { 'dotnet:blazor-wasm-sdk' }
    if ($properties['PackAsTool'] -eq 'true') { 'dotnet:global-tool' }
    if ($properties['OutputType'] -eq 'Library') {
        'dotnet:library'
    } elseif ($properties['OutputType'] -in @('Exe','WinExe')) {
        if ($properties['UseMaui'] -eq 'true') { 'dotnet:maui-app' }
        if ($properties['UseWPF'] -eq 'true') { 'dotnet:wpf-app' }
        if ($properties['UseWindowsForms'] -eq 'true') { 'dotnet:winforms-app' }
        if ($project.SelectSingleNode("*[local-name()='ItemGroup' and not(@Condition)]/*[local-name()='PackageReference' and not(@Condition) and @Include='Avalonia.Desktop']")) { 'dotnet:avalonia-app' }
    }
}

function Get-RepositoryManifestSignals($Manifests) {
    $paths = if ($Manifests -is [System.Collections.IDictionary]) { $Manifests.Keys } elseif ($null -ne $Manifests) { $Manifests.PSObject.Properties | ForEach-Object Name }
    foreach ($path in ($paths | Sort-Object -Culture en-US -CaseSensitive)) {
        $content = Get-RepositoryValue $Manifests $path
        $facts = @(switch -CaseSensitive -Regex ($path) {
            '^package\.json$' { Get-NpmManifestSignals $content }
            '^manifest\.json$' {
                if ((Get-RepositoryValue $content 'manifest_version') -in @(2,3) -and
                    (Get-RepositoryValue $content 'name') -and (Get-RepositoryValue $content 'version')) {
                    'webextension:manifest'
                }
            }
            '(?i)\.(csproj|fsproj|vbproj)$' { Get-DotNetProjectSignals $content }
        })
        foreach ($fact in $facts) { [pscustomobject]@{ value=$fact; path=$path } }
    }
}

function Get-RepositoryRuleEvidence($Rule, $Paths, $PathsByDepth, $Signals, $Languages) {
    $evidence = [Collections.Generic.List[object]]::new()
    foreach ($condition in $Rule['all']) {
        $matched = @(if ($condition.Contains('paths')) {
            $matchedPaths = [Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
            foreach ($path in $condition['paths']) {
                if ($Paths.Contains($path)) { [void]$matchedPaths.Add($path) }
            }
            foreach ($pattern in $condition['patterns']) {
                foreach ($path in $PathsByDepth[$pattern.depth]) {
                    if ($pattern.regex.IsMatch($path)) { [void]$matchedPaths.Add($path) }
                }
            }
            foreach ($path in $matchedPaths) { [pscustomobject]@{ kind='path'; value=$path } }
        } elseif ($condition.Contains('signals')) {
            foreach ($signal in $condition['signals']) {
                if ($Signals.ContainsKey($signal)) { [pscustomobject]@{ kind='signal'; value=$signal; paths=@($Signals[$signal]) } }
            }
        } else {
            $threshold = $condition['language']
            foreach ($name in $threshold['names']) {
                if ($Languages.ContainsKey($name) -and $Languages[$name] -ge $threshold['min']) {
                    [pscustomobject]@{ kind='language'; value=$name; share=$Languages[$name] }
                }
            }
        })
        if (-not $matched.Count) { return }
        $evidence.AddRange($matched)
    }
    return $evidence
}

function Get-RepositoryClassification {
<#
.SYNOPSIS
Classifies a repository from normalized evidence.
.DESCRIPTION
Evaluates a versioned catalog offline and returns a primary type, all matching types and traits, and the evidence for each match.
.PARAMETER Evidence
A map or object with paths, languageShares, signals, and supported manifests. Every field is optional.
.PARAMETER EvidencePath
Path to a JSON file containing an evidence object.
.PARAMETER Category
A configured type ID, alias, or custom label. Empty and other select the highest-ranked inferred type.
.PARAMETER Catalog
A validated catalog returned by Import-RepositoryClassificationCatalog. Reuse it for batches.
.PARAMETER CatalogPath
Path to a version 1 JSON catalog. Omit to use the bundled catalog.
.EXAMPLE
Get-RepositoryClassification -Evidence @{ paths = @('src-tauri/tauri.conf.json', 'Dockerfile') }
.EXAMPLE
Get-RepositoryClassification -EvidencePath ./evidence.json | ConvertTo-Json -Depth 12
#>
    [CmdletBinding(DefaultParameterSetName='Object')]
    param(
        [Parameter(Mandatory, ParameterSetName='Object')][object]$Evidence,
        [Parameter(Mandatory, ParameterSetName='File')][string]$EvidencePath,
        [string]$Category,
        [PSTypeName('ProfileCompiler.RepositoryCatalog')][psobject]$Catalog,
        [string]$CatalogPath
    )

    if ($PSCmdlet.ParameterSetName -eq 'File') {
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($EvidencePath)
        $Evidence = ConvertFrom-Json -AsHashtable -InputObject ([IO.File]::ReadAllText($resolved))
    }
    if ($Evidence -isnot [System.Collections.IDictionary] -and $Evidence -isnot [pscustomobject]) { throw 'Repository evidence must be an object.' }
    if ($CatalogPath -and $Catalog) { throw 'Specify either CatalogPath or Catalog.' }
    if ($CatalogPath) { $Catalog = Import-RepositoryClassificationCatalog -Path $CatalogPath }
    if (-not $Catalog) { $Catalog = $defaultCatalog }
    $paths = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pathsByDepth = @{}
    foreach ($path in (Get-RepositoryValue $Evidence 'paths')) {
        if ($path -isnot [string] -or -not $path) { continue }
        $normalized = ($path -replace '^\./', '').TrimEnd('/')
        if (-not $normalized -or -not $paths.Add($normalized)) { continue }
        $depth = ($normalized -split '/').Count
        if (-not $pathsByDepth.ContainsKey($depth)) { $pathsByDepth[$depth] = [Collections.Generic.List[string]]::new() }
        $pathsByDepth[$depth].Add($normalized)
    }
    $languages = @{}
    $shares = Get-RepositoryValue $Evidence 'languageShares'
    $names = if ($shares -is [System.Collections.IDictionary]) { $shares.Keys } elseif ($null -ne $shares) { $shares.PSObject.Properties | ForEach-Object Name }
    foreach ($name in $names) {
        $share = Get-RepositoryValue $shares $name
        if ($share -is [ValueType] -and $share -isnot [bool] -and $share -gt 0 -and $share -le 100) {
            $alias = Get-RepositoryValue $catalog.Aliases $name
            $canonical = if ($alias) { [string]$alias } else { $name }
            $languages[$canonical] += $share
        }
    }
    $signals = [Collections.Generic.Dictionary[string,Collections.Generic.SortedSet[string]]]::new([StringComparer]::Ordinal)
    foreach ($signal in (Get-RepositoryValue $Evidence 'signals')) {
        if ($signal -is [string] -and $signal.Length -and -not $signals.ContainsKey($signal)) {
            $signals[$signal] = [Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        }
    }
    foreach ($fact in @(Get-RepositoryManifestSignals (Get-RepositoryValue $Evidence 'manifests'))) {
        if (-not $signals.ContainsKey($fact.value)) {
            $signals[$fact.value] = [Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        }
        [void]$signals[$fact.value].Add($fact.path)
    }

    $confidenceOrder = @{ high=3; medium=2; low=1 }
    $matches = @(foreach ($definition in $catalog.Definitions) {
        $matchedRules = @(foreach ($rule in $definition['rules']) {
            $proof = @(Get-RepositoryRuleEvidence $rule $paths $pathsByDepth $signals $languages)
            if ($proof.Count) {
                [pscustomobject]@{ id=$rule['id']; confidence=$rule['confidence']; priority=$rule['priority']; evidence=$proof }
            }
        })
        if ($matchedRules.Count) {
            $ranked = @($matchedRules | Sort-Object -Culture en-US -CaseSensitive -Property @{ Expression='priority'; Descending=$true },
                @{ Expression={ $confidenceOrder[$_.confidence] }; Descending=$true }, id)
            [pscustomobject]@{
                id=$definition['id']; label=$definition['label']; group=$definition['group']; kind=$definition['kind']
                origin='inferred'; confidence=$ranked[0].confidence; priority=$ranked[0].priority; rules=$ranked
            }
        }
    })
    $ordered = @($matches | Sort-Object -Culture en-US -CaseSensitive -Property @{ Expression='priority'; Descending=$true },
        @{ Expression={ $confidenceOrder[$_.confidence] }; Descending=$true }, id)
    $types = @($ordered | Where-Object kind -eq 'type')
    $traits = @($ordered | Where-Object kind -eq 'trait')
    $primary = if ($types.Count) { $types[0] }
    $Category = $Category.Trim()
    if ($Category -and $Category -ne 'other') {
        $selected = $catalog.ById[$Category]
        if ($selected -and $selected['kind'] -eq 'type') {
            $primary = [pscustomobject]@{ id=$selected['id']; label=$selected['label']; group=$selected['group']; kind='type'; origin='configured'; confidence=$null; priority=$null; rules=@() }
        } else {
            $label = $Category -replace '[-_]+', ' '
            $primary = [pscustomobject]@{ id=$null; label=($label.Substring(0,1).ToUpperInvariant() + $label.Substring(1)); group=$null; kind='type'; origin='configured'; confidence=$null; priority=$null; rules=@() }
        }
    }
    $rankedLanguages = @($languages.GetEnumerator() | Sort-Object -Culture en-US -CaseSensitive -Property @{ Expression='Value'; Descending=$true }, Key)
    $orderedShares = [ordered]@{}
    foreach ($entry in $rankedLanguages) { $orderedShares[$entry.Key] = $entry.Value }
    $stack = [pscustomobject]@{ names=@(); primarily=$false }
    $policy = $catalog.Policy
    if ($rankedLanguages.Count -and $rankedLanguages[0].Value -ge $policy.dominantMin) {
        $stack.names = @($rankedLanguages[0].Key)
    } elseif ($rankedLanguages.Count -ge 2 -and $rankedLanguages[1].Value -ge $policy.pairEachMin -and
        ($rankedLanguages[0].Value + $rankedLanguages[1].Value) -ge $policy.pairTotalMin) {
        $stack.names = @($rankedLanguages[0].Key, $rankedLanguages[1].Key)
    } elseif ($rankedLanguages.Count -and $rankedLanguages[0].Value -ge $policy.primaryMin) {
        $stack.names = @($rankedLanguages[0].Key)
        $stack.primarily = $true
    }
    return [pscustomobject]@{
        schemaVersion=1; catalogVersion=$catalog.Version; primary=$primary; types=$types; traits=$traits
        languageShares=$orderedShares; stack=$stack
    }
}
