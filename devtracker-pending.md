# profile-compiler devtracker

### TASKS

Work through the task items in `devtracker-pending.md`.

- If a task is not in its proper category, move it to the correct section.
- If a task is incomplete, relies on a temporary workaround instead of best practice, or is a simple implementation rather than the ideal advanced method, add an inline comment block starting with `> **After Thought:**` or `> **Note!**`. Describe the alternatives, potential issues or future design considerations.

#### Devtracker format

The devtracker is read by agents and by tools, so follow the format exactly.

| Item | Format                                               | Example                                                         |
| ---- | ---------------------------------------------------- | --------------------------------------------------------------- |
| Epic | ``### EPIC: `{CATEGORY}-E{NNN}` NEEDS[...] - Title`` | ``### EPIC: `DB-E002` NEEDS[WEB-E001] - Build database schema`` |
| Task | ``- [ ] `TSKE{NNN}.{n}` NEEDS[...] - Title``         | ``- [ ] `TSKE002.2` NEEDS[TSKE002.1] - Build the schema``       |

- `NEEDS[...]` is optional. It holds one or more IDs separated by commas. Omit it when there are no dependencies.
- Epics can need epics or tasks. Tasks can need tasks or epics, including ones in other epics. Example: `NEEDS[TSKE002.2, TSKE001.2, WEB-E001]`.
- IDs are always wrapped in backticks in their definition line and are never reused. Epic numbers are global across categories, so `TSKE001.1` always belongs to epic 001.
- Categories are short uppercase codes such as `WEB`, `DB`, `UI`, `CI`, `DOC`. Add a new one only when none fit.
- A task belongs to the epic whose number is in its ID, and sits under that epic's heading.
- Mark done with `- [x]`.

Rules for agents:

- A task is available only when every ID in its `NEEDS[...]` is done. A task ID is done when checked. An epic ID is done when all of its tasks are checked.
- A task under an epic with `NEEDS[...]` is also blocked until that epic's dependencies are done.
- Pick the first available unchecked task. Do not start blocked tasks.
- Every ID in a `NEEDS[...]` must exist in the file. Never create circular dependencies.
- When renaming or removing an ID, update every `NEEDS[...]` that references it.
- For PowerShell (`Build-Profile.ps1`) tasks, use skill: `phellams-aa`.
- For SVG/icon/design and contrast tasks, use skill: `fluent-ui-v1`.

Parsing patterns for tools:

```text
Epic:  ^### EPIC: `([A-Z]+-E\d{3})`(?: NEEDS\[([^\]]*)\])? - (.+)$
Task:  ^- \[( |x)\] `(TSKE\d{3}\.\d+)`(?: NEEDS\[([^\]]*)\])? - (.+)$
```

# tasks

Captured from the design audit of `dist/github/README.md` and `dist/gitlab/README.md` (see `resources/`, `config/*.json`, `Build-Profile.ps1`). Goal: production-ready for daily use on both GitHub and GitLab profiles.

> **Note!** All epics below are complete. Verified end-to-end with `pwsh -NoProfile -File ./Build-Profile.ps1 -Target All` against the live GitLab/GitHub APIs (real data, not fixtures), a PowerShell AST parse (`[System.Management.Automation.Language.Parser]::ParseFile`), a `-Check` idempotency run (reports `Unchanged` on a second run with no config changes), and a rasterized (`inkscape --export-type=png`) visual check of `resources/banner.svg`.

### EPIC: `ASSET-E001` - Icon and badge consistency

- [x] `TSKE001.1` - Remove duplicate release-badge SVGs and drop the gradient pill badge from use
    > **Note!** Three byte-identical copies existed: `resources/release-badge.svg`, `resources/badges/release-badge.svg`, `resources/badges/release-bagde.svg` (typo). The badge itself didn't fit: it's a 52×16 gradient pill with a webfont (`Inter,Segoe UI,...`) that can't load in `<img>`-mode SVG (sandboxed, no external resource fetch), so text would fall back to whatever the viewer's system font is against a hardcoded 52px width. It also carried no data (just the static word "release") and didn't match the flat 2px-stroke icon style used everywhere else. All three deleted, `resources/badges/` removed.
- [x] `TSKE001.2` - Unify `pipeline-failed.svg` and `pipeline-failure.svg` into one color/icon
    > **Note!** Same meaning (GitLab `failed` vs GitHub Actions `failure`), same icon (`circle-x`), previously different hue. `pipeline-failure.svg` deleted; `icons.json`'s `pipeline-failure` key now aliases `pipeline-failed.svg`.
- [x] `TSKE001.3` - Add missing CI pipeline status icons/keys
    > **Note!** Added `pipeline-running.svg`, `pipeline-pending.svg`, `pipeline-canceled.svg`, `pipeline-skipped.svg`, `pipeline-manual.svg`, `pipeline-timed-out.svg`, `pipeline-unknown.svg`. `icons.json` aliases the full set of raw GitLab/GitHub status strings (`created`, `scheduled`, `preparing`, `waiting_for_resource` → pending icon; `cancelled` → canceled icon; `neutral` → skipped icon; `action_required` → manual icon; `stale` → unknown icon; `timed_out` matches GitHub's literal underscore spelling) onto these seven files, so `Render-Project`'s existing dynamic `"pipeline-$($Project.PipelineStatus)"` lookup (`Build-Profile.ps1`) needed no code change — adding the keys was sufficient.
- [x] `TSKE001.4` NEEDS[TSKE001.2] - Audit icon colors for light/dark contrast on both `#ffffff` and `#0d1117`
    > **Note!** Replaced every icon's `prefers-color-scheme` light/dark pair with one fixed color computed to land in the relative-luminance band (~0.13–0.30) that clears ~3:1 contrast against both backgrounds simultaneously, and dropped the `<style>` blocks entirely. Rationale: GitHub/GitLab serve these via `<img src>`, which is commonly proxied and may strip embedded `<style>`/media-query behavior anyway, and even where honored it follows the _viewer's OS_ theme, not the forge's own theme toggle — a single well-chosen color is more predictable in production than a clever-but-fragile trick. Applied to all 18 existing icons plus every icon added in this epic.
- [x] `TSKE001.5` - Resolve unused resources: `dotnet.svg`, `mirror.svg`, `project.svg`, `user.svg`
    > **Note!** `dotnet.svg` wired in as a new `dotnet` icon key (the tagline advertises .NET; now available for any project tagged with it). `mirror.svg` wired in and used by `UI-E003/TSKE003.6` to mark non-primary source links. `project.svg` and `user.svg` had no concrete rendering role identified — deleted rather than left as dead assets.
- [x] `TSKE001.6` - Add a `status-in-dev` icon/key (or alias it)
    > **Note!** Superseded by `DATA-E002/TSKE002.1`: rather than carry two status spellings with an icon alias, `in-dev` was normalized to `development` in the data itself, so only one `status-development` key is needed. The `status-in-dev` alias was added here, then removed again once the data was normalized — see `DATA-E002/TSKE002.1`.

### EPIC: `DATA-E002` NEEDS[ASSET-E001] - Registry data cleanup

- [x] `TSKE002.1` NEEDS[TSKE001.6] - Normalize the status vocabulary in `repositories.json`
    > **Note!** All `in-dev` values renamed to `development` (matching `icons.json`'s `status-development` key); the now-redundant `status-in-dev` alias was removed from `icons.json`.
- [x] `TSKE002.2` - Fix category/icon mismatches on non-JS entries tagged `javascript`
    > **Note!** `phellams-automator` (a Debian-based Docker build image, not JS) changed to `icons: []` — no language icon fits a multi-language build image. `bugkb`'s icon was genuinely ambiguous (I didn't have evidence of its implementation language); asked the user rather than guessing. Resolved via `TSKE002.3` below.
- [x] `TSKE002.3` - Support multiple icons per project (schema: `icon` singular → `icons` array)
    > **Note!** User-requested during `TSKE002.2`: a single `icon` field couldn't represent a multi-technology project (bugkb turned out to need a SQL icon, not JS). `repositories.json` migrated from `"icon": "x"` to `"icons": ["x", ...]` across every project; `Get-Project` (`Build-Profile.ps1`) accepts the new array field and still falls back to a legacy singular `icon` string for back-compat. `bugkb` set to `icons: ["sql"]`; added `resources/sql.svg` + `sql` icon key. `Render-Project` now renders every icon in the array in order, immediately after the status icon.
    > **After Thought:** Also found and fixed in the same pass: `hydrozoa`'s `icons: ["typescript"]` had no matching `icons.json` key at all (not even the stale `in-dev` gap — a total miss), so `resources/typescript.svg` + a `typescript` key were added. Its `"name": "hydrazoa"` field was also a typo against both of its source repository paths (`sgkens/hydrozoa`) — corrected to match.

### EPIC: `UI-E003` NEEDS[ASSET-E001, DATA-E002] - Project meta line redesign

- [x] `TSKE003.1` - Drop the redundant literal status word when a release link is already shown
    > **Note!** `Render-Project` now only adds the literal status word (`$parts.Add((Escape-Html $Project.Status))`) when the project has neither a release nor a tag (`$hasVersionSignal`). A version string already implies "released" on its own.
- [x] `TSKE003.2` NEEDS[TSKE003.1] - Give the release/version entry a distinct icon, separate from the status-released icon
    > **Note!** Added `resources/release-tag.svg` (a tag glyph, not the "released" truck). `icons.json`'s `release` key now points at it instead of reusing `released.svg`.
- [x] `TSKE003.3` - Normalize icon sizing to two tiers and fix the hardcoded size override
    > **Note!** Leading status+language icon group standardized to 16px; all inline `<small>` icons (providers, mirror, CI status) standardized to 14px. Removed `icons.json`'s hardcoded `width`/`height: 15` override on the `release` key, which had been silently overriding the call site's requested size.
- [x] `TSKE003.4` NEEDS[TSKE001.3] - Wire the new CI status icons into `Render-Project`
    > **Note!** No code change needed — `Render-Project`'s existing dynamic key lookup already picks up every new `pipeline-*` entry added in `ASSET-E001/TSKE001.3` automatically. Verified via live API data during testing (saw `pipeline-failed` and `pipeline-success` render correctly end-to-end).
- [x] `TSKE003.5` - Reduce meta-line visual weight
    > **Note!** Description moved off the title line (dropped the em-dash) onto its own line below the title; `<small>` meta row unchanged otherwise.
- [x] `TSKE003.6` NEEDS[TSKE001.5] - Use the mirror icon to visually distinguish primary vs. secondary source links
    > **Note!** `Get-Project` now tags each resolved source with `IsPrimary` (via `Add-Member`); `Render-Project` prepends the mirror icon to any non-primary source's link label.
- [x] `TSKE003.7` - Decide whether the GitHub/GitLab outputs should actually diverge
    > **Note!** Decided to make the split meaningful: `Render-Project` now takes `$Platform` and orders each project's source links so the link matching the current build target (GitHub repo link first on `dist/github/README.md`, GitLab first on `dist/gitlab/README.md`) comes first, while CI/release/metadata always still come from the explicitly configured primary source regardless of target. Verified in generated output — confirmed opposite ordering on the two files.

### EPIC: `RENDER-E004` - ASCII banner reliability

- [x] `TSKE004.1` - Fix `config/ascii-header.txt` column alignment and the inconsistent `f` glyph
    > **Note!** Fixed the two concrete, mechanical defects: the lone ASCII hyphen `-` in the 'f' glyph (line 2) changed to the box-drawing `─` used by every other connector in the same line, and the one-column misalignment between the rule line and the name line's trailing `/... .. . . .` decoration (both now start at the same column).
    > **After Thought:** Rendered the banner to PNG (`inkscape --export-type=png`) to inspect visually — the art spells "Profile" in a blocky pixel font (not a monogram, as the raw text suggested). There's a small flourish at the top of the 'f' that looks slightly disconnected from its stem at large size; left as-is since it's bespoke pixel art and reshaping it further would be guessing at the user's intended glyph without a spec. Flagged for the user's own visual judgment rather than changed unilaterally.
- [x] `TSKE004.2` NEEDS[TSKE004.1] - Convert the ASCII banner to a rendered SVG image instead of a `<pre>` block
    > **Note!** Added `ConvertTo-AsciiBannerSvg` (`Build-Profile.ps1`): HTML-encodes each line and lays it out with an explicit `<tspan x dy>` per line — positioned by SVG coordinate, not host line-height. Writes `resources/banner.svg` on every build (gated by the same `-Check`/`$different` mechanism as the README outputs). `Render-Profile` emits `<img src="{baseUrl}/banner.svg">` when `icons.json`'s `baseUrl` is a valid `https://` URL and an ASCII header is configured, falling back to the original `<pre>`/`<h1>` logic otherwise. `README.md` updated (architecture diagram, file table, Header Formatting section, CI section note about syncing `banner.svg` to object storage) to match.

### EPIC: `CODE-E005` - Script and doc accuracy

- [x] `TSKE005.1` - Remove the dead redundant branch in `Get-Source`'s title assignment
    > **Note!** `Build-Profile.ps1`: `$result.Title = if ($provider -eq 'gitlab') { $repo.name } else { $repo.name }` collapsed to `$result.Title = $repo.name`.
- [x] `TSKE005.2` - Correct `README.md`'s claim about ASCII header escaping
    > **Note!** The original claim ("injected directly into HTML `<pre>` tags without escaping") was already inaccurate before this epic (the code HTML-encodes it) and is now additionally obsolete after `RENDER-E004` changed the actual mechanism. Updated the file-structure table row, the "Icon Asset Engineering" section (still described the retired `prefers-color-scheme` approach), the "Header Formatting" section, the architecture diagram, and the CI section/example (which also didn't match the real `.gitlab-ci.yml`) to match current behavior.

### EPIC: `RENDER-E006` - Configurable image banners

- [x] `TSKE006.1` - Add a `banners` array to `profile.json` with `before:`/`after:` placement slots

    > **Note!** `Get-ProfileBanners` validates and pre-renders each entry; `Add-BannerSlot` emits them at `header`, `featured`, `projects`, `group:<namespace>`, `activity` and `footer`, filtered by `targets`. Chosen over a Markdown comment placeholder because the README is fully generated with no source template to hold the tag.
    > **After Thought:** A `cacheBust` option (appending `?v=<date>`) was considered for camo-cached S3 SVGs and rejected: it makes output change daily, which breaks `-Check` idempotency and forces a commit on every scheduled run. Origin `Cache-Control: no-cache` is the documented fix instead.

- [x] `TSKE006.2` NEEDS[TSKE006.1] - Add `tiles` rows for multiple click targets per banner
    > **Note!** Links inside a hosted SVG are inert in `<img>` mode on both forges, and inline `<svg>`, `<object>` and image maps are stripped by both sanitizers (audited against GitLab's `banzai` sanitization filters and html-pipeline's allowlist). `tiles` renders several linked `<img>` elements joined with no whitespace inside one `<p>`. Shared validation lives in `ConvertTo-BannerImage`.
    > **After Thought:** Tiles wrap independently on narrow screens, so pixel-exact multi-link layouts are not achievable. Untested on the live forges: whether GitLab keeps `align` on `<p>`.

### EPIC: `CI-E007` - Profile repository pipeline template

- [x] `TSKE007.1` - Add `templates/gitlab/profile-repo.gitlab-ci.yml`
    > **Note!** Clones the compiler at `PROFILE_COMPILER_REF`, builds from the profile repository's `config/`, and commits `README.md` back with `[skip ci]` plus `-o ci.skip`. Not yet run on a live GitLab profile repository.
    > **After Thought:** The ASCII `banner.svg` is regenerated inside the throwaway compiler clone and is not uploaded anywhere; an S3 sync step (or a GitHub Actions equivalent of this template) would be follow-up work.

### backlog

- Lets have Feature Project title pull from json config so users can costomize if they done want 'Featured'
-

### EPIC: `CONFIG-E008` - YAML configuration

- [x] `TSKE008.1` - Accept YAML (`.yml`/`.yaml`) configuration via powershell-yaml
    > **Note!** `Read-ConfigFile` picks the parser by extension. YAML goes through `ConvertFrom-Yaml -Ordered` and then a JSON round trip, because powershell-yaml returns hashtables while `Get-Property` reads `PSObject.Properties`. `Resolve-ConfigFile` probes `.yml`, `.yaml`, `.json` for `profile`, `repositories` and `icons` when no explicit path is set. powershell-yaml is imported lazily, so JSON-only setups still need no module.
- [x] `TSKE008.2` NEEDS[TSKE008.1] - Convert `config/*.json` to YAML and install powershell-yaml in CI
    > **Note!** Verified by compiling the old JSON set and the new YAML set back to back: both `dist/*/README.md` outputs were byte-identical. `.gitlab-ci.yml` and the profile-repo template pin `powershell-yaml` 0.4.12.
    > **After Thought:** The JSON round trip turns unquoted YAML timestamps into ISO strings and costs one extra serialization per file. That is negligible at this config size, but a direct hashtable-aware `Get-Property` would remove it if configs grow large.

### EPIC: `UI-E009` - Project line layout and group ordering

- [x] `TSKE009.1` - Move status and language icons from before the title to the start of the meta line
    > **Note!** The first line now carries only the title and description, joined with ` — ` (reverses the separate description line from `TSKE003.5`). Status and language icons drop from 16px to 14px to match the other meta-line icons, which supersedes the two-tier sizing in `TSKE003.3`.
    > **After Thought:** When a project has no release or tag, the status icon and the literal status word (`development`) now sit side by side. Dropping the word would remove the duplication, but that word is the only status text for readers whose images fail to load.
- [x] `TSKE009.2` - Configurable group order with a merged personal group first
    > **Note!** `Get-ProjectGroups` reads `groups.personal`, `groups.personalTitle`, `groups.order` and `groups.titles` from the profile config. Personal namespaces merge into one `personal` group placed first unless `order` names it. Unlisted groups follow alphabetically. Banner slots address groups by key (`group:personal`, `group:<namespace>`).
