# Contributing to PowerShell Toolbox

[Report a problem](https://github.com/Real-Fruit-Snacks/powershell-toolbox/issues/new/choose) with a minimal command, your PowerShell version and the result you expected. Substitute sample names for real projects. Use the [private channel](SECURITY.md) for vulnerabilities.

## Run the checks

Use the versions in [tools/versions.psd1](tools/versions.psd1). Install the pinned PowerShell modules in an isolated test environment. Install the [artwork dependencies](tools/requirements.txt) in a Python 3.14 virtual environment.

```powershell
Invoke-ScriptAnalyzer -Path . -Settings ./PSScriptAnalyzerSettings.psd1
Invoke-Pester ./tests
python tools/check-art.py
```

CI checks Windows PowerShell 5.1 and PowerShell 7 on Windows, plus PowerShell 7 on Ubuntu. The Pester suite also runs PSScriptAnalyzer over `tools` and `tests`, which has [its own rules](tests/PSScriptAnalyzerSettings.psd1). It uses [tests/stub/gh.ps1](tests/stub/gh.ps1) with fictional data. Tests should never need a GitHub account or real repository access.

For offline development, use the Windows x64 developer ZIP on the [release page](https://github.com/Real-Fruit-Snacks/powershell-toolbox/releases/latest). Check its checksum before extracting. Open the kit root in a new PowerShell window, run `.\offline\setup.ps1` and follow `offline/README.md`. The kit contains modules, wheels and their licenses. Install PowerShell and Python separately.

## Change a script

1. Keep each root script independent and ASCII-compatible with Windows PowerShell 5.1. Start with comment-based help followed by `#requires -Version 5.1`.
2. Keep `rfs-common` identical across scripts. Use `Resolve-OutputPath` for paths and `Invoke-Gh` for GitHub operations. Separate status messages from data flowing through the pipeline.
3. Add a focused Pester test and extend the stub when a new GitHub CLI call is needed. Exercise empty results, redirected output and failures. Check `-WhatIf` and cancellation for changes to review actions.
4. Update the README table, [usage guide](docs/USAGE.md), [page reference](docs/index.html), [interactive examples](docs/script.js) and [changelog](CHANGELOG.md). Run the documentation tests against the script help.

## Change the project page

Serve `docs` locally with `python -m http.server 8080 --bind 127.0.0.1 --directory docs`. Check both themes, keyboard control, reduced motion, narrow layouts, zoom, high contrast and the fallback when JavaScript is disabled. Compare copied commands with fixture output.

To edit the cover, use [cover.toml](docs/assets/cover.toml) and [toolbox.svg](docs/assets/toolbox.svg). The renderer expects an adjacent [rfs-brand](https://github.com/Real-Fruit-Snacks/rfs-brand) checkout at v3.3.2. Generate both animated SVGs, the reduced-motion PNGs and the social preview together. Its cover and icon tools have separate rendering dependencies. The offline kit checks existing files without the renderer.

```powershell
python tools/cover.py
python ../rfs-brand/tools/make-app-icon.py --svg docs/icon.svg --out docs --favicon-pngs
python tools/check-art.py
```

## Prepare a release

1. Update all three script versions, the site downloads and the guide. Begin the changelog section with `## vX.Y.Z — YYYY-MM-DD` and a short release summary.
2. Run the checks on the intended commit. Run the **release** workflow on that same ref. It validates versions and builds both ZIPs with [build-dev-kit.ps1](tools/build-dev-kit.ps1). The offline jobs test fresh extractions with the package sources blocked.
3. Review the workflow artifact and compare `SHA256SUMS.txt` with the ZIPs. Exercise an upgrade in a temporary folder. Review the source tree for accidental reports, local instructions, credentials and generated caches.
4. The repository owner publishes the checked commit and the three files after the checks pass. Verify the downloads, README, Pages and social preview on GitHub.
5. Run the **attest release** workflow with the new tag. It checks the published files against `SHA256SUMS.txt` and attests them. Confirm with `gh attestation verify powershell-toolbox-X.Y.Z-offline.zip --repo Real-Fruit-Snacks/powershell-toolbox`.
