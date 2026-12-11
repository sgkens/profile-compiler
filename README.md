# profile-compiler

Generate GitLab and GitHub profile Markdown from a curated project registry and live repository metadata.

[![PowerShell 7.3+](https://img.shields.io/badge/PowerShell-7.3%2B-5391FE)](#prerequisites)
[![GitLab CI](https://img.shields.io/badge/CI-GitLab-FC6D26?logo=gitlab)](https://gitlab.com/sgkens/profile-compiler/-/pipelines)
[![MIT License](https://img.shields.io/badge/License-MIT-green)](LICENSE)

---

## Foundations & Execution

The compiler uses built-in PowerShell commands and .NET libraries.

### Prerequisites

- PowerShell 7.3+ (`pwsh`)
- Network connectivity to `https://gitlab.com` and `https://api.github.com`
- Optional: Provider personal access tokens for private repositories and elevated API rate limits

### Authentication Environment Variables

The compiler reads `GITLAB_TOKEN` and `GITHUB_TOKEN` when set. Set them in your local environment or as CI secret variables. A source's `credential` field can select a different environment variable.

```bash
# >_ terminal
export GITLAB_TOKEN="glpat-xxxxxxxxxxxxxxxxxxxx"
export GITHUB_TOKEN="ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
```

### Execution Commands

```powershell
# >_ terminal

# Compile all targets (GitLab and GitHub) to ./dist
pwsh -NoProfile -File ./Build-Profile.ps1 -Target All

# Compile GitLab Markdown into a custom output directory
pwsh -NoProfile -File ./Build-Profile.ps1 -Target GitLab -OutputDirectory ./profile-output

# Compare generated files without writing them. Exit 1 if any file differs or is missing.
pwsh -NoProfile -File ./Build-Profile.ps1 -Check

# Fail on unexpected API errors or a missing explicitly configured banner file
pwsh -NoProfile -File ./Build-Profile.ps1 -Strict
```

---

## Architecture Topology

The compiler reads its configuration and banner, then fetches repository metadata sequentially. The primary source supplies the project link and CI status. If it yields no title, the first source with a title supplies metadata such as the description, last commit, and release. Each output lists links for its target provider first and groups projects by namespace.

```mermaid
flowchart TD
    subgraph Config ["Configuration Layer"]
        P["config/profile.json"]
        A["config/ascii-header.txt"]
        R["config/repositories.json"]
        I["config/icons.json"]
    end

    subgraph Compiler ["Build-Profile.ps1 Engine"]
        Load["Configuration & ASCII Loader"]
        Banner["ASCII Banner → SVG Renderer<br/>ConvertTo-AsciiBannerSvg"]
        Resolve["Provider API Orchestrator"]
        Merge["Primary Source & Metadata Reconciler"]
        Render["Markdown Generator"]
    end

    subgraph Upstream ["Remote Provider APIs"]
        GL["GitLab API v4<br/>/projects, /commits, /pipelines, /releases"]
        GH["GitHub REST API<br/>/repos, /commits, /actions/runs, /releases"]
    end

    subgraph Artifacts ["Generated Artifacts"]
        DistGL["dist/gitlab/README.md"]
        DistGH["dist/github/README.md"]
        BannerOut["resources/banner.svg<br/>(sync to R2/S3 alongside icons)"]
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

| Path                       | Type      | Description                                                                                                               |
| -------------------------- | --------- | ------------------------------------------------------------------------------------------------------------------------- |
| `Build-Profile.ps1`        | Script    | Core compiler script orchestrating parsing, API calls, and Markdown compilation.                                          |
| `config/profile.json`      | JSON      | Root compiler settings, author tagline, activity heatmap, and file pointers.                                              |
| `config/ascii-header.txt`  | Raw Text  | Source ASCII banner art, compiled at build time into `resources/banner.svg` (HTML-encoded, not injected raw).             |
| `config/repositories.json` | JSON      | Curated project registry defining repository sources, mirrors, statuses, and icons.                                       |
| `config/icons.json`        | JSON      | Remote icon storage URLs and asset mappings for statuses, languages, and providers.                                       |
| `resources/`               | Directory | Icon assets and the generated `banner.svg` for S3/R2 hosting. |
| `dist/gitlab/README.md`    | Markdown  | Compiled profile document tailored for GitLab profile repositories.                                                       |
| `dist/github/README.md`    | Markdown  | Compiled profile document tailored for GitHub special profile repositories.                                               |

---

## Hosted Icon Assets

The generated Markdown loads icons from the HTTPS base URL in `config/icons.json`. Publish the files referenced by the icon registry to that host. The SVG icons use fixed colors for light and dark backgrounds.

---

## Header Formatting & ASCII Banner Management

Store the banner in `config/ascii-header.txt` to edit its spacing directly.

The compiler reads the banner as UTF-8 and HTML-encodes each line before positioning it in the SVG. When banner text is available, it updates `resources/banner.svg` if the content differs. Generated Markdown references `{baseUrl}/banner.svg` when `baseUrl` starts with `https://`, so publish the SVG alongside the hosted icons. Without an HTTPS base URL, the banner text renders in an HTML `<pre>` block.

When no usable banner text is available, the compiler renders the profile's `name` as a heading or, for a multiline name, as an HTML `<pre>` block. A missing custom banner file produces a warning and fails the build in `-Strict` mode.

---

## Configuration Reference

### 1. `config/profile.json`

Root settings controlling profile metadata and secondary configuration file paths.

```json
{
    "name": "Garvey k. Snow",
    "asciiHeaderFile": "ascii-header.txt",
    "tagline": "PowerShell · .NET · JavaScript · automation",
    "featuredTitle": "Featured",
    "projectsTitle": "Projects",
    "repositoriesFile": "repositories.json",
    "iconsFile": "icons.json",
    "heatmap": {
        "enabled": false,
        "url": "https://staticcanvas.me/flamedx/terminal-bar-heatmap-animated.svg"
    }
}
```

| Field              | Type    | Required | Default             | Description                                                             |
| ------------------ | ------- | -------- | ------------------- | ----------------------------------------------------------------------- |
| `name`             | String  | No       | `Projects`          | Banner alt text and fallback heading. |
| `asciiHeaderFile`  | String  | No       | `ascii-header.txt`  | Path relative to config directory containing the raw ASCII banner text. |
| `tagline`          | String  | No       | `null`              | Subtitle description rendered beneath the banner.                       |
| `featuredTitle`    | String  | No       | `Featured`          | Heading for featured projects. |
| `projectsTitle`    | String  | No       | `Projects`          | Heading for the full project list. |
| `repositoriesFile` | String  | No       | `repositories.json` | Filename of the repository registry.                                    |
| `iconsFile`        | String  | No       | `icons.json`        | Filename of the icon definitions.                                       |
| `heatmap.enabled`  | Boolean | No       | `false`             | When true, renders an activity heatmap image section.                   |
| `heatmap.url`      | String  | No       | `null`              | HTTPS endpoint returning the SVG/PNG heatmap visual.                    |

---

### 2. `config/repositories.json`

Defines the explicit list of projects to include in the profile. Unconfigured repositories are never auto-discovered.

Enabled entries must have unique `namespace` and `name` combinations. For duplicate detection, the compiler treats omitted values as empty strings.

```json
{
    "projects": [
        {
            "name": "vulture",
            "namespace": "phellams",
            "status": "development",
            "category": "tooling",
            "icons": ["powershell"],
            "featured": true,
            "sources": [
                {
                    "provider": "gitlab",
                    "repository": "phellams/vulture",
                    "primary": true
                },
                {
                    "provider": "github",
                    "repository": "phellams/vulture"
                }
            ]
        }
    ]
}
```

#### Project Object Properties

| Property      | Type            | Required | Default              | Description                                                                                                                                                                                                        |
| ------------- | --------------- | -------- | -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `name`        | String          | No       | Primary repo slug    | Project identifier used to break sort ties and supply a fallback display title. |
| `namespace`   | String          | No       | First segment of primary source path | Namespace used to group projects. |
| `enabled`     | Boolean         | No       | `true`               | When `false`, the project is excluded from the compilation output.                                                                                                                                                 |
| `status`      | String          | No       | `development`        | Lifecycle state. Must match a `status-*` key in `icons.json` (currently `development`, `released`, `beta`, `backlog`) or it renders with no status icon.                                                           |
| `category`    | String          | No       | `other`              | Classification stored with the project. |
| `icons`       | Array\<String\> | No       | `[]`                 | One or more icon keys defined in `icons.json`, rendered in order (e.g. a project that's both SQL- and PowerShell-backed: `["sql", "powershell"]`). A legacy singular `icon` string is still accepted for one icon. |
| `featured`    | Boolean         | No       | `false`              | When `true`, also lists the project in the featured section. |
| `title`       | String          | No       | Upstream title       | Display title override; falls back to repository name if omitted.                                                                                                                                                  |
| `description` | String          | No       | Upstream description | Description override; falls back to upstream repository summary.                                                                                                                                                   |
| `sources`     | Array           | Yes      | -                    | Array of upstream source configurations.                                                                                                                                                                           |

#### Source Object Properties

| Property     | Type    | Required | Default          | Description                                                        |
| ------------ | ------- | -------- | ---------------- | ------------------------------------------------------------------ |
| `provider`   | String  | Yes      | -                | Git forge provider: `gitlab` or `github`.                          |
| `repository` | String  | Yes      | -                | Target repository path in `namespace/repo` format.                 |
| `primary`    | Boolean | No       | `false`          | The first source marked `true` is primary. If none is marked, the first source is primary. |
| `credential` | String  | No       | Provider default | Name of environment variable holding API access token.             |

---

### 3. `config/icons.json`

Maps symbolic icon keys to hosted image assets. The compiler skips unknown icon keys.

| Field     | Type   | Required | Default | Description                                                                         |
| --------- | ------ | -------- | ------- | ----------------------------------------------------------------------------------- |
| `baseUrl` | String | No       | None    | HTTPS base URL for hosted icons and the banner. |
| `icons`   | Object | No       | None    | Maps keys to entries with a relative `file` path and optional `title`, `width`, and `height` fields. |

---

## Command Line Interface (CLI) Reference

Parameters accepted by `Build-Profile.ps1`:

| Parameter          | Type   | Required | Default                 | Description                                                                             |
| ------------------ | ------ | -------- | ----------------------- | --------------------------------------------------------------------------------------- |
| `-Configuration`   | String | No       | `config/profile.json` beside the script | Path to the profile JSON configuration file. |
| `-Target`          | String | No       | `All`                   | Target platform output. Accepted values: `All`, `GitLab`, `GitHub`.                     |
| `-OutputDirectory` | String | No       | `dist` beside the script | Destination for the generated platform subdirectories. |
| `-Check`           | Switch | No       | `False`                 | Compares the requested Markdown files and any generated banner without writing. Exits with code `1` if a file is missing or differs. |
| `-Strict`          | Switch | No       | `False`                 | Fails on unexpected API errors and missing explicitly configured banner files. HTTP 404 and 409 are treated as missing metadata. |

---

## Continuous Integration Pipeline

The repository's actual `.gitlab-ci.yml`:

```yaml
# .gitlab-ci.yml
stages: [build]

generate-profile:
    stage: build
    image: mcr.microsoft.com/powershell:7.5-debian-12
    script:
        - pwsh -NoProfile -File ./Build-Profile.ps1 -Target All
    artifacts:
        paths: [dist/]
        expire_in: 7 days
```

Local builds and CI both generate the ignored `dist/` directory. GitLab retains it as a job artifact for seven days. Publish the generated Markdown to the destination profile repositories separately. When banner or icon assets change, sync them separately to the host configured in `config/icons.json`.

## Changelog and License

See [CHANGELOG.md](CHANGELOG.md) for project history and [LICENSE](LICENSE) for the MIT license.
