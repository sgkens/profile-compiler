@{
    RootModule         = 'profile-compiler.psm1'
    ModuleVersion      = '1.0.0'
    GUID               = '8f3c2b1a-7d4e-4c9b-9a1e-5f6d8c2b4a01'
    Author             = 'Garvey k. Snow'
    CompanyName        = 'Phellams'
    Copyright          = '(c) 2026 Garvey k. Snow. All rights reserved.'
    Description        = 'Deterministic profile compiler generating unified GitLab and GitHub profile Markdown from curated repository registries and live provider APIs.'
    PowerShellVersion  = '7.3'
    FunctionsToExport  = @('Invoke-ProfileCompiler')
    CmdletsToExport    = @()
    VariablesToExport  = @()
    AliasesToExport    = @()
    PrivateData        = @{
        PSData = @{
            Tags                     = @('Profile', 'Markdown', 'GitHub', 'GitLab', 'PowerShell', 'Automation')
            ReleaseNotes             = @{}
            RequireLicenseAcceptance = $false
            LicenseUri               = 'https://choosealicense.com/licenses/mit'
            ProjectUri               = 'https://github.com/sgkens/profile-compiler'
            IconUri                  = 'https://raw.githubusercontent.com/phellams/phellams-general-resources/main/logos/profile-compiler/dist/png/profile-compiler-logo-128x128.png'
            # CHOCOLATE ---------------------
            ChocoDescription         = 'Deterministic profile compiler generating unified GitLab and GitHub profile Markdown from curated repository registries and live provider APIs.'
            ChocoTitle               = 'profile-compiler - Deterministic GitHub and GitLab profile Markdown compiler.'
            LicenseUrl               = 'https://choosealicense.com/licenses/mit'
            ProjectUrl               = 'https://github.com/sgkens/profile-compiler'
            IconUrl                  = 'https://raw.githubusercontent.com/phellams/phellams-general-resources/main/logos/profile-compiler/dist/png/profile-compiler-logo-128x128.png'
            Docsurl                  = 'https://github.com/sgkens/profile-compiler#readme'
            MailingListUrl           = 'https://github.com/sgkens/profile-compiler/issues'
            projectSourceUrl         = 'https://github.com/sgkens/profile-compiler'
            bugTrackerUrl            = 'https://github.com/sgkens/profile-compiler/issues'
            Summary                  = 'Deterministic profile compiler generating unified GitLab and GitHub profile Markdown from curated repository registries and live provider APIs.'
            # CHOCOLATE ---------------------
            Prerelease               = ''
        }
    }
    RequiredModules    = @()
    RequiredAssemblies = @()
    FormatsToProcess   = @()
    TypesToProcess     = @()
    NestedModules      = @()
    ScriptsToProcess   = @()
}
