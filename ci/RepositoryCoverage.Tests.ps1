# Run each standalone suite in the instrumented PowerShell session.
Describe 'Repository tests' {
    BeforeDiscovery {
        $suites = @(Get-ChildItem "$PSScriptRoot/../tests" -Filter '*.Tests.ps1' -File | ForEach-Object {
            @{ Name = $_.BaseName; ScriptPath = $_.FullName }
        })
        if ($suites.Count -eq 0) { throw 'No repository test scripts were found.' }
    }

    It '<Name>' -ForEach $suites {
        try {
            & $ScriptPath
        } finally {
            # Integration suites expose their HTTP stub to the imported compiler module.
            Remove-Item Function:/Invoke-RestMethod -ErrorAction SilentlyContinue
        }
    }
}
