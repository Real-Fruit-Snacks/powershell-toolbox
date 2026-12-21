# powershell-toolbox

List GitHub repos, build a digest and review each project

<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: light)" srcset="docs/assets/cover-light-still.png">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/cover-dark-still.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/cover-light.svg">
  <img alt="PowerShell Toolbox, a steel toolbox with an orange prompt on a ridge above a lake at sunrise" src="docs/assets/cover-dark.svg" width="100%">
</picture>

## Start locally

Download the [scripts ZIP and checksums](https://github.com/Real-Fruit-Snacks/powershell-toolbox/releases/tag/v1.2.0).
[Verify the ZIP](docs/USAGE.md#check-the-download), extract it into a new folder and open that folder in Windows PowerShell 5.1 or PowerShell 7.

```powershell
.\Get-RepoDigest.ps1 -Version
.\Get-RepoDigest.ps1 -Local -SummaryOnly
```

This writes `repos-digest.md` in `$HOME\Projects`, or in `RFS_PROJECTS` if set.
Use `-LocalRoot` instead of `-Local` to scan a different folder.

- Each script runs on its own. The local digest works offline.
- Export lists as JSON, CSV or Markdown, or pipe objects into PowerShell.
- Start a review with `-WhatIf` to log choices without changing GitHub.

## Work with GitHub

Install [GitHub CLI](https://cli.github.com/) and check the active account before reviewing repositories.

```powershell
gh auth status
.\Get-RepoList.ps1 -Format Table
.\Invoke-RepoReview.ps1 -SortBy size -WhatIf
```

| Script | Purpose |
|---|---|
| [`Get-RepoList.ps1`](Get-RepoList.ps1) | List GitHub repositories with visibility, language and last push. |
| [`Get-RepoDigest.ps1`](Get-RepoDigest.ps1) | Save a Markdown report on GitHub repositories or local folders. |
| [`Invoke-RepoReview.ps1`](Invoke-RepoReview.ps1) | Review repositories one at a time and log each decision. |

## Learn more

[Try the scripts on sample projects](https://real-fruit-snacks.github.io/powershell-toolbox/#scripts) · [Options and privacy](docs/USAGE.md) · [Changes](CHANGELOG.md)

[Issues](https://github.com/Real-Fruit-Snacks/powershell-toolbox/issues) · [Contributing](CONTRIBUTING.md) · [Report a vulnerability](SECURITY.md)

## License

[MIT](LICENSE)
