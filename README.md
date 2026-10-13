# profile-compiler

Deterministic profile compiler generating unified GitLab and GitHub profile Markdown from curated repository registries and live provider APIs.

```
  ▄──▄         ▄┐ ▄ ▄
  █──▀ ▄─▄ ▄─▄ █- ▄ █ ▄─▄
  ▀    ▀   ▀─▀ ▀  ▀ ▀ ▀──
  ───────────────────────/... .. . . .
  Garvey k. Snow        /... .. . . .
```

---

## Foundations & Execution

The compiler requires PowerShell 7.3 or higher on Linux, macOS, or Windows. External module dependencies are zero; all serialization and network operations execute via built-in PowerShell and underlying .NET standard libraries.

### Prerequisites

* PowerShell 7.3+ (`pwsh`)
* Network connectivity to `https://gitlab.com` and `https://api.github.com`
* Optional: Provider personal access tokens for private repositories and elevated API rate limits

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
pwsh -NoProfile -File ./Build-Profile.ps1 -Target All

# Compile specifically for GitLab into custom directory
pwsh -NoProfile -File ./Build-Profile.ps1 -Target GitLab -OutputDirectory ./dist

# Verification mode for CI pipelines (exits with code 1 if outputs differ from on-disk artifacts)
pwsh -NoProfile -File ./Build-Profile.ps1 -Check

# Strict mode: fail execution immediately on unexpected API errors (HTTP non-404/409)
pwsh -NoProfile -File ./Build-Profile.ps1 -Strict
```

---

## Architecture Topology

The build pipeline ingests configuration definitions and ASCII art assets, resolves upstream metadata and CI statuses asynchronously, reconciles primary source precedence, and emits static Markdown artifacts.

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

| Path | Type | Description |
| --- | --- | --- |
| `Build-Profile.ps1` | Script | Core compiler script orchestrating parsing, API calls, and Markdown compilation. |
| `config/profile.json` | JSON | Root compiler settings, author tagline, activity heatmap, and file pointers. |
| `config/ascii-header.txt` | Raw Text | Source ASCII banner art, compiled at build time into `resources/banner.svg` (HTML-encoded, not injected raw). |
| `config/repositories.json` | JSON | Curated project registry defining repository sources, mirrors, statuses, and icons. |
| `config/icons.json` | JSON | Remote icon storage URLs and asset mappings for statuses, languages, and providers. |
| `resources/` | Directory | Vector SVG icon assets with a single fixed accessible color per icon, plus the generated `banner.svg`, for S3/R2 hosting. |
| `dist/gitlab/README.md` | Markdown | Compiled profile document tailored for GitLab profile repositories. |
| `dist/github/README.md` | Markdown | Compiled profile document tailored for GitHub special profile repositories. |

---

## Icon Asset Engineering & Theme Compatibility

Vector SVG assets located in `resources/` are engineered for publication to remote object storage (such as Cloudflare R2 or Amazon S3):

■ **Single Fixed Color, Not `prefers-color-scheme`:** Each icon ships one chosen stroke/fill color rather than a light/dark pair swapped via an embedded `@media (prefers-color-scheme: dark)` block. GitHub/GitLab serve external SVGs through an `<img>` tag, which is commonly proxied/sanitized — embedded `<style>`/media-query behavior isn't reliable there, and even where it is, it follows the *viewer's OS* theme, not the forge's own theme toggle. Each color is instead chosen to clear roughly a 3:1 contrast ratio against both `#ffffff` and GitHub's dark-mode `#0d1117` simultaneously.  
■ **Block and Outline Harmonization:** Solid block glyphs (`github.svg`, `gitlab.svg`, `dotnet.svg`) have explicit fill properties to prevent browser rendering fallbacks to unstyled black squares. Outline glyphs feature uniform 2px strokes and rounded line caps.

---

## Header Formatting & ASCII Banner Management

The compiler preserves raw whitespace and character alignment by decoupling ASCII artwork from JSON configuration, then compiles it into a hosted SVG image rather than injecting it as inline Markdown:

■ **Alignment Preservation:** Storing multi-line ASCII art inside JSON strings causes unintended tab and space mangling when formatted by linters or parsers. Storing banners directly inside `config/ascii-header.txt` maintains 1:1 character fidelity.  
■ **SVG Compilation, Not `<pre>` Injection:** `ConvertTo-AsciiBannerSvg` loads `config/ascii-header.txt` as raw UTF-8, HTML-encodes each line, and lays every line out with an explicit `<tspan x="..." dy="...">` — positioned by coordinate, not by the host page's line-height. GitHub's `.markdown-body pre` sets `line-height: 1.45`, which breaks the tight vertical adjacency block-character art depends on; explicit SVG positioning sidesteps that entirely. The result is written to `resources/banner.svg` on every build (governed by the same `-Check`/`-Strict` flags as the README outputs) and must be synced to the same object storage as the other icons; the Markdown then references it with a plain `<img>` pointed at `{iconsBaseUrl}/banner.svg`.  
■ **Fallback Strategy:** If `icons.json`'s `baseUrl` isn't a valid `https://` URL, or no ASCII header file is configured/present, the compiler falls back to the `name` property in `config/profile.json`. If `name` contains newlines, it renders as `<pre>`; otherwise, it renders as a standard `<h1>` heading.

---

## Configuration Reference

### 1. `config/profile.json`

Root settings controlling profile metadata and secondary configuration file paths.

```json
// config/profile.json
{
  "name": "Garvey k. Snow",
  "asciiHeaderFile": "ascii-header.txt",
  "tagline": "PowerShell · .NET · JavaScript · automation",
  "repositoriesFile": "repositories.json",
  "iconsFile": "icons.json",
  "heatmap": {
    "enabled": false,
    "url": "https://staticcanvas.me/flamedx/terminal-bar-heatmap-animated.svg"
  }
}
```

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `name` | String | Yes | `Projects` | Author or heading name used when no ASCII banner is present. |
| `asciiHeaderFile` | String | No | `ascii-header.txt` | Path relative to config directory containing the raw ASCII banner text. |
| `tagline` | String | No | `null` | Subtitle description rendered beneath the banner. |
| `repositoriesFile` | String | No | `repositories.json` | Filename of the repository registry. |
| `iconsFile` | String | No | `icons.json` | Filename of the icon definitions. |
| `heatmap.enabled` | Boolean | No | `false` | When true, renders an activity heatmap image section. |
| `heatmap.url` | String | No | `null` | HTTPS endpoint returning the SVG/PNG heatmap visual. |

---

### 2. `config/repositories.json`

Defines the explicit list of projects to include in the profile. Unconfigured repositories are never auto-discovered.

```json
// config/repositories.json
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

| Property | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `name` | String | Yes | Primary repo slug | Project identifier used for grouping and default display title. |
| `namespace` | String | No | Primary owner slug | Group or owner namespace for category grouping headers. |
| `enabled` | Boolean | No | `true` | When `false`, the project is excluded from the compilation output. |
| `status` | String | No | `development` | Lifecycle state. Must match a `status-*` key in `icons.json` (currently `development`, `released`, `beta`, `backlog`) or it renders with no status icon. |
| `category` | String | No | `other` | Logical classification reserved for grouped layouts. |
| `icons` | Array\<String\> | No | `[]` | One or more icon keys defined in `icons.json`, rendered in order (e.g. a project that's both SQL- and PowerShell-backed: `["sql", "powershell"]`). A legacy singular `icon` string is still accepted for one icon. |
| `featured` | Boolean | No | `false` | When `true`, pins the project into the top `Featured` section. |
| `title` | String | No | Upstream title | Display title override; falls back to repository name if omitted. |
| `description` | String | No | Upstream description | Description override; falls back to upstream repository summary. |
| `sources` | Array | Yes | - | Array of upstream source configurations. |

#### Source Object Properties

| Property | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `provider` | String | Yes | - | Git forge provider: `gitlab` or `github`. |
| `repository` | String | Yes | - | Target repository path in `namespace/repo` format. |
| `primary` | Boolean | No | `false` | Designates the primary source for CI status and metadata fallback. |
| `credential` | String | No | Provider default | Name of environment variable holding API access token. |

---

### 3. `config/icons.json`

Maps symbolic icon keys to remote SVG assets. Unresolved icons fail silently without breaking markup.

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `baseUrl` | String | Yes | - | HTTPS base URL hosting the remote SVG icon assets. |
| `icons` | Object | Yes | - | Dictionary mapping icon keys to object records `{ "file": "...", "title": "..." }`. |

---

## Command Line Interface (CLI) Reference

Parameters accepted by `Build-Profile.ps1`:

| Parameter | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `-Configuration` | String | No | `./config/profile.json` | Literal path to the master profile JSON configuration file. |
| `-Target` | String | No | `All` | Target platform output. Accepted values: `All`, `GitLab`, `GitHub`. |
| `-OutputDirectory` | String | No | `./dist` | Destination root directory for generated platform subdirectories. |
| `-Check` | Switch | No | `False` | Performs dry-run comparison. Emits exit code `1` if generated output differs from disk. |
| `-Strict` | Switch | No | `False` | Halts execution on unexpected HTTP errors during provider API requests. |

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

`dist/` is `.gitignore`d and only materializes as a CI artifact — it's not committed. `resources/*.svg`, including the compiler-generated `resources/banner.svg`, are **not** uploaded by this pipeline; they're source files synced out-of-band to the object storage host named in `config/icons.json`'s `baseUrl`. Regenerate and re-sync `banner.svg` any time `config/ascii-header.txt` changes, same as any other icon edit.
