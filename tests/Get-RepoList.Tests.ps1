BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script = Join-Path $RepoRoot 'Get-RepoList.ps1'
}

Describe 'Get-RepoList' {
    BeforeEach {
        $log = Join-Path $TestDrive "gh-$([guid]::NewGuid()).log"
        Enter-StubGh -LogPath $log
    }
    AfterEach { Exit-StubGh }

    It 'emits one object per repo, sorted by name, with flags shaped' {
        $rows = @(& $script -Format Object)
        $rows.Count | Should -Be 4
        $rows.Name | Should -Be @('alpha-tool', 'forked-lib', 'no-readme', 'old-archive')
        $alpha = $rows | Where-Object Name -eq 'alpha-tool'
        $alpha.Visibility | Should -Be 'public'
        $alpha.Language | Should -Be 'PowerShell'
        $alpha.Pushed | Should -Be '2026-10-01'
        ($rows | Where-Object Name -eq 'no-readme').Pushed | Should -Be ''
        ($rows | Where-Object Name -eq 'old-archive').Archived | Should -BeTrue
    }

    It 'lists your own account when -Owner is left out' {
        & $script -Format Object | Out-Null
        Get-GhCalls $log | Where-Object { $_ -like 'repo list*' } | Should -BeLike 'repo list --limit 1000 --json *'
    }

    It 'passes -Owner and -Limit through to gh' {
        & $script -Owner some-org -Limit 5 -Format Object | Out-Null
        Get-GhCalls $log | Where-Object { $_ -like 'repo list*' } | Should -BeLike 'repo list some-org --limit 5 --json *'
    }

    It 'drops forks with -ExcludeForks' {
        $rows = @(& $script -Format Object -ExcludeForks)
        $rows.Name | Should -Not -Contain 'forked-lib'
        Get-GhCalls $log | Where-Object { $_ -like 'repo list*' } | Should -Match '--source'
    }

    It 'writes a Markdown table with pipes and newlines escaped' {
        $md = & $script -Format Markdown
        $md | Should -Match '^# Repos: current user \(4\)'
        $md | Should -Match '\| \[alpha-tool\]\(https://github.com/test-owner/alpha-tool\) \| Pipes \\\| and newlines, caf. \| public \|'
        $md | Should -Match 'private, template, empty'
    }

    It 'keeps JSON an array even for one repo' {
        $one = Join-Path $TestDrive 'one'
        New-Item -ItemType Directory $one | Out-Null
        $all = Get-Content -Raw (Join-Path $env:RFS_TEST_FIXTURES 'repos.json') | ConvertFrom-Json
        ConvertTo-Json -InputObject @($all[0]) -Depth 5 | Set-Content (Join-Path $one 'repos.json')
        $env:RFS_TEST_FIXTURES = $one
        $json = & $script -Format Json
        $json.TrimStart() | Should -BeLike '`[*'
    }

    It 'keeps CSV headers first even when warnings are captured' {
        $output = @(& $script -Format Csv 3>&1)
        $output.Count | Should -Be 1
        $output[0] | Should -Match '^"Name","Description","Visibility"'
        ($output[0] | ConvertFrom-Csv).Count | Should -Be 4
    }

    It 'keeps redirected <_> output free of terminal styles' -ForEach 'Csv', 'Object' {
        $shell = (Get-Process -Id $PID).Path
        $env:NO_COLOR = $null
        $output = & $shell -NoLogo -NoProfile -NonInteractive -File $script -Format $_
        $LASTEXITCODE | Should -Be 0
        ($output -join ' ') | Should -Not -Match '\x1b'
        if ($_ -eq 'Csv') { $output[0] | Should -Match '^"Name","Description"' }
        Get-GhCalls $log | Where-Object { $_ -like 'repo list*' } | Should -Not -BeNullOrEmpty
    }

    It 'writes CSV to -OutFile as UTF-8 without a BOM' {
        $out = Join-Path $TestDrive 'repos.csv'
        & $script -Format Csv -OutFile $out
        $bytes = [IO.File]::ReadAllBytes($out)
        $bytes[0] | Should -Not -Be 0xEF
        (Import-Csv $out).Count | Should -Be 4
        [IO.File]::ReadAllText($out) | Should -Match 'caf\u00e9'
    }

    It 'writes a relative -OutFile into the projects folder' {
        & $script -Format Markdown -OutFile repos.md 6>$null
        Test-Path (Join-Path $env:RFS_PROJECTS 'repos.md') | Should -BeTrue
    }

    It 'prints a table by default' {
        $text = & $script
        $text | Should -Match 'alpha-tool'
        $text | Should -Match 'private, archived'
    }

    It 'throws with gh''s own message when the list call fails' {
        $env:RFS_TEST_FAIL = 'list'
        { & $script -Format Object } | Should -Throw '*HTTP 404*'
    }

    It 'throws a plain message when gh is logged out' {
        $env:RFS_TEST_AUTH = 'fail'
        { & $script -Format Object } | Should -Throw '*gh auth login*'
    }

    It 'emits valid empty exports rather than leaving stale reports' {
        $empty = Join-Path $TestDrive 'empty'
        New-Item -ItemType Directory -Path $empty -Force | Out-Null
        Set-Content (Join-Path $empty 'repos.json') '[]'
        $env:RFS_TEST_FIXTURES = $empty
        & $script -Json | Should -BeExactly '[]'
        & $script -Format Csv | Should -Match '^"Name","Description".*"Url"$'
        @(& $script -Format Object).Count | Should -Be 0
        $path = Join-Path $TestDrive 'stale.json'
        Set-Content -LiteralPath $path -Value 'stale'
        & $script -Json -OutFile $path 6>$null
        [IO.File]::ReadAllText($path) | Should -BeExactly '[]'
    }

    It 'recognizes the JSON shortcut and rejects conflicting formats before contacting GitHub' {
        { & $script -Format Csv -Json } | Should -Throw '*Choose either*'
        { & $script -Owner 'my-org/name' } | Should -Throw '*GitHub user*'
        Get-GhCalls $log | Should -BeNullOrEmpty
        & $script -Json | Should -BeExactly (& $script -Format Json)
    }

    It 'does not color a table saved to disk' {
        $file = Join-Path $TestDrive 'table.txt'
        & $script -OutFile $file 6>$null
        $text = [IO.File]::ReadAllText($file)
        $text | Should -Not -Match ([char]27)
        $text | Should -Match 'alpha-tool'
    }
}
