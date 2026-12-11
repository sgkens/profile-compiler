function Import-RepositoryClassificationCatalog {
<#
.SYNOPSIS
Loads and validates a versioned repository classification catalog.
.DESCRIPTION
Compiles the catalog once for repeated classification calls in the same process.
.PARAMETER Path
Path to a version 1 JSON catalog.
.EXAMPLE
$catalog = Import-RepositoryClassificationCatalog -Path ./repository-types.json
Get-RepositoryClassification -Catalog $catalog -Evidence @{ paths = @('Cargo.toml') }
#>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $catalog = ConvertFrom-Json -AsHashtable -InputObject ([IO.File]::ReadAllText($resolved))
    if ($catalog['schemaVersion'] -ne 1 -or -not $catalog['catalogVersion'] -or -not $catalog['definitions']) {
        throw "Unsupported or incomplete repository catalog: $Path"
    }
    $byId = @{}
    $ruleIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($definition in $catalog['definitions']) {
        $id = $definition['id']
        if ($id -cnotmatch '^[a-z][a-z0-9.-]*$' -or -not $definition['label'] -or -not $definition['group'] -or $definition['kind'] -cnotin @('type','trait') -or -not $definition.Contains('rules')) {
            throw "Invalid repository definition '$id' in $Path"
        }
        foreach ($key in @($id) + @($definition['aliases'] | Where-Object { $_ })) {
            if ($key -cnotmatch '^[a-z][a-z0-9.-]*$' -or $byId.ContainsKey($key)) { throw "Invalid or duplicate definition key '$key' in $Path" }
            $byId[$key] = $definition
        }
        foreach ($rule in $definition['rules']) {
            $ruleId = $rule['id']
            if ($ruleId -cnotmatch '^[a-z][a-z0-9-]*$' -or -not $ruleIds.Add($ruleId) -or $rule['confidence'] -cnotin @('high','medium','low') -or
                ($rule['priority'] -isnot [int] -and $rule['priority'] -isnot [long]) -or
                $rule['priority'] -lt 0 -or $rule['priority'] -gt 100 -or -not $rule['all']) {
                throw "Invalid or duplicate repository rule '$ruleId' in $Path"
            }
            foreach ($condition in $rule['all']) {
                $keys = @($condition.Keys)
                if ($keys.Count -ne 1 -or $keys[0] -cnotin @('paths','signals','language') -or -not $condition[$keys[0]]) {
                    throw "Invalid condition in repository rule '$ruleId' in $Path"
                }
                if ($keys[0] -eq 'language') {
                    $language = $condition['language']
                    if (-not $language['names'] -or $language['min'] -isnot [ValueType] -or $language['min'] -le 0 -or $language['min'] -gt 100) {
                        throw "Invalid language threshold in repository rule '$ruleId' in $Path"
                    }
                } elseif ($keys[0] -eq 'paths') {
                    $condition['patterns'] = @(
                        foreach ($pattern in $condition['paths']) {
                            if ($pattern -isnot [string] -or -not $pattern -or $pattern -match '(?:^/|/$|\\|//|(?:^|/)\.\.?(?:/|$)|\*\*|[\x00-\x1F])') {
                                throw "Invalid repository path pattern '$pattern' in rule '$ruleId' in $Path"
                            }
                            if ($pattern.Contains('*')) {
                                [pscustomobject]@{
                                    depth=($pattern -split '/').Count
                                    regex=[regex]::new('\A' + ([regex]::Escape($pattern) -replace '\\\*', '[^/]*') + '\z')
                                }
                            }
                        }
                    )
                }
            }
        }
    }
    $policy = @{ dominantMin=80; pairEachMin=25; pairTotalMin=75; primaryMin=50 }
    if ($catalog['stackPolicy']) {
        foreach ($key in $catalog['stackPolicy'].Keys) {
            $value = $catalog['stackPolicy'][$key]
            if (-not $policy.ContainsKey($key) -or ($value -isnot [int] -and $value -isnot [long]) -or $value -lt 1 -or $value -gt 100) {
                throw "Invalid repository stack policy field '$key' in $Path"
            }
            $policy[$key] = $value
        }
    }
    return [pscustomobject]@{ PSTypeName='ProfileCompiler.RepositoryCatalog'; Version=$catalog['catalogVersion']; Definitions=$catalog['definitions']; ById=$byId; Policy=$policy; Aliases=$catalog['languageAliases'] }
}
