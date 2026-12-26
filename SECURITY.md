# Reporting a vulnerability

Keep sensitive details private. Leave identifying information, logs and attachments out of public issues and pull requests. Leave out access tokens and real project names too.

Open the affected repository’s **Security** tab and choose [**Report a vulnerability**](https://github.com/Real-Fruit-Snacks/powershell-toolbox/security/advisories/new) if it’s available. Otherwise, [request a private contact](https://github.com/Real-Fruit-Snacks/.github/issues/new?template=contact.yml). That request is public, so leave out the details.

Once you have a private channel, include the script name, its `-Version` output, your PowerShell version and operating system. Show what happened with fictional repository names and the smallest input that reproduces it.

Expect an acknowledgement within seven days. Once the issue is confirmed, the maintainer will explain the planned fix or mitigation.

## What the scripts access

- Local digests read the folders you select. Full reports may include file paths, Git remotes, commit messages and README excerpts. Review them before sharing. A summary can still contain private names.
- A full local digest runs Git on each project, but never with the project's own Git settings, hooks or filters. Filters from your own Git settings, such as Git LFS, still apply.
- GitHub operations run through your signed-in GitHub CLI. Confirm the account with `gh auth status` before reviewing projects. Preview decisions with `-WhatIf`. Every review writes a local log.
- A live archive makes a repository read-only. A confirmed deletion cannot be reversed by the script. Keep an independent backup of work you need.
- The [project page](https://real-fruit-snacks.github.io/powershell-toolbox/) runs examples on fictional data. It does not sign in or invoke the scripts.

Use the [release checksums](https://github.com/Real-Fruit-Snacks/powershell-toolbox/releases/latest) and the [download guide](docs/USAGE.md#check-the-download) to check your copy.
