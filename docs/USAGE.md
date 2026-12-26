# PowerShell Toolbox guide

Each script works independently in Windows PowerShell 5.1 and PowerShell 7. Use the [sample workspace](https://real-fruit-snacks.github.io/powershell-toolbox/#scripts) to try fictional projects without signing in. The examples on this page run on your machine.

## Check the download

Get `powershell-toolbox-1.3.1-offline.zip` and `SHA256SUMS.txt` from [release v1.3.1](https://github.com/Real-Fruit-Snacks/powershell-toolbox/releases/tag/v1.3.1). Open PowerShell in your download folder. This comparison stops before extraction if the file differs.

```powershell
$zip = 'powershell-toolbox-1.3.1-offline.zip'
$line = @(Get-Content .\SHA256SUMS.txt | Where-Object { ($_ -split '\s+')[-1].TrimStart('*') -eq $zip })
if ($line.Count -ne 1 -or (Get-FileHash -Algorithm SHA256 $zip).Hash -ne ($line[0] -split '\s+')[0]) {
    throw 'Check the ZIP and the checksum list. Download the matching pair again.'
}
Expand-Archive -LiteralPath $zip -DestinationPath .\toolbox
Set-Location .\toolbox\powershell-toolbox-1.3.1
.\Get-RepoDigest.ps1 -Version
```

Use a fresh destination when upgrading. Keep your earlier scripts and reports until the new copy works. If your computer blocks the scripts, follow your organization's policy for running reviewed PowerShell files.

## Choose a projects folder

By default the scripts look in `$HOME\Projects`. Set `RFS_PROJECTS` in the current window to change both the scan location for `-Local` and the base for relative report or log paths. An absolute output path takes precedence. A report replaces a file with the same name. Review logs append instead.

```powershell
$env:RFS_PROJECTS = Join-Path $HOME 'Projects'
.\Get-RepoDigest.ps1 -Local -SummaryOnly -OutFile inventory.md
```

This lists the names of direct subfolders, including projects without Git. To scan another parent directory without changing where reports go, use `-LocalRoot`. Use `-Help` on any script to see all options.

## List repositories

For GitHub operations, install [GitHub CLI](https://cli.github.com/), sign in with `gh auth login` if needed, and check `gh auth status`. Review the active account and host. The scripts use the existing CLI session.

```powershell
.\Get-RepoList.ps1 -Format Markdown -OutFile repos.md
.\Get-RepoList.ps1 -ExcludeForks -Format CSV -OutFile sources.csv
.\Get-RepoList.ps1 -Format JSON
.\Get-RepoList.ps1 -Format Object | Where-Object Archived | Select-Object Name, Pushed
```

The default table adapts to terminal width. `-Json` is a shortcut for `-Format JSON`. Object output stays in the pipeline, or saves to CLIXML with `-OutFile`. With no matches you get an empty JSON array or just the CSV header. Add `-Owner` to choose an account or organization. The list and review scripts request 1,000 repositories by default. Increase `-Limit` up to 10,000.

## Collect project notes

```powershell
.\Get-RepoDigest.ps1 -GitHub -Local -SummaryOnly -OutFile overview.md
.\Get-RepoDigest.ps1 -GitHub -MaxReadmeChars 1200 -OutFile notes.md
```

- `-SummaryOnly` lists GitHub metadata and local project names. It skips README requests, Git history and local file scans. Even a summary may contain private names or descriptions.
- A full digest can include README excerpts, paths, remotes and commit messages. Check the file before sharing. Each README is limited to 8,000 characters by default.
- Git details come from each project's history and files, not its Git settings, so scanning an unzipped project doesn't run the programs those settings name. Changes inside submodules aren't counted. Files hidden only by `core.excludesFile` in a project's `.git/config` count as changes.
- On Windows, the digest doesn't open network paths that a project on your computer names for Git, because that can offer your sign-in to another server. A project whose Git folder names one, or goes through a link, is listed without Git details. If the project has file names that can't be checked, its changes show as `unknown`. Two cases are not covered: a project that is itself on a network share is read as it is, and a drive letter that you connected to a share counts as part of your computer.
- The GitHub digest requests up to 1,000 repositories. It skips forks and archived projects unless you add `-IncludeForks` or `-IncludeArchived`. A full report fetches the file list and README for each project, so large accounts may hit service limits.
- Read warnings in the terminal and the report. A failed request leaves a note. An unavailable README with a 404 response is treated as missing.

## Review one at a time

```powershell
.\Invoke-RepoReview.ps1 -SortBy pushed -WhatIf
```

Review starts with the oldest push. Use `-SortBy size` for largest first or `-SortBy name` for alphabetical order. Forks and archives are excluded by default. Press a key and then Enter.

| Key | Action |
|---|---|
| K | Keep the project and continue. |
| O | Open the project in a browser on a live run. The web example shows sample details. |
| A | Preview archiving. A live archive requires a separate yes. |
| D | Type the exact repository name, including capitalization. Press Enter without a name to cancel. |
| Q | Stop and print the counts and log location. |

**Keep `-WhatIf` while practicing.** A preview still reads repository information and writes a local `repo-review-*.log`. Simulated changes are marked `WHATIF`. Choose `-LogPath` for a specific location.

Without `-WhatIf`, confirmed actions change GitHub immediately. Deletion cannot be undone by the script. Check the full owner and repository name and keep a backup before making changes. If a request fails, check your current access. The script never asks GitHub to increase your permissions.

## Terminal output

Use `$env:RFS_THEME = 'light'` for a light terminal, or `$env:NO_COLOR = '1'` for plain text. The scripts also use plain text for redirected output and `TERM=dumb`. Run `-Version` or `-Help` without a GitHub session.

With `powershell -File` or `pwsh -File`, success returns 0, runtime errors return 1 and usage checks inside the scripts return 2. PowerShell handles unknown flags or invalid parameter values before script code runs and may return its own error code. In a PowerShell pipeline the scripts preserve objects and exceptions.

[How it works](https://github.com/Real-Fruit-Snacks/powershell-toolbox/blob/main/docs/DESIGN.md) · [Test and build](https://github.com/Real-Fruit-Snacks/powershell-toolbox/blob/main/CONTRIBUTING.md) · [Private reporting](https://github.com/Real-Fruit-Snacks/powershell-toolbox/security/advisories/new)
