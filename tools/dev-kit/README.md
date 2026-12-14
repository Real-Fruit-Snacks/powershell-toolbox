<!-- This is offline/README.md in the dev kit. tools/build-dev-kit.ps1 fills in the version, package list and installer links. -->
# PowerShell Toolbox developer kit

Test release {{VERSION}} in a fresh Windows x64 folder without connecting to GitHub. This kit includes source from <!-- kit:ref -->the release commit<!-- /kit:ref -->. PowerShell and Python are installed separately.

## Start here

1. Check the ZIP against `SHA256SUMS.txt` from the same release. Extract it into a new folder. If execution is restricted, follow your organization's process for reviewed scripts.
2. Open the extracted `powershell-toolbox-{{VERSION}}-dev` folder in Windows PowerShell 5.1 or PowerShell 7. Run the setup command from that folder each time you open a new window.

```powershell
.\offline\setup.ps1
```

Setup loads the pinned modules for this PowerShell session. It uses the bundled wheels to create `offline\venv`. If a required runtime is missing, install it separately and run setup again.

## Check the kit

```powershell
Invoke-ScriptAnalyzer -Path . -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-Pester .\tests
.\offline\venv\Scripts\python.exe tools\check-art.py
```

A clean lint run prints nothing. The tests use a local substitute for GitHub CLI. The final check reads the artwork and fonts without editing them. See `CONTRIBUTING.md` for changes to scripts, documentation or artwork.

## Included files

<!-- kit:contents -->
<!-- /kit:contents -->

## Runtimes and optional tools

Installers are listed for reference. Only the GitHub operations require `gh`, a signed-in account and a connection. You can generate local reports offline.

<!-- kit:toolchain -->
<!-- /kit:toolchain -->
