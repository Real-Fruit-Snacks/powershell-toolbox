BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script = Join-Path $RepoRoot 'Invoke-RepoReview.ps1'

    # Answers fed to Read-Host, in order. Running out fails the test instead of hanging.
    function Set-Answers ([string[]] $Answers) {
        $global:RfsTestAnswers = [System.Collections.Generic.Queue[string]]::new()
        foreach ($a in $Answers) { $global:RfsTestAnswers.Enqueue($a) }
    }
    function Invoke-Review {
        param([hashtable] $Params = @{})
        $output = & $script -LogPath $reviewLog @Params 6>&1 3>&1 | ForEach-Object { "$_" }
        [pscustomobject]@{
            Text  = $output -join "`n"
            Log   = @(if (Test-Path $reviewLog) { Get-Content $reviewLog })
            Calls = @(Get-GhCalls $ghLog)
        }
    }
}

Describe 'Invoke-RepoReview' {
    BeforeEach {
        $ghLog = Join-Path $TestDrive "gh-$([guid]::NewGuid()).log"
        $reviewLog = Join-Path $TestDrive "review-$([guid]::NewGuid()).log"
        Enter-StubGh -LogPath $ghLog
        Mock Read-Host {
            if ($global:RfsTestAnswers.Count -eq 0) { throw 'Read-Host called more often than the test expected' }
            $global:RfsTestAnswers.Dequeue()
        }
        Mock Start-Process { }
    }
    AfterEach { Exit-StubGh; Remove-Variable RfsTestAnswers -Scope Global -ErrorAction SilentlyContinue }

    It 'skips forks and archived repos, oldest push first, and logs keeps' {
        Set-Answers 'k', 'K'
        $r = Invoke-Review
        $r.Text | Should -Match 'Repositories  2  /  oldest push first'
        $r.Log[0] | Should -Match 'KEPT\s+test-owner/no-readme'
        $r.Log[1] | Should -Match 'KEPT\s+test-owner/alpha-tool'
        $r.Text | Should -Match '(?s)Done. Kept 2  Failed 0.*Archived 0  Deleted 0'
        $r.Text | Should -Match 'Last push  never'
    }

    It 'deletes only after the exact, case-sensitive name' {
        Set-Answers 'd', 'No-Readme', 'd', 'no-readme', 'k'
        $r = Invoke-Review
        $r.Text | Should -Match "Name did not match. Deletion canceled."
        @($r.Calls | Where-Object { $_ -like 'repo delete*' }) | Should -Be @('repo delete test-owner/no-readme --yes')
        $r.Log[0] | Should -Match 'DELETED\s+test-owner/no-readme'
    }

    It 'archives' {
        Set-Answers 'k', 'a', 'yes'
        $r = Invoke-Review
        $r.Calls | Should -Contain 'repo archive test-owner/alpha-tool --yes'
        $r.Log[1] | Should -Match 'ARCHIVED\s+test-owner/alpha-tool'
    }

    It 'quits without closing the PowerShell session' {
        Set-Answers 'q'
        $r = Invoke-Review
        $r.Text | Should -Match 'Stopped. Kept 0  Failed 0  Remaining 2'
        $r.Log[0] | Should -Match 'QUIT\s+test-owner/no-readme\s+stopped at 1/2'
    }

    It 'changes nothing under -WhatIf' {
        Set-Answers 'd', 'no-readme', 'a'
        $r = Invoke-Review -Params @{ WhatIf = $true }
        $r.Text | Should -Match 'Dry run. Only the local decision log will change.'
        $r.Calls | Where-Object { $_ -match '^repo (delete|archive)' } | Should -BeNullOrEmpty
        @($r.Log | Where-Object { $_ -match 'WHATIF' }).Count | Should -Be 2
        $r.Text | Should -Match 'Preview only  Archive 1  Delete 1'
    }

    It 'counts and logs a failed delete' {
        $env:RFS_TEST_FAIL = 'delete'
        Set-Answers 'd', 'no-readme', 'k'
        $r = Invoke-Review
        $r.Text | Should -Match 'Delete failed'
        $r.Log[0] | Should -Match 'FAILED\s+test-owner/no-readme\s+gh repo delete returned non-zero'
        $r.Text | Should -Match 'Failed 1'
    }

    It 'does not request extra permissions when reviewing' {
        $env:RFS_TEST_SCOPES = "'repo', 'gist'"
        Set-Answers 'q'
        $r = Invoke-Review
        @($r.Calls | Where-Object { $_ -like 'auth status*' }).Count | Should -Be 1
        $r.Calls | Where-Object { $_ -like 'auth refresh*' } | Should -BeNullOrEmpty
    }

    It 'declines a blank archive confirmation and a padded delete name' {
        Set-Answers 'a', '', 'd', ' no-readme ', 'k', 'q'
        $r = Invoke-Review
        $r.Text | Should -Match 'Archive canceled'
        $r.Text | Should -Match 'Deletion canceled'
        $r.Calls | Where-Object { $_ -match '^repo (delete|archive)' } | Should -BeNullOrEmpty
        $r.Log[0] | Should -Match 'KEPT\s+test-owner/no-readme'
    }

    It 'stops before offering actions if the decision log cannot be opened' {
        $reviewLog = $TestDrive
        { Invoke-Review } | Should -Throw '*file for -LogPath*'
        Get-GhCalls $ghLog | Where-Object { $_ -match '^repo (delete|archive)' } | Should -BeNullOrEmpty
    }

    It 'opens the repo in the browser, then asks again' {
        Set-Answers 'o', 'x', 'k', 'k'
        $r = Invoke-Review
        Should -Invoke Start-Process -Times 1 -ParameterFilter { $FilePath -eq 'https://github.com/test-owner/no-readme' }
        $r.Text | Should -Match 'Enter K, O, Q, A or D.'
    }

    It 'sorts by size, largest first' {
        Set-Answers 'q'
        $r = Invoke-Review -Params @{ SortBy = 'size'; IncludeForks = $true; IncludeArchived = $true }
        $r.Text | Should -Match '\[1/4\]\s+test-owner/forked-lib'
        $r.Text | Should -Match '4\.8 GB'
    }

    It 'writes its log to the projects folder by default, even under -WhatIf' {
        Set-Answers 'k', 'k'
        & $script -WhatIf 6>$null 3>$null | Out-Null
        $logs = @(Get-ChildItem -Path $env:RFS_PROJECTS -Filter 'repo-review-*.log')
        $logs.Count | Should -Be 1
        Get-Content $logs[0].FullName | Should -Match 'KEPT'
    }

    It 'says so and stops when nothing matches' {
        $empty = Join-Path $TestDrive 'empty'
        New-Item -ItemType Directory $empty -Force | Out-Null
        Set-Content (Join-Path $empty 'repos.json') '[]'
        $env:RFS_TEST_FIXTURES = $empty
        $r = Invoke-Review
        $r.Text | Should -Match 'No repos matched.'
    }
}
