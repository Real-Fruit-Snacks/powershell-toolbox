BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script = Join-Path $RepoRoot 'Get-RepoDigest.ps1'
}

Describe 'Get-RepoDigest' {
    BeforeEach {
        $log = Join-Path $TestDrive "gh-$([guid]::NewGuid()).log"
        $out = Join-Path $TestDrive "digest-$([guid]::NewGuid()).md"
        Enter-StubGh -LogPath $log
    }
    AfterEach { Exit-StubGh }

    It 'warns and writes nothing without -GitHub or -LocalRoot' {
        & $script -OutFile $out 3>&1 | Should -Match 'Nothing to do. Pass -GitHub, -Local'
        Test-Path $out | Should -BeFalse
    }

    Context '-GitHub' {
        BeforeEach {
            & $script -GitHub -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
        }

        It 'skips archived repos and forks by default' {
            $digest | Should -Match '## GitHub repos \(2\)'
            $digest | Should -Not -Match 'old-archive'
            $digest | Should -Not -Match 'forked-lib'
        }

        It 'records topics and the top-level listing' {
            $digest | Should -Match '- Topics: powershell, automation'
            $digest | Should -Match '- Top level: src/, README.md'
        }

        It 'keeps README text as UTF-8' {
            $digest | Should -Match 'Caf\u00e9 \u2014 with a fence inside'
        }

        It 'fences each README with more backticks than it contains' {
            $digest | Should -Match '(?m)^````` markdown$'
        }

        It 'writes push dates as dates on both PowerShell versions' {
            $digest | Should -Match '\| test-owner/alpha-tool \| PowerShell \| False \| 2026-10-01 \|'
            $digest | Should -Match '- Last push: 2026-10-01 12:00 UTC'
        }

        It 'uses LF line endings only, on every OS' {
            $digest | Should -Not -Match "`r"
        }

        It 'notes a missing README instead of failing' {
            $digest | Should -Match '(?s)### test-owner/no-readme.*_No README found._'
        }
    }

    It 'says when gh could not fetch a README or file list, instead of calling it missing' {
        $env:RFS_TEST_FAIL = 'api'
        $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
        $digest = [IO.File]::ReadAllText($out)
        $digest | Should -Not -Match '_No README found\._'
        $digest | Should -Match '_README not fetched: .*rate limit'
        $digest | Should -Match "- Top level: \(couldn't fetch: .*rate limit"
        "$warnings" | Should -Match 'rate limit'
        "$warnings" | Should -Match 'GitHub call\(s\) failed'
    }

    It 'treats a 404 as nothing to fetch, without a warning' {
        $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
        $warnings | Should -BeNullOrEmpty
        $digest = [IO.File]::ReadAllText($out)
        $digest | Should -Match '(?s)### test-owner/no-readme.*_No README found._'
        $digest | Should -Not -Match "couldn't fetch|not fetched"
    }

    It 'writes repos-digest.md in the projects folder by default' {
        & $script -GitHub 6>$null
        Test-Path (Join-Path $env:RFS_PROJECTS 'repos-digest.md') | Should -BeTrue
    }

    It 'scans the projects folder with -Local' {
        New-Item -ItemType Directory -Path (Join-Path $env:RFS_PROJECTS 'some-project') -Force | Out-Null
        Set-Content -Path (Join-Path $env:RFS_PROJECTS 'some-project/README.md') -Value '# some project'
        & $script -Local 6>$null
        $digest = [IO.File]::ReadAllText((Join-Path $env:RFS_PROJECTS 'repos-digest.md'))
        $digest | Should -Match '## Local repos \(1\)'
        $digest | Should -Match '### some-project'
        $digest | Should -Match '# some project'
    }

    It 'includes archived repos and forks when asked' {
        & $script -GitHub -IncludeArchived -IncludeForks -OutFile $out 6>$null
        [IO.File]::ReadAllText($out) | Should -Match '## GitHub repos \(4\)'
    }

    It 'passes -Owner through to gh' {
        & $script -GitHub -Owner some-org -OutFile $out 6>$null
        Get-GhCalls $log | Where-Object { $_ -like 'repo list*' } | Should -BeLike 'repo list some-org *'
    }

    It 'cuts READMEs at -MaxReadmeChars' {
        & $script -GitHub -MaxReadmeChars 20 -OutFile $out 6>$null
        [IO.File]::ReadAllText($out) | Should -Match 'truncated at 20 chars'
    }

    Context '-LocalRoot' {
        BeforeAll {
            $root = Join-Path $TestDrive 'src'
            $plain = Join-Path $root 'plain-folder'
            New-Item -ItemType Directory -Path (Join-Path $plain 'node_modules/dep') -Force | Out-Null
            # CRLF on purpose, on every OS: the digest must still come out LF-only.
            [IO.File]::WriteAllText((Join-Path $plain 'README.md'), "# plain folder`r`n`r`nSecond line`r`n")
            Set-Content -Path (Join-Path $plain 'main.py') -Value 'print(1)'
            Set-Content -Path (Join-Path $plain 'package.json') -Value '{}'
            1..5 | ForEach-Object { Set-Content -Path (Join-Path $plain "node_modules/dep/f$_.js") -Value 'x' }

            $repo = Join-Path $root 'git-no-remote'
            New-Item -ItemType Directory -Path $repo | Out-Null
            $hasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)
            if ($hasGit) { git init -q $repo 2>$null }
        }

        It 'treats every top-level folder as a project' {
            & $script -LocalRoot $root -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match '## Local repos \(2\)'
            $digest | Should -Match '### plain-folder'
            $digest | Should -Match '- Manifests: package.json'
            $digest | Should -Match "# plain folder`n`nSecond line"
            $digest | Should -Not -Match "`r"
        }

        It 'leaves node_modules out of the file-type count' {
            & $script -LocalRoot $root -OutFile $out 6>$null
            [IO.File]::ReadAllText($out) | Should -Not -Match '\.js='
        }

        It 'handles a git repo with no remote and no commits' -Skip:(-not (Get-Command git -ErrorAction SilentlyContinue)) {
            & $script -LocalRoot $root -OutFile $out 6>$null
            [IO.File]::ReadAllText($out) | Should -Match '(?s)### git-no-remote.*Uncommitted changes: 0'
        }

        It 'leaves credentials out of a remote URL' -Skip:(-not (Get-Command git -ErrorAction SilentlyContinue)) {
            $credRoot = Join-Path $TestDrive 'creds'
            $remotes = @{
                'user-token'  = 'https://someone:ghp_FAKEtoken0123@github.com/someone/proj.git'
                'token-only'  = 'https://ghp_FAKEtoken0456@github.com/someone/two.git'
                'transport'   = 'gcrypt::https://someone:ghp_FAKEtoken0789@example.com/three.git'
                'scp-style'   = 'git@github.com:someone/four.git'
                'ssh-user'    = 'ssh://git@github.com/someone/five.git'
                'ssh-pass'    = 'ssh://someone:ghp_FAKEtoken0999@example.com/six.git'
            }
            foreach ($name in $remotes.Keys) {
                $credRepo = Join-Path $credRoot $name
                New-Item -ItemType Directory -Path $credRepo -Force | Out-Null
                git init -q $credRepo 2>$null
                git -C $credRepo remote add origin $remotes[$name] 2>$null
            }
            & $script -LocalRoot $credRoot -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Not -Match 'ghp_FAKEtoken'
            $digest | Should -Match '- Remote: https://github\.com/someone/proj\.git'
            $digest | Should -Match '- Remote: https://github\.com/someone/two\.git'
            $digest | Should -Match '- Remote: gcrypt::https://example\.com/three\.git'
            $digest | Should -Match '- Remote: git@github\.com:someone/four\.git'
            $digest | Should -Match '- Remote: ssh://git@github\.com/someone/five\.git'
            $digest | Should -Match '- Remote: ssh://example\.com/six\.git'
        }

        It 'warns about a missing root and carries on' {
            & $script -LocalRoot (Join-Path $TestDrive 'nope'), $root -OutFile $out 3>&1 6>$null | Should -Match 'Not found'
            [IO.File]::ReadAllText($out) | Should -Match '### plain-folder'
        }
    }

    Context 'a scanned folder that sets programs for Git to run' -Skip:(-not (Get-Command git -ErrorAction SilentlyContinue)) {
        # Every trap only creates a marker file. Each control runs plain Git first, to prove the
        # trap works, so a digest that leaves no marker means something.
        BeforeAll {
            function Invoke-TestGit {
                # Drops stderr without failing on Windows PowerShell 5.1.
                $ErrorActionPreference = 'Continue'
                git @args 2>$null
            }
            function New-TrapRepo ([string] $Name) {
                $base = Join-Path $TestDrive "trap-$Name"
                $path = Join-Path $base 'project'
                New-Item -ItemType Directory -Path $path -Force | Out-Null
                Invoke-TestGit init -q -b main $path
                [IO.File]::WriteAllText((Join-Path $path 'notes.txt'), "one`n")
                Invoke-TestGit -C $path add notes.txt
                Invoke-TestGit -C $path -c user.name=Test -c user.email=test@example.invalid commit -q -m 'First commit'
                # Same content, new time: Git has to read the file again.
                (Get-Item -LiteralPath (Join-Path $path 'notes.txt')).LastWriteTimeUtc = [datetime]'2026-01-01'
                [pscustomobject]@{
                    Root   = $base
                    Path   = $path
                    Git    = Join-Path $path '.git'
                    Config = Join-Path (Join-Path $path '.git') 'config'
                    Marker = (Join-Path $base 'marker').Replace('\', '/')
                }
            }
            function Set-TestConfig ([string] $File, [string] $Name, [string] $Value) {
                Invoke-TestGit config --file $File $Name $Value
            }
            function New-MarkerScript ([string] $Path, [string] $Marker) {
                [IO.File]::WriteAllText($Path, "#!/bin/sh`necho ran > '$Marker'`n")
                if ($env:OS -ne 'Windows_NT') { chmod +x $Path }
            }
            function Assert-TrapWorks ($Repo, [string[]] $Command) {
                Invoke-TestGit -C $Repo.Path @Command | Out-Null
                Test-Path -LiteralPath $Repo.Marker | Should -BeTrue -Because "plain git $Command has to set off the trap"
                Remove-Item -LiteralPath $Repo.Marker
                (Get-Item -LiteralPath (Join-Path $Repo.Path 'notes.txt')).LastWriteTimeUtc = [datetime]'2026-01-02'
            }
            function Get-TrapDigest ($Repo) {
                & $script -LocalRoot $Repo.Root -OutFile $out 6>$null
                Test-Path -LiteralPath $Repo.Marker | Should -BeFalse -Because 'the digest must not run what a scanned folder asks for'
                [IO.File]::ReadAllText($out)
            }
        }

        It 'ignores core.fsmonitor' {
            $repo = New-TrapRepo 'fsmonitor'
            Set-TestConfig $repo.Config core.fsmonitor "echo ran > '$($repo.Marker)' #"
            Assert-TrapWorks $repo status
            Get-TrapDigest $repo | Should -Match '- Branch: main \| Commits: 1 \| Uncommitted changes: 0'
        }

        It 'ignores settings from an included file' {
            $repo = New-TrapRepo 'include'
            Set-TestConfig (Join-Path $repo.Git 'more') core.fsmonitor "echo ran > '$($repo.Marker)' #"
            Set-TestConfig $repo.Config include.path more
            Assert-TrapWorks $repo status
            Get-TrapDigest $repo | Should -Match 'Commits: 1 \| Uncommitted changes: 0'
        }

        It 'ignores settings from config.worktree' {
            $repo = New-TrapRepo 'worktree-config'
            Set-TestConfig $repo.Config core.repositoryformatversion 1
            Set-TestConfig $repo.Config extensions.worktreeConfig true
            Set-TestConfig (Join-Path $repo.Git 'config.worktree') core.fsmonitor "echo ran > '$($repo.Marker)' #"
            Assert-TrapWorks $repo status
            Get-TrapDigest $repo | Should -Match 'Commits: 1 \| Uncommitted changes: 0'
        }

        It 'ignores a <Kind> filter' -ForEach @(@{ Kind = 'clean' }, @{ Kind = 'process' }) {
            $repo = New-TrapRepo "filter-$Kind"
            [IO.File]::WriteAllText((Join-Path (Join-Path $repo.Git 'info') 'attributes'), "* filter=trap`n")
            Set-TestConfig $repo.Config "filter.trap.$Kind" "echo ran > '$($repo.Marker)'; cat #"
            Assert-TrapWorks $repo status
            Get-TrapDigest $repo | Should -Match 'Commits: 1 \| Uncommitted changes: 0'
        }

        It 'ignores hooks in <Where>' -ForEach @(@{ Where = '.git/hooks' }, @{ Where = 'core.hooksPath' }) {
            $repo = New-TrapRepo "hooks-$($Where -replace '\W')"
            $hooks = if ($Where -eq 'core.hooksPath') { Join-Path $repo.Path 'my-hooks' } else { Join-Path $repo.Git 'hooks' }
            New-Item -ItemType Directory -Path $hooks -Force | Out-Null
            New-MarkerScript (Join-Path $hooks 'post-index-change') $repo.Marker
            if ($Where -eq 'core.hooksPath') { Set-TestConfig $repo.Config core.hooksPath my-hooks }
            Assert-TrapWorks $repo status
            Get-TrapDigest $repo | Should -Match 'Commits: 1 \| Uncommitted changes'
        }

        It 'does not check signatures with the program a folder names' {
            $repo = New-TrapRepo 'signature'
            $tree = Invoke-TestGit -C $repo.Path rev-parse 'HEAD^{tree}'
            $commit = @(
                "tree $tree"
                'author Test <test@example.invalid> 1767225600 +0000'
                'committer Test <test@example.invalid> 1767225600 +0000'
                'gpgsig -----BEGIN PGP SIGNATURE-----'
                ' '
                ' AAAA'
                ' -----END PGP SIGNATURE-----'
                ''
                'Signed commit'
                ''
            ) -join "`n"
            $file = Join-Path $repo.Root 'commit.txt'
            [IO.File]::WriteAllText($file, $commit)
            Invoke-TestGit -C $repo.Path update-ref HEAD (Invoke-TestGit -C $repo.Path hash-object -t commit -w $file)
            $program = Join-Path $repo.Git 'check'
            New-MarkerScript $program $repo.Marker
            Set-TestConfig $repo.Config gpg.program $program.Replace('\', '/')
            Set-TestConfig $repo.Config log.showSignature true
            Assert-TrapWorks $repo log, '-1'
            Get-TrapDigest $repo | Should -Match '- Last commit: 2026-01-01 00:00:00 \+0000 Signed commit'
        }

        It 'does not fetch missing objects with the command a folder names' {
            $repo = New-TrapRepo 'fetch'
            Set-TestConfig $repo.Config core.repositoryformatversion 1
            Set-TestConfig $repo.Config extensions.partialClone origin
            Set-TestConfig $repo.Config remote.origin.promisor true
            Set-TestConfig $repo.Config remote.origin.url 'ssh://example.invalid/project.git'
            Set-TestConfig $repo.Config core.sshCommand "echo ran > '$($repo.Marker)' #"
            [IO.File]::WriteAllText((Join-Path $repo.Git 'refs/heads/main'), ('1' * 40) + "`n")
            Assert-TrapWorks $repo log, '-1'
            Get-TrapDigest $repo | Should -Match '- Remote: ssh://example\.invalid/project\.git'
        }

        It 'does not open submodules, which bring their own settings' {
            $repo = New-TrapRepo 'submodule'
            $inner = Join-Path $repo.Path 'inner'
            Invoke-TestGit init -q -b main $inner
            Invoke-TestGit -C $inner -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m 'Inner'
            Invoke-TestGit -C $repo.Path add inner
            Invoke-TestGit -C $repo.Path -c user.name=Test -c user.email=test@example.invalid commit -q -m 'Second commit'
            Set-TestConfig (Join-Path (Join-Path $inner '.git') 'config') core.fsmonitor "echo ran > '$($repo.Marker)' #"
            Assert-TrapWorks $repo status
            Get-TrapDigest $repo | Should -Match 'Commits: 2 \| Uncommitted changes: 0'
        }

        It 'runs nothing when every other program setting is a trap' {
            $repo = New-TrapRepo 'rest'
            $trap = "echo ran > '$($repo.Marker)' #"
            [IO.File]::WriteAllText((Join-Path $repo.Path '.gitattributes'), "* diff=trap merge=trap`n")
            $names = @(
                'core.pager', 'pager.status', 'pager.log', 'pager.remote', 'pager.rev-list', 'pager.config', 'interactive.diffFilter'
                'diff.external', 'diff.trap.textconv', 'diff.trap.command', 'merge.trap.driver', 'core.editor', 'sequence.editor'
                'core.askPass', 'core.sshCommand', 'core.gitProxy', 'core.alternateRefsCommand', 'credential.helper'
                'gpg.ssh.program', 'gpg.x509.program', 'gpg.ssh.defaultKeyCommand', 'uploadpack.packObjectsHook'
                'remote.origin.uploadpack', 'remote.origin.receivepack', 'remote.origin.vcs', 'web.browser', 'help.browser'
            )
            foreach ($name in $names) { Set-TestConfig $repo.Config $name $trap }
            foreach ($name in 'status', 'log', 'remote', 'rev-parse', 'rev-list', 'config') { Set-TestConfig $repo.Config "alias.$name" "!$trap" }
            Set-TestConfig $repo.Config hook.trap.event post-index-change
            Set-TestConfig $repo.Config hook.trap.command $trap
            Set-TestConfig $repo.Config remote.origin.url 'https://example.invalid/project.git'
            Set-TestConfig $repo.Config diff.ignoreSubmodules none
            Set-TestConfig $repo.Config status.submoduleSummary true
            Set-TestConfig $repo.Config trace2.eventTarget $repo.Marker
            Set-TestConfig $repo.Config core.worktree '../../elsewhere'
            $digest = Get-TrapDigest $repo
            $digest | Should -Match '- Remote: https://example\.invalid/project\.git'
            $digest | Should -Match '- Branch: main \| Commits: 1 \| Uncommitted changes: 1'
            $digest | Should -Match '- Last commit: .* First commit'
        }

        It 'reads a linked worktree, whose settings live in another folder' {
            $repo = New-TrapRepo 'linked'
            $linkedRoot = Join-Path $TestDrive 'trap-linked-tree'
            New-Item -ItemType Directory -Path $linkedRoot -Force | Out-Null
            Invoke-TestGit -C $repo.Path worktree add -q -b side (Join-Path $linkedRoot 'project')
            [IO.File]::WriteAllText((Join-Path $linkedRoot 'project/new.txt'), "new`n")
            Set-TestConfig $repo.Config core.fsmonitor "echo ran > '$($repo.Marker)' #"
            Invoke-TestGit -C (Join-Path $linkedRoot 'project') status | Out-Null
            Test-Path -LiteralPath $repo.Marker | Should -BeTrue
            Remove-Item -LiteralPath $repo.Marker
            & $script -LocalRoot $linkedRoot -OutFile $out 6>$null
            Test-Path -LiteralPath $repo.Marker | Should -BeFalse
            [IO.File]::ReadAllText($out) | Should -Match '- Branch: side \| Commits: 1 \| Uncommitted changes: 1'
        }
    }

    Context 'Git details' -Skip:(-not (Get-Command git -ErrorAction SilentlyContinue)) {
        BeforeAll {
            function Invoke-TestGit {
                $ErrorActionPreference = 'Continue'
                git -c user.name=Test -c user.email=test@example.invalid @args 2>$null
            }
        }

        It 'match what Git says for <Name>' -ForEach @(
            @{ Name = 'packed refs'; Setup = { param($p) Invoke-TestGit -C $p pack-refs --all; Invoke-TestGit -C $p gc -q } }
            @{ Name = 'a detached HEAD'; Setup = { param($p) Invoke-TestGit -C $p checkout -q --detach } }
            @{ Name = 'a branch with a slash'; Setup = { param($p) Invoke-TestGit -C $p checkout -q -b feature/one } }
            @{ Name = 'staged, changed, deleted and new files'; Setup = {
                    param($p)
                    [IO.File]::WriteAllText("$p/a.txt", "changed`n")
                    Remove-Item -LiteralPath "$p/b.txt"
                    [IO.File]::WriteAllText("$p/staged.txt", "x`n")
                    Invoke-TestGit -C $p add staged.txt
                    [IO.File]::WriteAllText("$p/new.txt", "x`n")
                }
            }
            @{ Name = 'files left out by info/exclude and .gitignore'; Setup = {
                    param($p)
                    [IO.File]::WriteAllText("$p/.git/info/exclude", "*.log`n")
                    [IO.File]::WriteAllText("$p/.gitignore", "*.tmp`n")
                    foreach ($f in 'x.log', 'x.tmp', 'x.keep') { [IO.File]::WriteAllText("$p/$f", "x`n") }
                }
            }
            @{ Name = 'CRLF files with core.autocrlf in the project'; Setup = {
                    param($p)
                    Invoke-TestGit -C $p config core.autocrlf true
                    [IO.File]::WriteAllText("$p/a.txt", "one`r`ntwo`r`n")
                }
            }
            @{ Name = 'a split index'; Setup = { param($p) Invoke-TestGit -C $p update-index --split-index; [IO.File]::WriteAllText("$p/new.txt", "x`n") } }
        ) {
            $root = Join-Path $TestDrive "details $([guid]::NewGuid())"
            $path = Join-Path $root 'project'
            New-Item -ItemType Directory -Path $path -Force | Out-Null
            Invoke-TestGit init -q -b main $path
            Invoke-TestGit -C $path config core.autocrlf false
            foreach ($f in 'a', 'b', 'c') { [IO.File]::WriteAllText("$path/$f.txt", "one`ntwo`n") }
            Invoke-TestGit -C $path add .
            Invoke-TestGit -C $path commit -q -m 'First'
            Invoke-TestGit -C $path commit -q --allow-empty -m 'Second'
            & $Setup $path
            $branch = Invoke-TestGit -C $path rev-parse --abbrev-ref HEAD
            $dirty = @(Invoke-TestGit -C $path status --porcelain).Count
            $last = Invoke-TestGit -C $path log -1 '--format=%ci %s'
            & $script -LocalRoot $root -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match ([regex]::Escape("- Branch: $branch | Commits: 2 | Uncommitted changes: $dirty"))
            $digest | Should -Match ([regex]::Escape("- Last commit: $last"))
        }

        It 'reads SHA-256 and shallow repositories' {
            $root = Join-Path $TestDrive 'formats'
            $long = Join-Path $root 'sha256'
            New-Item -ItemType Directory -Path $long -Force | Out-Null
            Invoke-TestGit init -q -b main --object-format=sha256 $long
            Invoke-TestGit -C $long commit -q --allow-empty -m 'One'
            Invoke-TestGit -C $long commit -q --allow-empty -m 'Two'
            $source = Join-Path $TestDrive 'formats-source'
            Invoke-TestGit init -q -b main $source
            1..3 | ForEach-Object { Invoke-TestGit -C $source commit -q --allow-empty -m "Commit $_" }
            # --depth needs an address. [uri] makes none from a Linux path.
            Invoke-TestGit clone -q --depth 1 "file:///$($source.Replace('\', '/').TrimStart('/'))" (Join-Path $root 'shallow')
            & $script -LocalRoot $root -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match '(?s)### sha256.*Commits: 2 \| Uncommitted changes: 0.*### shallow'
            $digest | Should -Match '(?s)### shallow.*Commits: 1 \| Uncommitted changes: 0'
        }

        It 'count the changes in a worktree of a bare clone' {
            $source = Join-Path $TestDrive 'bare-source'
            $root = Join-Path $TestDrive 'bare-worktree'
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            Invoke-TestGit init -q -b main $source
            [IO.File]::WriteAllText("$source/a.txt", "one`n")
            Invoke-TestGit -C $source add .
            Invoke-TestGit -C $source commit -q -m 'First'
            Invoke-TestGit clone -q --bare $source "$source.git"
            Invoke-TestGit -C "$source.git" worktree add -q -b side (Join-Path $root 'project')
            [IO.File]::WriteAllText("$root/project/a.txt", "changed`n")
            [IO.File]::WriteAllText("$root/project/new.txt", "new`n")
            & $script -LocalRoot $root -OutFile $out 6>$null
            [IO.File]::ReadAllText($out) | Should -Match '- Branch: side \| Commits: 1 \| Uncommitted changes: 2'
        }

        It 'come from a project that borrows objects from another folder on this computer' {
            $source = Join-Path $TestDrive 'lender'
            $root = Join-Path $TestDrive 'borrowers'
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            Invoke-TestGit init -q -b main $source
            Invoke-TestGit -C $source commit -q --allow-empty -m 'First'
            Invoke-TestGit clone -q --shared $source (Join-Path $root 'one')
            Invoke-TestGit clone -q --shared (Join-Path $root 'one') (Join-Path $root 'two')
            # An entry that leads back to its own folder.
            [IO.File]::AppendAllText("$source/.git/objects/info/alternates", "# mine`n../objects`n")
            & $script -LocalRoot $root -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match '(?s)### one.*Branch: main \| Commits: 1 \| Uncommitted changes: 0.*### two'
            $digest | Should -Match '(?s)### two.*Branch: main \| Commits: 1 \| Uncommitted changes: 0'
        }

        It 'are left out when the objects may be on another computer: <Name>' -ForEach @(
            @{ Name = 'slashes'; Entry = '//127.0.0.1/none/objects' }
            @{ Name = 'backslashes'; Entry = '\\127.0.0.1\none\objects' }
            @{ Name = 'an NT path'; Entry = '/??/UNC/127.0.0.1/none/objects' }
            @{ Name = 'after a comment and a local folder'; Entry = "# mine`n../other`n//127.0.0.1/none/objects" }
            @{ Name = 'in quotes'; Entry = '"//127.0.0.1/none/objects"' }
            @{ Name = 'an escaped slash'; Entry = '"\057/127.0.0.1/none/objects"' }
            @{ Name = 'after a UTF-16 mark'; Entry = "$([char]0xFF)$([char]0xFE)`n//127.0.0.1/none/objects" }
            @{ Name = 'a name that is not UTF-8'; Entry = "../caf$([char]0xE9)" }
            @{ Name = 'a drive without a slash'; Entry = 'C:objects' }
        ) {
            $root = Join-Path $TestDrive "borrowed $([guid]::NewGuid())"
            $direct = Join-Path $root 'direct'
            $nested = Join-Path $root 'nested'
            foreach ($path in $direct, $nested) {
                Invoke-TestGit init -q -b main $path
                Invoke-TestGit -C $path commit -q --allow-empty -m 'First'
            }
            $far = [Text.Encoding]::GetEncoding('iso-8859-1').GetBytes("$Entry`n")
            [IO.File]::WriteAllBytes("$direct/.git/objects/info/alternates", $far)
            $near = Join-Path $TestDrive "near $([guid]::NewGuid())"
            New-Item -ItemType Directory -Path "$near/info" -Force | Out-Null
            [IO.File]::WriteAllBytes("$near/info/alternates", $far)
            [IO.File]::WriteAllText("$nested/.git/objects/info/alternates", "$($near.Replace('\', '/'))`n")
            & $script -LocalRoot $root -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match '(?s)### direct.*### nested'
            $digest | Should -Not -Match '- Branch:'
        }

        It 'do not touch another computer that .git points to: <Target>' -ForEach @(
            @{ Target = '//127.0.0.1/none/.git' }
            @{ Target = '/??/UNC/127.0.0.1/none/.git' }
        ) {
            $root = Join-Path $TestDrive "pointers $([guid]::NewGuid())"
            New-Item -ItemType Directory -Path "$root/file", "$root/folder/.git" -Force | Out-Null
            [IO.File]::WriteAllText("$root/file/.git", "gitdir: $Target`n")
            [IO.File]::WriteAllText("$root/folder/.git/HEAD", "ref: refs/heads/main`n")
            [IO.File]::WriteAllText("$root/folder/.git/commondir", "$Target`n")
            Mock Test-Path { $false } -ParameterFilter { "$LiteralPath" -match '127\.0\.0\.1' }
            & $script -LocalRoot $root -OutFile $out 6>$null
            Should -Invoke Test-Path -Times 0 -Exactly -ParameterFilter { "$LiteralPath" -match '127\.0\.0\.1' }
            [IO.File]::ReadAllText($out) | Should -Not -Match '- Branch:'
        }

        It 'keep accents in commit messages and branch names' {
            $root = Join-Path $TestDrive 'accents'
            $path = Join-Path $root 'project'
            New-Item -ItemType Directory -Path $path -Force | Out-Null
            $word = "caf$([char]0xe9)"
            Invoke-TestGit init -q -b $word $path
            $file = Join-Path $TestDrive 'message.txt'
            [IO.File]::WriteAllText($file, "Add $word")
            Invoke-TestGit -C $path commit -q --allow-empty -F $file
            & $script -LocalRoot $root -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match "- Branch: $word \|"
            $digest | Should -Match "- Last commit: .* Add $word"
        }

        It 'are left out for a .git folder that is not a repository' {
            $root = Join-Path $TestDrive 'not-a-repo'
            New-Item -ItemType Directory -Path (Join-Path $root 'empty/.git'), (Join-Path $root 'file') -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $root 'file/.git'), 'nothing here')
            & $script -LocalRoot $root -OutFile $out 6>$null
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match '### empty'
            $digest | Should -Not -Match '- Branch:'
        }

        It 'leave the project and the temporary folder as they were' {
            $root = Join-Path $TestDrive 'untouched'
            $path = Join-Path $root 'project'
            New-Item -ItemType Directory -Path $path -Force | Out-Null
            Invoke-TestGit init -q -b main $path
            [IO.File]::WriteAllText("$path/a.txt", "one`n")
            Invoke-TestGit -C $path add .
            Invoke-TestGit -C $path commit -q -m 'First'
            (Get-Item -LiteralPath "$path/a.txt").LastWriteTimeUtc = [datetime]'2026-01-01'
            $before = Get-ChildItem -LiteralPath $path -Recurse -Force -File | Get-FileHash | ForEach-Object { "$($_.Path) $($_.Hash)" }
            & $script -LocalRoot $root -OutFile $out 6>$null
            $after = Get-ChildItem -LiteralPath $path -Recurse -Force -File | Get-FileHash | ForEach-Object { "$($_.Path) $($_.Hash)" }
            $after | Should -Be $before
            Get-ChildItem -Path ([IO.Path]::GetTempPath()) -Filter 'repo-digest-*' | Should -BeNullOrEmpty
        }
    }

    It 'can produce a short inventory without fetching content or publishing local details' {
        $root = Join-Path $TestDrive 'short'
        $sample = Join-Path $root 'project'
        New-Item -ItemType Directory -Path $sample -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $sample 'README.md') -Value 'Personal notes'
        & $script -GitHub -LocalRoot $root -SummaryOnly -OutFile $out 6>$null
        $text = [IO.File]::ReadAllText($out)
        $text | Should -Match 'test-owner/alpha-tool'
        $text | Should -Match 'project'
        $text | Should -Not -Match 'Personal notes|README\.md|Top level|Branch:'
        $text | Should -Not -Match ([regex]::Escape($sample))
        Get-GhCalls $log | Where-Object { $_ -like 'api *' } | Should -BeNullOrEmpty
    }

    It 'leaves a previous report intact if the only root is missing' {
        Set-Content -LiteralPath $out -Value 'previous'
        { & $script -LocalRoot (Join-Path $TestDrive 'missing') -OutFile $out 3>$null 6>$null } | Should -Throw '*No local project folder*'
        Get-Content -LiteralPath $out | Should -Be 'previous'
    }

    It 'drops remote query parameters and fragments' {
        Invoke-Expression (Import-ScriptFunction -Path $script -Name 'Hide-UrlCredential')
        Hide-UrlCredential 'https://example.org/one.git?key=demo#tag' | Should -Be 'https://example.org/one.git'
    }
}
