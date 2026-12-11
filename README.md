# profile-compiler

[![PowerShell CI](https://img.shields.io/github/actions/workflow/status/sgkens/profile-compiler/powershell-ci.yml?branch=main&style=for-the-badge&logo=githubactions&label=CI)](https://github.com/sgkens/profile-compiler/actions/workflows/powershell-ci.yml)
[![Codecov](https://img.shields.io/codecov/c/github/sgkens/profile-compiler?style=for-the-badge&logo=codecov&label=coverage)](https://codecov.io/gh/sgkens/profile-compiler)
[![GitHub Release](https://img.shields.io/github/v/release/sgkens/profile-compiler?style=for-the-badge&logo=github&label=release)](https://github.com/sgkens/profile-compiler/releases)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/profile-compiler?style=for-the-badge&logo=powershell&label=powershell%20gallery&logoColor=rgba(75%2C0%2C130%2C1)&labelColor=rgba(138%2C43%2C226%2C1)&color=rgba(106%2C90%2C205%2C1))](https://www.powershellgallery.com/packages/profile-compiler)
[![Chocolatey](https://img.shields.io/chocolatey/v/profile-compiler?style=for-the-badge&logo=chocolatey&label=chocolatey&logoColor=rgba(75%2C0%2C130%2C1)&labelColor=rgba(138%2C43%2C226%2C1)&color=rgba(106%2C90%2C205%2C1))](https://community.chocolatey.org/packages/profile-compiler)
[![PowerShell 7.3+](https://img.shields.io/badge/PowerShell-7.3%2B-5391FE?style=for-the-badge)](#prerequisites)
[![GitLab CI](https://img.shields.io/badge/CI-GitLab-FC6D26?style=for-the-badge&logo=gitlab)](https://gitlab.com/sgkens/profile-compiler/-/pipelines)
[![MIT License](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)](LICENSE)

Deterministic profile compiler generating unified GitLab and GitHub profile Markdown from curated repository registries and live provider APIs.

---

## Foundations & Execution

The compiler requires PowerShell 7.3 or higher on Linux, macOS, or Windows. Configuration is read from YAML (`.yml`/`.yaml`) or JSON (`.json`) files. YAML requires the `powershell-yaml` module; JSON-only configurations have no external module dependencies. Network operations execute via built-in PowerShell and underlying .NET standard libraries.

### Prerequisites

* PowerShell 7.3+ (`pwsh`)
* `powershell-yaml` 0.4.12+ when any configuration file is YAML:

```powershell
# >_ terminal
Install-Module powershell-yaml -RequiredVersion 0.4.12 -Scope CurrentUser
```

* Network connectivity to `https://gitlab.com` and `https://api.github.com`
* Optional: Provider personal access tokens for private repositories and elevated API rate limits

### Local Configuration

From the compiler repository root, copy the templates and edit the files in `.config/`. Git ignores this directory in the compiler repository. The example project is disabled so the templates build without contacting provider APIs.

```powershell
Copy-Item -LiteralPath ./config.example -Destination ./.config -Recurse
```

If you still have a local `config/` from an earlier checkout, move it to `.config/` to keep your settings. You can also pass `-Configuration` to use a profile file from any directory.

### Authentication Environment Variables

Set provider credentials in the local environment or CI secret variables:

```bash
# >_ terminal
export GITLAB_TOKEN="glpat-xxxxxxxxxxxxxxxxxxxx"
export GITHUB_TOKEN="ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
```

### Execution Commands

```powershell
# >_ terminal

# Compile all targets (GitLab and GitHub) to ./dist
pwsh -NoProfile -File ./Invoke-ProfileCompiler.ps1 -Target All

# Compile specifically for GitHub using a CLI token (only calls GitHub APIs)
pwsh -NoProfile -File ./Invoke-ProfileCompiler.ps1 -Target GitHub -Token "ghp_..."

# Or import as a PowerShell module and invoke the cmdlet directly
pwsh -NoProfile -Command "Import-Module ./profile-compiler.psd1; Invoke-ProfileCompiler -Target GitLab -OutputDirectory ./dist"

# Verification mode for CI pipelines (exits with code 1 if outputs differ from on-disk artifacts)
pwsh -NoProfile -File ./Invoke-ProfileCompiler.ps1 -Check

# Strict mode: fail execution immediately on unexpected API errors (HTTP non-404/409)
pwsh -NoProfile -File ./Invoke-ProfileCompiler.ps1 -Strict
```

---

## Architecture Topology

The build reads configuration, resolves upstream metadata and CI status, classifies repositories using available evidence, and emits Markdown for each selected target.

```mermaid
flowchart TD
    subgraph Config ["Configuration Layer"]
        P[".config/profile.yml"]
        A[".config/ascii-header.txt"]
        R[".config/repositories.yml"]
        I[".config/banners.yml"]
    end

    subgraph Compiler ["profile-compiler.psm1 / Invoke-ProfileCompiler.ps1"]
        Load["Configuration & ASCII Loader"]
        Banner["ASCII Banner → SVG Renderer<br/>ConvertTo-AsciiBannerSvg"]
        Resolve["Provider API Orchestrator"]
        Merge["Primary Source & Metadata Reconciler"]
        Render["Markdown Generator"]
    end

    subgraph Upstream ["Remote Provider APIs"]
        GL["GitLab API v4<br/>project, activity, languages, repository files"]
        GH["GitHub REST API<br/>repository, activity, languages, contents"]
    end

    subgraph Artifacts ["Generated Artifacts"]
        DistGL["dist/gitlab/README.md"]
        DistGH["dist/github/README.md"]
        BannerOut["resources/banner.svg<br/>(sync to R2/S3)"]
    end

    P --> Load
    A --> Load
    R --> Load
    I --> Load
    Load --> Banner
    Banner --> BannerOut
    Load --> Resolve
    Resolve <-->|REST / TLS| GL
    Resolve <-->|REST / TLS| GH
    Resolve --> Merge
    Merge --> Render
    Render --> DistGL
    Render --> DistGH
```

---

## Directory & File Structure

| Path | Type | Description |
| --- | --- | --- |
| `profile-compiler.psd1` / `.psm1` | Module | PowerShell module exporting `Invoke-ProfileCompiler`. |
| `Invoke-ProfileCompiler.ps1` | Script | CLI wrapper importing the module and forwarding parameters to `Invoke-ProfileCompiler`. |
| `classification/repository-types.json` | JSON | Versioned, provider-independent repository definitions and language stack policy. |
| `classification/RepositoryClassifier.psm1` | PowerShell | Offline classifier for the profile compiler and other tools. |
| `config.example/` | Directory | Generic templates and ASCII banner for initial setup. |
| `.config/profile.yml` | YAML | Root compiler settings, author tagline, activity heatmap, footer toggle, and optional file pointers. |
| `.config/ascii-header.txt` | Raw Text | Optional source ASCII banner art, compiled at build time into `resources/banner.svg`. |
| `.config/repositories.yml` | YAML | Curated project registry for repository sources, statuses, and optional type and stack overrides. |
| `.config/banners.yml` | YAML | Banner definitions (e.g. flamedx SVGs), placements, and optional `baseUrl` for hosted header assets. |
| `resources/` | Directory | Image assets and the optional generated `banner.svg`. |
| `devtracker.md` | Markdown | Local development tracker ignored by Git. |
| `dist/gitlab/README.md` | Markdown | Compiled profile document tailored for GitLab profile repositories. |
| `dist/github/README.md` | Markdown | Compiled profile document tailored for GitHub special profile repositories. |
| `dist/projects.json` | JSON | Optional classification and stack metadata produced by `-ExportMetadata`. |

---

## Profile Header

If `header.svg`, `header.png`, or `header.webp` exists in the configuration directory, it is prepended at the very start of the profile (hosted under `banners.yml`'s `baseUrl` when set to an `https://` URL, or referenced by filename otherwise). If `header.txt` exists (and no `asciiHeaderFile` overrides it), or if `asciiHeaderFile` is set, the ASCII art renders via `banner.svg` when `baseUrl` is configured or inside a fenced code block otherwise. When no ASCII header is present, `name` renders as a Markdown `#` heading.

---

## Configuration Reference

### Configuration Formats

Every configuration file may be YAML (`.yml`, `.yaml`) or JSON (`.json`); the format is chosen by file extension, and formats can be mixed. YAML is parsed by `ConvertFrom-Yaml` (powershell-yaml) and normalized to the same object shape as JSON, so every property below behaves identically in both.

The compiler probes `.config/profile.yml`, `.config/profile.yaml`, then `.config/profile.json` beside the compiler by default. It uses the same extension order for the registry and optional banner asset config alongside the profile file. Explicit file settings take precedence. Multiple candidates for a file produce a warning.

```mermaid
flowchart LR
    Path["config file path"] --> Ext{"extension"}
    Ext -- ".yml / .yaml" --> Yaml["ConvertFrom-Yaml -Ordered<br/>(powershell-yaml)"]
    Yaml --> Norm["JSON round trip<br/>hashtable → PSCustomObject"]
    Ext -- ".json" --> Json["ConvertFrom-Json"]
    Norm --> Obj["configuration object"]
    Json --> Obj
```

### 1. `.config/profile.yml`

Root settings controlling profile metadata and secondary configuration file paths.

```yaml
# .config/profile.yml
name: Your Name
asciiHeaderFile: ascii-header.txt
tagline: Add a short description of your work.
groups:
  personal: [example-owner]
  order: [personal, example-team]
heatmap:
  enabled: false
  url: https://example.com/profile/activity.svg
footer:
  enabled: true
```

Output is pure Markdown by default (falling back to HTML only for banners that use `align`, `width`, `height`, or `tiles`). Each project shows its bold title link and italicized description, followed by a compact metadata line with the type/stack, source links, status (`🚧 In development` or `✅` release), CI status, and update date. A `## Released Log` section lists the latest 10 repositories with releases.

```markdown
- **[example-project](https://github.com/example-owner/example-project)** - *Repository metadata and release automation.*\
  Automation tool, built with PowerShell · [GitHub](https://github.com/example-owner/example-project) · 🚧 In development · updated 13 Oct 2026
```

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `name` | String | Yes | `Projects` | Author or heading name used when no ASCII banner is present. |
| `asciiHeaderFile` | String | No | `ascii-header.txt` | Relative path to ASCII banner text. Use `""` for a text heading (unless `header.txt` is present). |
| `tagline` | String | No | `null` | Subtitle description rendered beneath the banner. |
| `featuredTitle` | String | No | `Featured` | Heading of the featured section. |
| `projectsTitle` | String | No | `Projects` | Heading of the projects section. |
| `releasedLogTitle` | String | No | `Released Log` | Heading of the released log section (latest 10 released repositories). |
| `repositoriesFile` | String | No | probed `repositories.yml`/`.yaml`/`.json` | Filename of the repository registry, relative to the profile file. |
| `bannersFile` | String | No | probed `banners.yml`/`.yaml`/`.json` | Optional banner and `baseUrl` config, relative to the profile file (falls back to `iconsFile` / `icons.*`). |
| `classificationCatalogFile` | String | No | bundled catalog | Path to a versioned JSON classification catalog, relative to the profile file. |
| `heatmap.enabled` | Boolean | No | `false` | When true, renders an activity heatmap image section. |
| `heatmap.url` | String | No | `null` | HTTPS endpoint returning the SVG/PNG heatmap visual. |
| `footer.enabled` | Boolean | No | `true` | Renders `*Generated by [profile-compiler](https://github.com/sgkens/profile-compiler) · <platform>*` at the bottom. |
| `groups.personal` | Array\<String\> | No | `[]` | Namespaces merged into one personal group, shown first unless `groups.order` places it. Group key: `personal`. |
| `groups.personalTitle` | String | No | `Personal` | Heading of the personal group. |
| `groups.order` | Array\<String\> | No | `[]` | Group keys (namespaces, or `personal`) in display order. Unlisted groups follow alphabetically; entries matching no group produce a warning. |
| `groups.titles` | Object | No | `{}` | Map of namespace to display heading, e.g. `{ example-team: Example Team }`. |
| `banners` | Array | No | `[]` | Optional inline banners (in addition to `.config/banners.yml`). See [Image Banners](#image-banners). |

#### Image Banners

Banners embed externally hosted images, such as SVG metrics generated by flamedx, at fixed points in the generated Markdown. Define them in `.config/banners.yml` (or inline under `banners` in `profile.yml`). Multiple banners can share a placement; they render in array order. Single-image banners without `align`, `width`, or `height` render as pure Markdown (`![alt](url)` or `[![alt](url)](link)`); aligned, sized, or `tiles` banners render as HTML.

Supported placements: `before:` or `after:` followed by `header`, `profile` (`before:profile` renders right after the header/tagline; `after:profile` renders before the footer), `featured`, `projects`, `released`, `activity`, `footer`, or `group:<key>`.

```yaml
# .config/profile.yml (excerpt)
banners:
  - url: https://example-bucket.s3.amazonaws.com/flamedx/language-breakdown.svg
    alt: Language breakdown
    placement: after:header
    align: center
    width: 800

  - url: https://example-bucket.s3.amazonaws.com/flamedx/example-team.svg
    alt: Example Team activity
    placement: after:group:example-team
    targets: [github]

  - placement: after:featured
    align: center
    tiles:
      - { url: https://example-bucket.s3.amazonaws.com/flamedx/gitlab.svg, alt: GitLab, link: https://gitlab.com/example-owner, width: 200, height: 40 }
      - { url: https://example-bucket.s3.amazonaws.com/flamedx/github.svg, alt: GitHub, link: https://github.com/example-owner, width: 200, height: 40 }
```

| Property | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `url` | String | Yes, unless `tiles` is set | - | HTTPS image URL. |
| `tiles` | Array | No | `null` | Row of images rendered side by side; each tile takes `url`, `alt`, `link`, `width` and `height`. Mutually exclusive with `url`. |
| `alt` | String | No | `banner` | Image alt text. |
| `placement` | String | No | `after:header` | `before:` or `after:` followed by a slot (see below). |
| `link` | String | No | `null` | HTTPS URL; wraps the image in a link. Single-image banners only; tiles set their own. |
| `align` | String | No | `null` | `left`, `center` or `right`, emitted as `<p align="...">`. |
| `width` / `height` | Integer | No | `null` | Rendered image dimensions in pixels. |
| `targets` | Array\<String\> | No | `["github", "gitlab"]` | Restricts the banner to specific build targets. |

Slots, in document order:

| Slot | Position |
| --- | --- |
| `header` | ASCII banner or name heading, plus tagline. `after:header` is the default placement. |
| `profile` | Body of the profile: `before:profile` renders right after the header/tagline; `after:profile` renders after `activity` and before the footer. |
| `featured` | `Featured` section. Slot is emitted even when no project is featured. |
| `projects` | `Projects` heading and every namespace group. |
| `group:<key>` | One group under `Projects`: a namespace (case-insensitive), or `personal` for the merged personal group. A key with no projects produces a build warning. |
| `released` | `Released Log` section (latest 10 repositories with releases). |
| `activity` | Heatmap section. Slot is emitted even when the heatmap is disabled. |
| `footer` | Optional `Generated by [profile-compiler](...)` line. |

Invalid entries (non-HTTPS URL or link, unknown slot, bad `align` or `targets`, `url` and `tiles` together, empty `tiles`, or any invalid tile) are skipped with a warning, or fail the build under `-Strict`.

##### SVG Constraints

Both forges only render external SVGs through `<img>`, where the browser treats the SVG as a static image. Inline `<svg>`, `<object>`, `<iframe>` and image maps (`<map>`/`<area>`) are stripped by both sanitizers. Design hosted SVGs for that mode:

- Use the banner's `link` for one click target, or `tiles` for several.
- Embed fonts as base64 `@font-face` or convert text to paths. Embed rasters as `data:` URIs.
- CSS and SMIL animation run in `<img>` mode.
- `prefers-color-scheme` inside the SVG follows the viewer's OS theme.
- Serve SVGs with `Content-Type: image/svg+xml` and keep files within the image proxy's size limit.

Tiles are joined with no whitespace so they sit flush, but each tile scales and wraps independently on narrow screens. A layout that must stay pixel-aligned at every width belongs in one SVG, at the cost of having a single click target.

> **Note!** GitHub serves external images through its camo proxy, which honours the origin's cache headers. Upload regenerated flamedx SVGs with `Cache-Control: no-cache` (for example `aws s3 cp ... --cache-control no-cache`) so profile pages show updates without changing the URL.

---

### 2. `.config/repositories.yml`

Defines the explicit list of projects to include in the profile. Unconfigured repositories are never auto-discovered.

```yaml
# .config/repositories.yml
projects:
- name: example-project
  namespace: example-owner
  status: development
  category: powershell-module
  featured: true
  sources:
  - provider: gitlab
    repository: example-owner/example-project
    primary: true
  - provider: github
    repository: example-owner/example-project
```

#### Project Object Properties

| Property | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `name` | String | Yes | Primary repo slug | Project identifier used for grouping and default display title. |
| `namespace` | String | No | Primary owner slug | Group or owner namespace for category grouping headers. |
| `enabled` | Boolean | No | `true` | When `false`, the project is excluded from the compilation output. |
| `status` | String | No | `development` | Lifecycle label displayed when there is no release or tag. |
| `category` | String | No | inferred | Project type override. Omit it or use `other` to infer from repository files. Existing category slugs render as readable labels. |
| `stack` | Array\<String\> | No | inferred | Explicit display names in order, such as `[TypeScript, Rust]`. |
| `icons` / `icon` | Array\<String\> / String | No | none | Legacy technology keys, such as `powershell` and `sql`, supply text labels when language statistics are unavailable. |
| `featured` | Boolean | No | `false` | When `true`, pins the project into the top `Featured` section. |
| `title` | String | No | Upstream title | Display title override; falls back to repository name if omitted. |
| `description` | String | No | Upstream description | Description override; falls back to upstream repository summary. |
| `sources` | Array | Yes | - | Array of upstream source configurations. |

#### Source Object Properties

| Property | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `provider` | String | Yes | - | Git forge provider: `gitlab` or `github`. |
| `repository` | String | Yes | - | Target repository path in `namespace/repo` format. |
| `primary` | Boolean | No | `false` | Designates the source for CI status and preferred metadata. The first source is used by default. |
| `credential` | String | No | Provider default | Name of environment variable holding API access token. |

#### Repository inference

The compiler reads language statistics and repository files from the primary source, or from the first source with repository metadata if the primary is unavailable. It uses GitLab's reported percentages and calculates GitHub percentages from reported bytes. It combines TSX with TypeScript and JSX with JavaScript before applying the thresholds. [GitLab language API](https://docs.gitlab.com/api/projects/#retrieve-programming-language-usage-information) · [GitHub language API](https://docs.github.com/en/rest/repos/repos#list-repository-languages)

| Language evidence | Example output |
| --- | --- |
| Top language at least 80% | Built with TypeScript |
| Top two each at least 25% and together at least 75% | Built with TypeScript and Rust |
| Top language at least 50% with no stronger match | Primarily TypeScript |

Without a language breakdown, the compiler can use recognized legacy technology keys or GitHub's reported primary language. It omits the stack when no rule applies.

The compiler inspects the root, selected conventional directories such as `src-tauri`, and the root `package.json` and `manifest.json` when present. A root `index.html` with at least 5% HTML and at least 15% JavaScript or TypeScript can indicate a web project. A root `index.html` with at least 50% HTML can indicate a static web project. Without enough evidence, the compiler omits the type.

For .NET repositories, the compiler reads up to three C#, F#, or Visual Basic project files. It checks the root and `src` and may inspect up to three additional directories for nested project files. Direct SDK declarations can identify ASP.NET Core, Blazor WebAssembly, and worker projects. Literal project settings can identify Windows desktop apps, Avalonia, .NET MAUI, global tools, libraries, and tests. The classifier reads unconditional declarations without running MSBuild or evaluating imports. [Microsoft .NET project SDK reference](https://learn.microsoft.com/en-us/dotnet/core/project-sdk/overview) · [Microsoft desktop project properties](https://learn.microsoft.com/en-us/dotnet/core/project-sdk/msbuild-props-desktop)

#### Reuse the classification data

The [versioned catalog](classification/repository-types.json) lists the definitions for desktop and mobile apps, extensions, web projects and services, documentation sites, CLIs, libraries, games, hardware, data, infrastructure, ecosystem projects, and supporting traits. Stable IDs such as `desktop.tauri` and `trait.containerized` are intended for joins, filters, and downstream analysis. Labels are display text.

From the compiler repository, export the classifications alongside either profile target.

```powershell
pwsh -NoProfile -File ./Invoke-ProfileCompiler.ps1 -Target GitHub -ExportMetadata
```

`dist/projects.json` includes the source, classification, and rendered stack for each enabled project. The export collects available inference evidence even when a configured category wins. Its `evidenceCoverage` field records whether repository metadata and language statistics were available, how many paths were observed, and which manifests were read. Use `-Check -ExportMetadata` to verify the JSON alongside the rendered profile. The file stores labels and matched evidence, with no credentials or raw manifest contents.

Import the classifier from another PowerShell tool, or call it from another language through `pwsh`. The classifier accepts evidence from a local checkout, a forge API, or another scanner. Evaluation runs offline and requires no third-party module.

```powershell
# Run from the profile-compiler repository.
Import-Module ./classification/RepositoryClassifier.psm1
$evidence = @{
    paths = @('src-tauri/tauri.conf.json', 'index.html', 'vite.config.ts', 'Dockerfile')
    languageShares = @{ TypeScript = 45; TSX = 5; Rust = 30; HTML = 20 }
}
Get-RepositoryClassification -Evidence $evidence | ConvertTo-Json -Depth 12
```

| Evidence field | Shape | Meaning |
| --- | --- | --- |
| `paths` | Array of strings | Case-sensitive repository-relative file and directory paths, using forward slashes. Supply nested paths or classify a component relative to its own root. |
| `languageShares` | Object of numbers | Percentages from 0 to 100 by language. The bundled catalog combines TSX with TypeScript and JSX with JavaScript. |
| `manifests` | Object keyed by repository-relative path | Provide parsed JSON objects for root `package.json` and `manifest.json`. Provide XML text for `*.csproj`, `*.fsproj`, and `*.vbproj`. Manifest-derived rule evidence includes the source paths. |
| `signals` | Array of strings | Verified facts supplied by an upstream parser. Case-sensitive IDs include `dotnet:web-sdk`, `python:console-scripts`, and `cargo:workspace`. |

All evidence fields are optional. The online compiler collects a bounded set of paths and manifests. A caller with a local checkout can supply a deeper tree and facts from additional parsers. The same classifier can evaluate each component of a workspace independently using component-relative paths.

| Result field | Meaning |
| --- | --- |
| `schemaVersion`, `catalogVersion` | Versions of the serialized contract and rule data. |
| `primary` | Configured type or the highest-ranked inferred type. Unknown types are represented by `null`. |
| `types`, `traits` | All matched definitions and their rules, with the paths, signals, or percentages involved. Traits describe properties that can coexist with a primary type. |
| `languageShares`, `stack` | Normalized language percentages and a suggested stack, including whether the leading language is described as primary. Profile-specific overrides appear in the export's separate stack fields. |

#### Extend the catalog

Each definition has a stable `id`, `label`, `group`, and `kind` of `type` or `trait`. Optional `aliases` support old configuration slugs. Definitions without rules can be selected with `-Category` or a registry category.

A definition matches if any of its rules match. Within a rule, all conditions must match. Use `paths` for alternative relative filenames or single-segment `*` globs, `signals` for alternative fact IDs, and `language` for an individual share threshold over alternative language names. Each rule declares a unique ID, an integer priority from 0 to 100, and a confidence of `high`, `medium`, or `low`. Higher priority wins, followed by confidence and then ID. Use higher priorities for specific application evidence so ecosystem-level fallbacks still appear in the result without taking precedence.

Copy and extend the bundled JSON to keep the existing definitions in your custom catalog. Set `classificationCatalogFile` in the profile configuration to use it for builds. For a one-off build, pass `-ClassificationCatalog ./my-catalog.json`. The CLI path takes precedence over the profile setting.

An offline caller can pass `-CatalogPath` or use `Import-RepositoryClassificationCatalog` once and pass the returned object with `-Catalog` for each repository in a batch. A custom catalog can also set `languageAliases` and override `stackPolicy` thresholds. Keep IDs stable when updating existing rules and bump the catalog version when changing classification behavior. [Tauri configuration reference](https://tauri.app/reference/config/) · [WebExtension manifest reference](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/manifest.json) · [dbt project configuration](https://docs.getdbt.com/reference/dbt_project.yml)

```powershell
# Run from the profile-compiler repository.
pwsh -NoProfile -File tests/RepositoryClassifier.Tests.ps1
pwsh -NoProfile -File tests/ProfileClassification.Tests.ps1
pwsh -NoProfile -File tests/ReleasedLog.Tests.ps1
pwsh -NoProfile -File tests/TargetSegmentation.Tests.ps1
pwsh -NoProfile -File tests/BannersAndFooter.Tests.ps1
```

---

### 3. `.config/banners.yml`

```yaml
# .config/banners.yml (excerpt)
baseUrl: https://example.com/profile/
banners:
  - url: https://example.com/flamedx-stats.svg
    alt: Repository stats
    placement: before:profile
```

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `baseUrl` | String | No | none | HTTPS base URL hosting `banner.svg` or `header.<ext>`. |
| `banners` | Array | No | `[]` | Banner entries (see [Image Banners](#image-banners)). |

---

## Command Line Interface (CLI) Reference

Parameters accepted by `Invoke-ProfileCompiler.ps1` and `Invoke-ProfileCompiler`:

| Parameter | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `-Configuration` | String | No | probed `./.config/profile.yml`/`.yaml`/`.json` | Path to the profile configuration file (YAML or JSON). |
| `-Target` | String | No | `All` | Target platform output (`All`, `GitLab`, `GitHub`). Single targets only call that provider's API. |
| `-OutputDirectory` | String | No | `./dist` | Destination root directory for generated platform subdirectories. |
| `-ClassificationCatalog` | String | No | profile setting or bundled catalog | Path to a JSON catalog. A relative path is resolved from the current directory. |
| `-Token` | String | No | env var (`GITHUB_TOKEN` / `GITLAB_TOKEN`) | Provider API token passed via CLI, overriding the environment variable. |
| `-ExportMetadata` | Switch | No | `False` | Generates `projects.json` in the output directory and includes it in `-Check`. |
| `-Check` | Switch | No | `False` | Performs dry-run comparison. Emits exit code `1` if generated output differs from disk. |
| `-Strict` | Switch | No | `False` | Halts execution on unexpected HTTP errors during provider API requests. |

---

## Continuous Integration Pipeline

The compiler prints plain-text progress lines such as `[ 35%] Fetching language breakdown from gitlab/example-owner/example-project`. The percentage is based on completed work units. Configuration, each enabled project, each target render, and optional banner generation count as one unit each. Requests for the current project share its progress percentage.

The root `.gitlab-ci.yml` includes `ci/.gitlab-ci.yml`, which defines the build job.

```yaml
# ci/.gitlab-ci.yml
stages: [build]

generate-profile:
  stage: build
  image: mcr.microsoft.com/powershell:7.5-debian-12
  variables:
    POWERSHELL_YAML_VERSION: "0.4.12"
  script:
    - pwsh -NoProfile -Command "Set-PSRepository PSGallery -InstallationPolicy Trusted; Install-Module powershell-yaml -RequiredVersion $POWERSHELL_YAML_VERSION -Scope CurrentUser"
    - pwsh -NoProfile -File ./Invoke-ProfileCompiler.ps1 -Configuration ./config.example/profile.yml -Target All
  artifacts:
    paths: [dist/]
    expire_in: 7 days
```

GitLab uses the checked-in example configuration and retains the generated Markdown in `dist/` for seven days. For a local profile, publish the generated `resources/banner.svg` to the host configured by `baseUrl` in `.config/banners.yml`. Git ignores both generated paths in the compiler repository.

### Profile Repository Pipeline

`templates/gitlab/profile-repo.gitlab-ci.yml` is a pipeline for the profile repository itself (the `<username>/<username>` project). It clones profile-compiler, compiles the README from the profile repository's own `.config/`, and commits the result back to the default branch.

```mermaid
flowchart LR
    Trigger["schedule / manual run /<br/>push touching .config/"] --> Clone["git clone profile-compiler<br/>@ PROFILE_COMPILER_REF"]
    Clone --> Build["Invoke-ProfileCompiler.ps1<br/>-Configuration .config/profile.yml"]
    Build --> Diff{"README.md<br/>changed?"}
    Diff -- no --> Done["exit 0"]
    Diff -- yes --> Push["commit + push -o ci.skip<br/>via PROFILE_PUSH_TOKEN"]
```

Setup:

1. Copy the template to the profile repository root as `.gitlab-ci.yml`.
2. Copy `config.example/` to `.config/` in the profile repository, customize it, and commit it there for CI.
3. Create a project access token with `write_repository` scope and a role allowed to push to the default branch, and store it as the masked CI/CD variable `PROFILE_PUSH_TOKEN`. Optionally add `GITLAB_TOKEN` / `GITHUB_TOKEN`.
4. Add a pipeline schedule (for example daily) so commit, release and CI status data stays current.

| Variable | Default | Description |
| --- | --- | --- |
| `PROFILE_COMPILER_REPO` | `https://gitlab.com/sgkens/profile-compiler.git` | Compiler clone URL. |
| `PROFILE_COMPILER_REF` | `main` | Branch or tag to clone. Pin a tag for reproducible output. |
| `PROFILE_CONFIG` | `.config/profile.yml` | Configuration path relative to the profile repository root (YAML or JSON). |
| `POWERSHELL_YAML_VERSION` | `0.4.12` | powershell-yaml version installed before the build. |
| `PROFILE_TARGET` | `GitLab` | `GitLab` or `GitHub` render target. |
| `PROFILE_README` | `README.md` | Output path in the profile repository. |
| `PROFILE_COMMIT_NAME` / `PROFILE_COMMIT_EMAIL` | `profile-compiler` / `profile-compiler@noreply.gitlab.com` | Commit identity for the regenerated README. |

The bot commit uses the message `docs(profile): regenerate README.md [skip ci]` and is pushed with `-o ci.skip`, so it does not trigger another pipeline. If the profile uses an ASCII header, the generated `banner.svg` lands in the cloned compiler's `resources/` and still needs syncing to the banner config's `baseUrl` host.

## Changelog and License

See [CHANGELOG.md](CHANGELOG.md) for project history and [LICENSE](LICENSE) for the MIT license.
