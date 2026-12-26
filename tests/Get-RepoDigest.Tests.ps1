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

    It 'asks for several projects at once, and keeps their order and the console encoding' {
        $env:RFS_TEST_TOGETHER = 4
        $before = [Console]::OutputEncoding.WebName
        $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
        $warnings | Should -BeNullOrEmpty
        [Console]::OutputEncoding.WebName | Should -Be $before
        $digest = [IO.File]::ReadAllText($out)
        $digest | Should -Match '(?s)### test-owner/alpha-tool.*- Top level: src/, README.md.*Caf\u00e9.*### test-owner/no-readme.*_No README found._'
        @(Get-Content -LiteralPath $log | Where-Object { $_ -like 'api *' }).Count | Should -Be 4
    }

    Context '-GitHub with more projects than it asks for at once' {
        BeforeAll {
            function Read-Report {
                # One line per project: its name, its file list, and its README or what the report says instead.
                [IO.File]::ReadAllText($out) -split '(?m)^(?=### )' | Select-Object -Skip 1 | ForEach-Object {
                    $name = [regex]::Match($_, '^### test-owner/(.*)').Groups[1].Value
                    $files = [regex]::Match($_, '(?m)^- Top level: (.*)$').Groups[1].Value
                    $readme = [regex]::Match($_, '(?m)^(?:# .*|_.*_)$').Value
                    "$name | $files | $readme"
                }
            }
            function New-GhProgram {
                # Unlike the stub, which hands over text, a program writes bytes. These print the files of the projects,
                # and a note on stderr, which is no failure.
                if ($env:OS -eq 'Windows_NT') {
                    [IO.File]::WriteAllText((Join-Path $projects 'gh.cmd'), (@(
                                '@echo off'
                                'if "%~1"=="repo" type "%~dp0repos.json"'
                                'if not "%~1"=="api" exit /b 0'
                                'echo a note 1>&2'
                                'for /f "tokens=3,4 delims=/" %%a in ("%~2") do if "%%b"=="readme" (type "%~dp0%%a\readme.md") else type "%~dp0%%a\contents.json"'
                                'exit /b 0'
                            ) -join "`r`n"))
                } else {
                    $program = Join-Path $projects 'gh'
                    [IO.File]::WriteAllText($program, (@(
                                '#!/bin/sh'
                                'here=$(dirname "$0")'
                                '[ "$1" != api ] || echo "a note" >&2'
                                'case "$1 $2" in'
                                '    "repo list") cat "$here/repos.json" ;;'
                                '    api*/readme) cat "$here/${2#repos/*/}.md" ;;'
                                '    api*/contents) cat "$here/${2#repos/*/}.json" ;;'
                                'esac'
                            ) -join "`n"))
                    chmod +x $program
                }
            }
            function Get-AnswerCount {
                $mutex = [Threading.Mutex]::new($false, 'rfs-test-gh-log')
                [void]$mutex.WaitOne()
                try { @(Get-GhCalls $log | Where-Object { $_ -like 'answer api *' }).Count } finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
            }
        }
        BeforeEach {
            # Every project has a file list and a README of its own. gh lists them in another order than the report,
            # which begins with the latest push.
            $names = 'alpha', 'bravo', 'charlie', 'delta', 'echo', 'foxtrot'
            $accents = "Caf$([char]0xe9) $([char]0x2014) $([char]0x65e5)$([char]0x672c)"
            $projects = Join-Path $TestDrive "projects-$([guid]::NewGuid())"
            $list = foreach ($i in 3, 0, 5, 1, 4, 2) {
                $name = $names[$i]
                New-Item -ItemType Directory -Path (Join-Path $projects $name) -Force | Out-Null
                $files = @{ name = "$name-src"; type = 'dir' }, @{ name = "$name.txt"; type = 'file' }
                [IO.File]::WriteAllText((Join-Path $projects "$name/contents.json"), (ConvertTo-Json -InputObject $files))
                [IO.File]::WriteAllText((Join-Path $projects "$name/readme.md"), "# $name $accents`n")
                @{
                    name = $name; nameWithOwner = "test-owner/$name"; description = ''; url = "https://github.com/test-owner/$name"
                    isPrivate = $false; isFork = $false; isArchived = $false; primaryLanguage = $null
                    pushedAt = "2026-10-0$(9 - $i)T12:00:00Z"; stargazerCount = 0; repositoryTopics = $null
                }
            }
            [IO.File]::WriteAllText((Join-Path $projects 'repos.json'), (ConvertTo-Json -InputObject @($list)))
            $env:RFS_TEST_FIXTURES = $projects
            $expected = $names | ForEach-Object { "$_ | $_-src/, $_.txt | # $_ $accents" }
        }

        It 'keeps their order, gives each its own files and README, and makes eight calls at once' {
            $env:RFS_TEST_TOGETHER = 8
            $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
            $warnings | Should -BeNullOrEmpty
            Read-Report | Should -Be $expected
            $running = 0
            $most = 0
            $made = 0
            foreach ($entry in Get-GhCalls $log) {
                if ($entry -like 'api *') { $running++; $made++ } elseif ($entry -like 'answer api *') { $running-- }
                $most = [math]::Max($most, $running)
            }
            $made | Should -Be 12
            $most | Should -Be 8
        }

        It 'names a failed call at its own project only' {
            $refused = 'gh: Resource not accessible by personal access token (HTTP 403)'
            [IO.File]::WriteAllText((Join-Path $projects 'bravo/readme.error'), $refused)
            [IO.File]::WriteAllText((Join-Path $projects 'delta/contents.error'), $refused)
            [IO.File]::WriteAllText((Join-Path $projects 'echo/readme.error'), 'gh: Not Found (HTTP 404)')
            $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
            $expected[1] = "bravo | bravo-src/, bravo.txt | _README not fetched: $($refused)_"
            $expected[3] = "delta | (couldn't fetch: $refused) | # delta $accents"
            $expected[4] = 'echo | echo-src/, echo.txt | _No README found._'
            Read-Report | Should -Be $expected
            $warnings | ForEach-Object { "$_" } | Should -Be @(
                "[!] test-owner/bravo: couldn't fetch its README: $refused"
                "[!] test-owner/delta: couldn't list its files: $refused"
                "[!] 2 GitHub call(s) failed. The digest marks what couldn't be fetched."
            )
        }

        It 'reads the UTF-8 text of a real program during parallel calls, whatever the console uses' {
            New-GhProgram
            $env:PATH = $projects + [IO.Path]::PathSeparator + $env:PATH
            (Get-Command gh).CommandType | Should -Be 'Application'
            $before = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = [Text.Encoding]::ASCII
                $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
                $after = [Console]::OutputEncoding.WebName
            } finally {
                [Console]::OutputEncoding = $before
            }
            $after | Should -Be 'us-ascii'
            $warnings | Should -BeNullOrEmpty
            Read-Report | Should -Be $expected
        }

        It 'uses the gh of a relative folder in PATH for every call when that is <Kind>' -ForEach @(@{ Kind = 'a script' }, @{ Kind = 'a program' }) {
            if ($Kind -eq 'a program') { New-GhProgram } else {
                $stub = Join-Path (Join-Path $PSScriptRoot 'stub') 'gh.ps1'
                [IO.File]::WriteAllText((Join-Path $projects 'gh.ps1'), "& '$($stub.Replace("'", "''"))' @args; exit `$LASTEXITCODE")
            }
            $other = Join-Path $TestDrive 'another gh'
            New-Item -ItemType Directory -Path $other -Force | Out-Null
            Set-Content -Path (Join-Path $other 'gh.ps1') -Value "Write-Error 'the wrong gh'; exit 1"
            $relative = Join-Path '.' (Split-Path $projects -Leaf)
            $env:PATH = $relative, $other, $env:PATH -join [IO.Path]::PathSeparator
            Push-Location -LiteralPath $TestDrive
            try { $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null } finally { Pop-Location }
            $warnings | Should -BeNullOrEmpty
            Read-Report | Should -Be $expected
        }

        It 'gives the reason when gh cannot run any more after the list' {
            # Still found, but no longer a script that PowerShell can read.
            $program = Join-Path $projects 'gh.ps1'
            $stub = (Join-Path (Join-Path $PSScriptRoot 'stub') 'gh.ps1').Replace("'", "''")
            [IO.File]::WriteAllText($program, "if (`$args[0] -eq 'repo') { [IO.File]::WriteAllText(`$PSCommandPath, '{') }; & '$stub' @args; exit `$LASTEXITCODE")
            $env:PATH = $projects + [IO.Path]::PathSeparator + $env:PATH
            (Get-Command gh).Source | Should -Be $program
            $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
            $warnings.Count | Should -Be 13
            $warnings | Select-Object -First 12 | Should -BeLike "*: *$program*"
            @(Read-Report) | Should -BeLike "* | (couldn't fetch: *$program*) | _README not fetched: *$program*_"
        }

        It 'puts the console back after an error while other calls are running' {
            $env:RFS_TEST_TOGETHER = 8
            [IO.File]::WriteAllText((Join-Path $projects 'alpha/contents.json'), 'not JSON')
            foreach ($name in 'bravo', 'charlie', 'delta') { [IO.File]::WriteAllText((Join-Path $projects "$name/wait"), '40') }
            $before = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = [Text.Encoding]::ASCII
                { & $script -GitHub -OutFile $out 6>$null } | Should -Throw '*JSON*'
                $after = [Console]::OutputEncoding.WebName
            } finally {
                [Console]::OutputEncoding = $before
            }
            $after | Should -Be 'us-ascii'
        }

        It 'puts the console back when it is stopped, and does not wait for the calls that are running' {
            $env:RFS_TEST_TOGETHER = 8
            foreach ($name in $names) { [IO.File]::WriteAllText((Join-Path $projects "$name/wait"), '40') }
            $run = [powershell]::Create()
            [void]$run.AddScript('param($Path, $OutFile) & $Path -GitHub -OutFile $OutFile').AddArgument($script).AddArgument($out)
            $before = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = [Text.Encoding]::ASCII
                [void]$run.BeginInvoke()
                for ($try = 0; ($running = Get-AnswerCount) -lt 8 -and $try -lt 300; $try++) { Start-Sleep -Milliseconds 100 }
                $watch = [Diagnostics.Stopwatch]::StartNew()
                $run.Stop()
                $seconds = $watch.Elapsed.TotalSeconds
                $after = [Console]::OutputEncoding.WebName
            } finally {
                $run.Dispose()
                [Console]::OutputEncoding = $before
            }
            $running | Should -Be 8
            $after | Should -Be 'us-ascii'
            $seconds | Should -BeLessThan 20
        }

        It 'leaves no call behind when it stops early' {
            [IO.File]::WriteAllText((Join-Path $projects 'alpha/contents.json'), 'not JSON')
            # Every time the script looks at its queue, this notes the calls in it.
            $seen = [System.Collections.Generic.HashSet[object]]::new()
            $breakpoint = Set-PSBreakpoint -Script $script -Variable calls -Mode Read -Action {
                foreach ($call in $calls) { [void]$seen.Add($call.Shell) }
            }
            try {
                { & $script -GitHub -OutFile $out 6>$null } | Should -Throw '*JSON*'
            } finally {
                Remove-PSBreakpoint -Breakpoint $breakpoint
            }
            $seen.Count | Should -BeGreaterThan 6
            $kept = @($seen | Where-Object {
                    try { [void]$_.AddScript('1'); $true } catch { $_.Exception.InnerException -isnot [ObjectDisposedException] }
                })
            $kept.Count | Should -Be 0
        }
    }

    Context 'the stand-in for gh, with several calls at once' {
        It 'reads its log only while no other call writes to it' {
            $env:RFS_TEST_TOGETHER = 2
            $other = [powershell]::Create()
            [void]$other.AddScript({
                    param($Path)
                    $mutex = [Threading.Mutex]::new($false, 'rfs-test-gh-log')
                    # At least 20 rounds, and the last one only when gh has written its line.
                    for ($round = 1; $round -gt 0; $round++) {
                        [void]$mutex.WaitOne()
                        try {
                            $last = $round -eq 400 -or ($round -ge 20 -and [IO.File]::ReadAllText($Path) -match 'alpha-tool')
                            $file = [IO.File]::Open($Path, 'OpenOrCreate', 'ReadWrite', 'None')
                            try { Start-Sleep -Milliseconds 100 } finally { $file.Dispose() }
                            if ($last) { [IO.File]::AppendAllText($Path, "api the other call`n"); break }
                        } finally { $mutex.ReleaseMutex() }
                        Start-Sleep -Milliseconds 10
                    }
                    $mutex.Dispose()
                }).AddArgument($log)
            $writer = $other.BeginInvoke()
            try {
                $answer = gh api repos/test-owner/alpha-tool/contents 2>&1
                $code = $LASTEXITCODE
            } finally {
                $other.EndInvoke($writer)
                $other.Dispose()
            }
            "$answer" | Should -Match 'README\.md'
            $code | Should -Be 0
            @(Get-GhCalls $log)[-2, -1] | Should -Be 'api the other call', 'answer api repos/test-owner/alpha-tool/contents'
        }

        It 'fails a call that cannot read its log' {
            $env:RFS_TEST_TOGETHER = 1
            $env:RFS_TEST_GH_LOG = Join-Path $TestDrive 'no such folder/gh.log'
            $answer = gh api repos/test-owner/alpha-tool/contents 2>&1
            $LASTEXITCODE | Should -Be 1
            "$answer" | Should -Match 'could not wait for the other calls'
        }
    }

    It 'makes every call with the gh of your session when that is <Kind>' -ForEach @(
        @{ Kind = 'an alias' }, @{ Kind = 'a function' }, @{ Kind = 'an alias of a function' }
        @{ Kind = 'a function that reads your variables' }
    ) {
        $stub = Join-Path (Join-Path $PSScriptRoot 'stub') 'gh.ps1'
        $other = Join-Path $TestDrive 'another gh'
        New-Item -ItemType Directory -Path $other -Force | Out-Null
        Set-Content -Path (Join-Path $other 'gh.ps1') -Value "Write-Error 'the wrong gh'; exit 1"
        $env:PATH = $other + [IO.Path]::PathSeparator + $env:PATH
        try {
            if ($Kind -eq 'an alias') {
                Set-Alias -Name gh -Value $stub -Scope Global
            } elseif ($Kind -eq 'a function that reads your variables') {
                $gh = $pool = $api = $stub
                Set-Item function:global:gh {
                    if ($gh -ne $stub -or $pool -ne $stub -or $api -ne $stub) { throw 'The script hides a variable.' }
                    & $gh @args
                }
            } else {
                $name = if ($Kind -eq 'a function') { 'gh' } else { 'Invoke-OwnGh' }
                Set-Item "function:global:$name" { & $stub @args }.GetNewClosure()
                if ($name -ne 'gh') { Set-Alias -Name gh -Value $name -Scope Global }
            }
            $warnings = & $script -GitHub -OutFile $out 3>&1 6>$null
        } finally {
            Remove-Item alias:gh, function:gh, function:Invoke-OwnGh -Force -ErrorAction SilentlyContinue
        }
        $warnings | Should -BeNullOrEmpty
        @(Get-GhCalls $log | Where-Object { $_ -like 'api *' }).Count | Should -Be 4
        [IO.File]::ReadAllText($out) | Should -Match '(?s)### test-owner/alpha-tool.*- Top level: src/, README.md.*Caf\u00e9'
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

    Context 'a project that names a network path' -Skip:($env:OS -ne 'Windows_NT' -or -not (Get-Command git -ErrorAction SilentlyContinue)) {
        # The network path is this PC's own drive share, and Windows counts the files opened on it.
        # Each control runs plain Git first, to prove that it goes there.
        BeforeAll {
            function Invoke-TestGit {
                $ErrorActionPreference = 'Continue'
                git -c user.name=Test -c user.email=test@example.invalid @args 2>$null
            }
            function New-TestRepo ([string] $Path) {
                New-Item -ItemType Directory -Path $Path -Force | Out-Null
                Invoke-TestGit init -q -b main $Path
                Invoke-TestGit -C $Path config core.autocrlf false
                [IO.File]::WriteAllText("$Path/a.txt", "one`n")
                Invoke-TestGit -C $Path add .
                Invoke-TestGit -C $Path commit -q -m 'First'
            }
            function Set-TestFile ([string] $Path, [string] $Text) {
                New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
                [IO.File]::WriteAllText($Path, $Text)
            }
            function Add-Submodule ([string] $Path, [string] $Name) {
                $commit = Invoke-TestGit -C "$Path/$Name" rev-parse HEAD
                Invoke-TestGit -C $Path update-index --add --cacheinfo "160000,$commit,$Name"
                Invoke-TestGit -C $Path commit -q -m 'Add a submodule'
            }
            function Add-IndexName ([string] $Path, [string] $Name) {
                # Git refuses to add such a name, so it takes the place of one as long. Git doesn't check the index's own checksum.
                $plain = 'n' * $Name.Length
                Invoke-TestGit -C $Path update-index --add --cacheinfo "100644,$(Invoke-TestGit -C $Path rev-parse HEAD:a.txt),$plain"
                $latin = [Text.Encoding]::GetEncoding('iso-8859-1')
                $index = $latin.GetString([IO.File]::ReadAllBytes("$Path/.git/index"))
                [IO.File]::WriteAllBytes("$Path/.git/index", $latin.GetBytes($index.Replace($plain, $Name)))
            }
            function Remove-TestObject ([string] $Path) {
                # The project's own objects are gone, so Git has to look where alternates points.
                Get-ChildItem -LiteralPath "$Path/.git/objects" -Directory | Where-Object Name -Match '^..$' | Remove-Item -Recurse -Force
            }
            function Get-ShareOpen {
                [long](Get-CimInstance Win32_PerfRawData_Counters_SMBServerShares -ErrorAction Stop | Where-Object Name -Like "*\$drive`$").TotalFileOpenCount
            }
            $farPath = Join-Path $TestDrive 'far'
            New-TestRepo $farPath
            [IO.File]::WriteAllText("$farPath/more.config", "[user]`n`tnickname = x`n")
            $drive = $farPath.Substring(0, 1)
            $far = "//127.0.0.1/$drive`$" + $farPath.Substring(2).Replace('\', '/')
            $reachable = try { $null = Get-ShareOpen; [IO.Directory]::Exists($far) } catch { $false }
        }

        It 'does not open it for <Name>' -ForEach @(
            @{ Name = 'a quoted alternates entry over two lines'; Details = 'none'; Setup = {
                    Remove-TestObject $p
                    Set-TestFile "$p/.git/objects/info/alternates" "`"x`n`" $far/.git/objects`n"
                }
            }
            @{ Name = 'text after a quoted alternates entry'; Details = 'none'; Setup = {
                    Remove-TestObject $p
                    Set-TestFile "$p/.git/objects/info/alternates" "`"x`"y$far/.git/objects`n"
                }
            }
            @{ Name = 'a relative alternates entry behind a junction'; Details = 'none'; Setup = {
                    Remove-TestObject $p
                    Remove-Item -LiteralPath "$p/.git/objects" -Recurse -Force
                    Set-TestFile "$p/one/two/three/objects/info/alternates" "../../holder`n"
                    Set-TestFile "$p/one/two/holder/info/alternates" "$far/.git/objects`n"
                    New-Item -ItemType Junction -Path "$p/.git/objects" -Target (Join-Path $p 'one\two\three\objects') | Out-Null
                }
            }
            @{ Name = 'a name in the index'; Details = 'unknown'; Setup = { Add-IndexName $p "$far/a.txt" } }
            @{ Name = 'a name in the index, with backslashes'; Details = 'unknown'; Setup = { Add-IndexName $p "$far/a.txt".Replace('/', '\') } }
            @{ Name = 'a repository inside a Git folder written in capitals'; Details = '0'; Setup = {
                    New-TestRepo "$p/.git/!a"
                    Set-TestFile "$p/.git/!a/.git/commondir" "$far/.git`n"
                    Invoke-TestGit -C $p config core.ignorecase false
                    Rename-Item -LiteralPath "$p/.git" '.G' -Force
                    Rename-Item -LiteralPath "$p/.G" '.GIT' -Force
                }
            }
            @{ Name = 'a repository inside a .GIT folder in a tracked folder'; Details = '0'; Setup = {
                    Set-TestFile "$p/sub/b.txt" "two`n"
                    Invoke-TestGit -C $p add .
                    Invoke-TestGit -C $p commit -q -m 'Second'
                    New-TestRepo "$p/sub/.GIT/!a"
                    Set-TestFile "$p/sub/.GIT/!a/.git/commondir" "$far/.git`n"
                    Invoke-TestGit -C $p config core.ignorecase false
                }
            }
            @{ Name = 'the .git file of a submodule'; Details = '0'; Setup = {
                    New-TestRepo "$p/inner"
                    Add-Submodule $p inner
                    Remove-Item -LiteralPath "$p/inner/.git" -Recurse -Force
                    Set-TestFile "$p/inner/.git" "gitdir: $far/.git`n"
                }
            }
            @{ Name = 'the commondir of a submodule'; Details = '0'; Setup = {
                    New-TestRepo "$p/inner"
                    Add-Submodule $p inner
                    Set-TestFile "$p/inner/.git/commondir" "$far/.git`n"
                }
            }
            @{ Name = 'a submodule in an ignored folder'; Details = '0'; Setup = {
                    New-TestRepo "$p/inner"
                    Add-Submodule $p inner
                    Set-TestFile "$p/.git/info/exclude" "inner`n"
                    Set-TestFile "$p/inner/.git/commondir" "$far/.git`n"
                }
            }
            @{ Name = 'the settings of a submodule'; Details = '0'; OldGitOnly = $true; Setup = {
                    New-TestRepo "$p/inner"
                    Add-Submodule $p inner
                    Invoke-TestGit config --file "$p/inner/.git/config" include.path "$far/more.config"
                }
            }
            @{ Name = 'a repository in a subfolder'; Details = '1'; Setup = {
                    New-TestRepo "$p/x/y/inner"
                    Set-TestFile "$p/x/y/inner/.git/commondir" "$far/.git`n"
                }
            }
            @{ Name = 'a repository in a subfolder whose .git file leads to another folder'; Details = '1'; Setup = {
                    New-TestRepo "$p/inner"
                    Move-Item -LiteralPath "$p/inner/.git" "$p/.git/hop"
                    Set-TestFile "$p/inner/.git" "gitdir: ../.git/hop`n"
                    Set-TestFile "$p/.git/hop/commondir" "$far/.git`n"
                }
            }
            @{ Name = 'a repository behind a junction'; Details = '1'; Setup = {
                    New-TestRepo "$aside/inner"
                    Set-TestFile "$aside/inner/.git/commondir" "$far/.git`n"
                    New-Item -ItemType Junction -Path "$p/link" -Target $aside | Out-Null
                }
            }
            @{ Name = 'a tracked file that became a repository'; Details = 'unknown'; Setup = {
                    Invoke-TestGit -C $p rm -q --cached a.txt
                    Add-IndexName $p thing
                    New-TestRepo "$p/thing"
                    Set-TestFile "$p/thing/.git/commondir" "$far/.git`n"
                }
            }
            @{ Name = 'an ignored repository that the index names in capitals'; Details = 'unknown'; Setup = {
                    Add-IndexName $p THING
                    New-TestRepo "$p/thing"
                    Set-TestFile "$p/.git/info/exclude" "thing`n"
                    Set-TestFile "$p/thing/.git/commondir" "$far/.git`n"
                }
            }
            @{ Name = 'an ignored repository that the index names by a detour'; Details = 'unknown'; Setup = {
                    Add-IndexName $p 'x/../thing'
                    New-TestRepo "$p/thing"
                    Set-TestFile "$p/.git/info/exclude" "thing`n"
                    Set-TestFile "$p/thing/.git/commondir" "$far/.git`n"
                }
            }
        ) {
            if (-not $reachable) { Set-ItResult -Skipped -Because "the share $drive`$ of this PC cannot be opened or counted"; return }
            $root = Join-Path $TestDrive "net $([guid]::NewGuid())"
            $aside = "$root-aside"
            $p = Join-Path $root 'project'
            New-TestRepo $p
            . $Setup

            $before = Get-ShareOpen
            Invoke-TestGit -C $p status --porcelain --ignore-submodules=all | Out-Null
            Invoke-TestGit -C $p log -1 | Out-Null
            $opened = (Get-ShareOpen) - $before
            # Newer versions of Git leave the settings of a submodule alone. The digest is checked either way.
            if ($opened -or -not $_.ContainsKey('OldGitOnly')) { $opened | Should -BeGreaterThan 0 -Because 'plain git has to open the share' }

            # Something else on the PC may use the share at the same time, but not three times in a row.
            foreach ($try in 1..3) {
                $before = Get-ShareOpen
                & $script -LocalRoot $root -OutFile $out 6>$null
                $opened = (Get-ShareOpen) - $before
                if (-not $opened) { break }
            }
            $opened | Should -Be 0 -Because 'the digest must not go where a project points'
            $digest = [IO.File]::ReadAllText($out)
            $digest | Should -Match '### project'
            if ($Details -eq 'none') { $digest | Should -Not -Match '- Branch:'; $digest | Should -Match '- Git: not read' }
            else { $digest | Should -Match "- Branch: main \| Commits: \d \| Uncommitted changes: $Details" }
        }

        It 'reads no Git details through a junction at <Name>' -ForEach @(@{ Name = '.git' }, @{ Name = '.git/refs' }, @{ Name = '.git/objects/pack' }) {
            $root = Join-Path $TestDrive "links $([guid]::NewGuid())"
            $p = Join-Path $root 'project'
            New-TestRepo $p
            Move-Item -LiteralPath "$p/$Name" "$root-real"
            New-Item -ItemType Junction -Path "$p/$Name" -Target "$root-real" | Out-Null
            & $script -LocalRoot $root -OutFile $out 6>$null
            [IO.File]::ReadAllText($out) | Should -Not -Match '- Branch:'
        }

        It 'reads a project below a junction of your own' {
            $real = Join-Path $TestDrive 'moved-projects'
            New-TestRepo "$real/project"
            [IO.File]::WriteAllText("$real/project/new.txt", "x`n")
            New-Item -ItemType Junction -Path (Join-Path $TestDrive 'my-projects') -Target $real | Out-Null
            & $script -LocalRoot (Join-Path $TestDrive 'my-projects') -OutFile $out 6>$null
            [IO.File]::ReadAllText($out) | Should -Match '- Branch: main \| Commits: 1 \| Uncommitted changes: 1'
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
            @{ Name = 'a submodule with changes and an empty one'; Setup = {
                    param($p)
                    foreach ($f in 'inner', 'other') { Invoke-TestGit clone -q $p "$p/$f"; Invoke-TestGit -C $p update-index --add --cacheinfo "160000,$(Invoke-TestGit -C $p rev-parse HEAD),$f" }
                    Invoke-TestGit -C $p commit -q --amend --no-edit
                    Remove-Item -LiteralPath "$p/other" -Recurse -Force
                    New-Item -ItemType Directory -Path "$p/other" | Out-Null
                    [IO.File]::WriteAllText("$p/new.txt", "x`n")
                }
            }
            @{ Name = 'a merge conflict in a submodule'; Setup = {
                    param($p)
                    $commits = @(Invoke-TestGit -C $p rev-list HEAD)
                    foreach ($i in 0, 1) {
                        Invoke-TestGit -C $p checkout -q -b "side$i" main
                        Invoke-TestGit -C $p update-index --add --cacheinfo "160000,$($commits[$i]),inner"
                        Invoke-TestGit -C $p commit -q -m "Side $i"
                    }
                    Invoke-TestGit -C $p merge -q side0 | Out-Null
                    Invoke-TestGit -C $p reset -q --soft side1
                    # Commits must stay at 2, so the branches end where they began.
                    Invoke-TestGit -C $p update-ref HEAD main
                }
            }
            @{ Name = 'copies of repositories in new, tracked and ignored folders'; Setup = {
                    param($p)
                    New-Item -ItemType Directory -Path "$p/tracked/deep" -Force | Out-Null
                    [IO.File]::WriteAllText("$p/tracked/deep/t.txt", "x`n")
                    [IO.File]::WriteAllText("$p/.gitignore", "skip/`n*.log`n")
                    Invoke-TestGit -C $p add .
                    $names = 'plain', 'with space', "caf$([char]0xe9) [x]", 'tracked/deep/inner', 'only/this', 'both/this', 'many/one', 'many/two', 'skip/this', 'far/down/below/this', "m$([char]0xe9)l/this"
                    foreach ($f in $names) { Invoke-TestGit clone -q $p "$p/$f" }
                    foreach ($f in "m$([char]0xe9)l/new.txt", 'both/new.txt', 'tracked/new.txt', 'only/x.log') { [IO.File]::WriteAllText("$p/$f", "x`n") }
                }
            }
            @{ Name = 'a copy of a repository, every new file listed'; Setup = {
                    param($p)
                    Invoke-TestGit -C $p config status.showUntrackedFiles all
                    foreach ($f in 'new/one', 'new/two') { Invoke-TestGit clone -q $p "$p/$f" }
                    foreach ($f in 'new/x.txt', 'new/y.txt') { [IO.File]::WriteAllText("$p/$f", "x`n") }
                }
            }
            @{ Name = 'a copy of a repository, no new files listed'; Setup = {
                    param($p)
                    Invoke-TestGit -C $p config status.showUntrackedFiles no
                    Invoke-TestGit clone -q $p "$p/new"
                    [IO.File]::WriteAllText("$p/a.txt", "changed`n")
                }
            }
            @{ Name = 'a worktree inside the project'; Setup = {
                    param($p)
                    Invoke-TestGit -C $p worktree add -q -b side "$p/trees/side"
                    [IO.File]::WriteAllText("$p/trees/side/a.txt", "changed`n")
                }
            }
            @{ Name = 'a tracked file replaced by a folder'; Setup = {
                    param($p)
                    Remove-Item -LiteralPath "$p/a.txt"
                    New-Item -ItemType Directory -Path "$p/a.txt" | Out-Null
                    [IO.File]::WriteAllText("$p/a.txt/new.txt", "x`n")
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
