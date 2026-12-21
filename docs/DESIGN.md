# How PowerShell Toolbox works

## Three standalone entry points

All three scripts carry the same `rfs-common` block. That keeps a single script portable when copied out of the release. [Shared tests](../tests/Common.Tests.ps1) compare the blocks for drift. Help and version checks finish before authentication or file access.

- [Get-RepoList](../Get-RepoList.ps1) shapes the GitHub CLI response into a stable set of fields, sorted by name. Table output adapts to the terminal. The object path preserves typed values so a pipeline can keep working with them.
- [Get-RepoDigest](../Get-RepoDigest.ps1) collects the requested sources, then writes one Markdown file. A summary stops at repository metadata and local folder names. The full report adds project details and bounds the README excerpts.
- [Invoke-RepoReview](../Invoke-RepoReview.ps1) checks the decision log before starting a review. It shows one project at a time. Confirmed GitHub actions use PowerShell's `ShouldProcess`. Simulated changes have separate counts and `WHATIF` log records.

The scripts keep command output separate from status messages. Dark and light terminal colors follow the [RFS palette](https://real-fruit-snacks.github.io/rfs-brand/#color). Text labels carry the status when colors are off. See [Usage](USAGE.md) for flags and examples.

## Web examples

The [workspace](https://real-fruit-snacks.github.io/powershell-toolbox/#scripts) uses five fictional projects defined in [script.js](script.js). One is a fork and another is archived, leaving three for the default digest and review. The list example includes all five until you exclude forks.

Changing a format, source or sort order updates the example and the command together. Each review command includes `-WhatIf`. A practice log lasts until you restart the example or reload the page. The only saved preference is the color theme. The examples make no GitHub requests.

All three example panels share grid rows. Only the selected one is interactive. Scroll inside a longer result to read the remaining entries. In the review, focus the sample to use its letter shortcuts. A longer command, a new repository or a clipboard status fits the same space as the other choices, even with larger text.

The page uses the same toolbox silhouette in the 64-unit product icon and the cover illustration. The orange prompt and steel handle stay legible in a 16-pixel tab. Two static lake scenes, the icon sprite and all fonts ship with the site. The README offers still PNGs in both themes for reduced motion. The same preference disables page transitions and animation.

## Verification

Pester substitutes [a local command](../tests/stub/gh.ps1) for GitHub CLI. The documentation tests compare examples and option tables against PowerShell help. [The artwork check](../tools/check-art.py) verifies icon frames, manifest entries, cover composition, image sizes and font coverage. The [contributor guide](../CONTRIBUTING.md) describes how to run the checks.
