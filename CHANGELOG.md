# Changelog

## Unreleased

### Added

- PowerShell compiler that generates separate GitLab and GitHub profile READMEs from a curated registry and live repository metadata.
- Support for primary repositories and mirrors, featured projects, technology and status icons, release and tag information, and an optional activity heatmap.
- ASCII banner rendering to SVG and GitLab CI builds that retain both generated READMEs as artifacts.
- MIT license and Shields.io badges for PowerShell, GitLab CI, and licensing.

### Changed

- Moved the compiler into a PowerShell module with the `Invoke-ProfileCompiler.ps1` entry point.
- Switched the bundled configuration to YAML and added repository classification, target-specific metadata fetching, and GitHub Actions CI.
- Moved local profile configuration to the ignored `.config/` directory and added reusable templates in `config.example/`.

### Documentation

- Clarified compiler setup, metadata precedence, banner fallbacks, output verification, and artifact publishing.
