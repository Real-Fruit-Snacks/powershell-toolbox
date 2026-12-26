# Changelog

## v1.3.1 — 2026-12-26

The digest of your GitHub projects is ready in about a quarter of the time. All three scripts also notice an error from a `gh` function of your own.

### Changed

- `Get-RepoDigest.ps1 -GitHub` is about four times as fast. It asks GitHub for several projects at a time, and the report is the same.

### Fixed

- With a PowerShell function of your own named `gh`, all three scripts notice an error that the function reports. They used to go by the exit code of the last program, so a README that could not be fetched was listed as missing.

## v1.3.0 — 2026-12-25

Scanning a folder you downloaded is safer. The digest no longer follows a project's own Git settings, which could run a command on your computer, and on Windows it no longer opens network paths that a project names. If you use `Get-RepoDigest.ps1 -Local` on projects from other people, update.

### Security

- `Get-RepoDigest.ps1` no longer follows the Git settings inside the folders it scans. A full report ran Git with each project's own `.git/config`, which can name programs to start: a file monitor, hooks, filters, a signature checker or a fetch command. A downloaded folder could use that to run a command on your computer. Git now reads each project through a temporary Git folder without those settings. `-SummaryOnly` was not affected.
- On Windows, `Get-RepoDigest.ps1` no longer opens the network paths that a downloaded project names for Git. Opening one can offer your Windows sign-in to that server. A project could name one in its `.git` file, `commondir`, `objects/info/alternates` or index, and in any repository or submodule below it. If the project's own Git folder names a network path, goes through a link or has an unusual `alternates` file, the project is now listed without Git details. The digest says so in a line that starts with `Git: not read`. Git no longer looks into the repositories below a project.
- Two cases are not covered. A project that is itself on a network share is read as it is, and a drive letter that you connected to a share counts as part of your computer.

### Changed

- Changes inside submodules no longer count as uncommitted changes, because checking them means running Git with the submodule's settings. A project whose changes Git can't list shows `unknown` instead of 0.
- On Windows, the number of changes is also `unknown` when a tracked file has become a repository, a tracked folder has become a link, the index holds a name that Windows can't store as written or that looks like a short name (`NAME~1`), or a project holds too many other repositories to leave out one by one.
- On Windows, a project whose `.git` folder is a link, or has links among its branches or objects, no longer shows Git details. Links on the way to your projects folder still work.
- Files that a project hides with `core.excludesFile` in its own `.git/config` now count as uncommitted changes, because that setting can name any file on your computer. `.gitignore`, `.git/info/exclude` and the `core.excludesFile` in your own Git settings still work.
- The digest shows the remote URL as the project saved it, without `url.<base>.insteadOf` rewrites from your own Git settings.
- The project page downloads one background image, for the theme in use, and downloads it as WebP. A first visit is about 1.3 MB smaller.

### Fixed

- Commit subjects and branch names keep their accents in Windows PowerShell 5.1.
- A `.git` folder that isn't a repository no longer shows the details of a repository above it.

## v1.2.0 — 2026-12-14

PowerShell Toolbox adds a short project inventory, clearer review confirmations and consistent exports. Try all three scripts with fictional projects on the new project page. The scripts ZIP now includes the offline guide.

### Added

- Run `Get-RepoDigest.ps1 -Local -SummaryOnly` to list project names without reading project files. With `-GitHub`, the summary skips README and file-list requests.
- Check any script with `-Help` or `-Version` before signing in. Use `Get-RepoList.ps1 -Json` for JSON output.
- Try the web examples in dark and light themes. Change a format or filter, practice a review, and copy the corresponding command. All copied review commands include `-WhatIf`.

### Changed

- Review shows the active project, checks the log location and separates simulated actions from real counts. A live archive requires a separate yes. Deletion requires an exact, case-sensitive name. The script no longer tries to expand account permissions.
- Tables adapt to small terminals. Redirected text and `NO_COLOR` output use plain labels. The developer kit now validates the actual covers, fonts and install icons offline.
- The release workflow builds candidate downloads for review. The repository owner publishes the checked files separately.

### Fixed

- Empty list results preserve JSON and CSV structure. Newer PowerShell releases no longer add a warning ahead of the CSV header.
- The digest removes credentials and query strings from remote URLs and omits the computer name. It skips linked project directories. If no local root is available for a local-only report, it leaves the previous report in place.
- A failed GitHub file-list or README request is recorded in the digest. Only a 404 is treated as a missing resource.

## v1.1.0 — 2026-11-05

Each release now has two downloads: a zip of the three scripts, to install without git, and a dev kit to lint, test and work on them on Windows with no network. The scripts take the same parameters and do the same things as in v1.0.1, and still need gh and the network when they run.

### Added

- Two downloads on every release. `powershell-toolbox-<version>-offline.zip` is the three scripts with the README, changelog and licence, to install without git; the scripts still need `gh` and the network when they run. `powershell-toolbox-<version>-dev-windows-x64.zip` is the repo with Pester, PSScriptAnalyzer and the art's Python wheels, and `offline/setup.ps1`, to lint, test and regenerate the art on Windows with no network. `SHA256SUMS.txt` lists both.
- `tools/build-dev-kit.ps1` builds them. `tools/versions.psd1` pins Pester, PSScriptAnalyzer and Python for CI and the dev kit alike.
- The `offline` workflow builds the downloads, cuts off the network and runs the lint, tests and art check from the unzipped dev kit, on Windows PowerShell 5.1 and PowerShell 7. Pushing a `v*` tag now publishes the release through `release.yml`, once CI and those checks pass.

## v1.0.1 — 2026-11-05

Dayshift colours match the current RFS palette, and the README and project page are new. The scripts take the same parameters and do the same things as in v1.0.0.

### Changed

- Dayshift console colours (`RFS_THEME=dayshift`) now use the current RFS values: Mute `#666A73`, Ember `#C03B0A`, Amber `#925F00`, Mint `#15794D`.
- New README and project page: an index of the scripts, each name hung on its hyphen, beside real recorded runs. On the page you can step through a recorded `-WhatIf` review with the D, A, K, O and Q keys.

### Added

- `docs/art`: `Record-Runs.ps1` records real runs (public repos only, archive and delete blocked), `make-art.py` turns them into the README art, the page's replay data and the transcripts. CI fails if they're out of date.
- `tests/Docs.Tests.ps1`: the README and the page can only name parameters and values the scripts accept, and the page's synopses and parameter tables must match each script's help.
- A monthly link check.

## v1.0.0 — 2026-10-26

First public release.

### Breaking

- `Get-RfsRepos.ps1` is now `Get-RepoList.ps1`. `-Owner` defaults to the account `gh` is logged in as, no longer Real-Fruit-Snacks. `-IncludeForks:$false` is now `-ExcludeForks`.
- `Review-GitHubRepos.ps1` is now `Invoke-RepoReview.ps1`, because `Review` is not an approved PowerShell verb.

### Fixed

- `Get-Help` showed no help for `Get-RfsRepos.ps1`: `#requires` sat above the help block. All three scripts now put help first.
- `Get-RepoDigest.ps1` printed push dates as `10/01/2026 12:00:00` on PowerShell 7, where `ConvertFrom-Json` already returns a DateTime. Dates are now `yyyy-MM-dd` on both versions.
- Windows PowerShell 5.1 decoded `gh` output with the OEM code page, so non-ASCII READMEs and descriptions came out garbled. `gh` output is now read as UTF-8.
- Windows PowerShell 5.1 could throw on any `gh` or `git` stderr line under `$ErrorActionPreference = 'Stop'`, which hid the real error message.
- `Invoke-RepoReview.ps1` used `exit`, which closes the whole PowerShell window when the script is dot-sourced or piped to `iex`. It now returns.
- `Get-RepoList.ps1 -Format Json` returned an object, not an array, for one repo. Markdown output did not escape newlines in descriptions.
- `Get-RepoDigest.ps1` matched build-folder exclusions with `\` only, so on Linux and macOS it counted `node_modules` files.
- A repo that was never pushed (`pushedAt` empty) no longer breaks the review sort.
- On Windows `Get-RepoDigest.ps1` wrote CRLF for its own lines and kept README text as it came, so the digest had mixed line endings. It is LF throughout now.
- `Get-RfsRepos.ps1` help had a non-ASCII `·` in a BOM-less file, which 5.1 reads as two garbage characters. All scripts are ASCII now.

### Added

- Projects folder: every output file (digest, list `-OutFile`, review log) goes to `$HOME\Projects` by default, or `RFS_PROJECTS` when set. Relative paths resolve there; absolute paths are used as given. Previously files went to the current directory.
- `-Local` on `Get-RepoDigest.ps1`: scans the projects folder. Default digest path is now `Projects\repos-digest.md`.
- `-Owner` on `Get-RepoDigest.ps1`.
- `-WhatIf` on `Invoke-RepoReview.ps1`: walks the list, logs `WHATIF`, changes nothing.
- RFS palette for all console output (Nightshift by default, `RFS_THEME=dayshift`, `NO_COLOR`).
- Pester suite with a stub `gh`, PSScriptAnalyzer settings, CI on Windows PowerShell 5.1, PowerShell 7 on Windows, and PowerShell 7 on Ubuntu.
