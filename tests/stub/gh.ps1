# Stand-in for the gh CLI, first on PATH during tests. Never touches GitHub.
#   RFS_TEST_FIXTURES  folder holding repos.json, contents.json, readme.md. A folder in it with a project's name
#                      holds that project's own contents.json and readme.md. contents.error or readme.error there
#                      is what gh says when that call fails, and wait the number of seconds each of its calls takes
#   RFS_TEST_GH_LOG    file that gets one line per call
#   RFS_TEST_AUTH      'fail' makes `gh auth status` exit 1
#   RFS_TEST_SCOPES    scope list printed by `gh auth status`
#   RFS_TEST_FAIL      'list', 'archive' or 'delete' makes that call exit 1;
#                      'api' makes every `gh api` call fail as it does when rate limited
#   RFS_TEST_TOGETHER  a number: `gh api` answers only once this many of its calls have started, and logs
#                      'answer' and its line when it does
$line = $args -join ' '
function Use-Log ([scriptblock] $Do) {
    # The digest makes several calls at once. One at a time may write or read the log.
    $mutex = [Threading.Mutex]::new($false, 'rfs-test-gh-log')
    [void]$mutex.WaitOne()
    try { & $Do } finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
}
if ($env:RFS_TEST_GH_LOG) {
    Use-Log { Add-Content -LiteralPath $env:RFS_TEST_GH_LOG -Value $line -WhatIf:$false }
}
$fixtures = $env:RFS_TEST_FIXTURES
if ($env:RFS_TEST_TOGETHER -and $line -match '^api ') {
    try {
        for ($try = 0; (Use-Log { @([IO.File]::ReadAllLines($env:RFS_TEST_GH_LOG) -like 'api *').Count }) -lt $env:RFS_TEST_TOGETHER; $try++) {
            if ($try -ge 150) { throw 'the other calls did not start' }
            Start-Sleep -Milliseconds 100
        }
        # Time for a call too many to start and be seen in the log.
        Start-Sleep -Milliseconds 300
        Use-Log { Add-Content -LiteralPath $env:RFS_TEST_GH_LOG -Value "answer $line" -WhatIf:$false }
    } catch {
        Write-Error "gh: could not wait for the other calls: $_"
        exit 1
    }
}
if ($env:RFS_TEST_FAIL -eq 'api' -and $line -match '^api ') {
    Write-Error 'gh: API rate limit exceeded for user ID 1. (HTTP 403)'
    exit 1
}
if ($line -match '^api repos/[^/]+/(?<name>[^/]+)/(?<what>contents|readme)') {
    $own = Join-Path $fixtures $Matches.name
    if (Test-Path -LiteralPath $own) {
        $wait = Join-Path $own 'wait'
        if (Test-Path -LiteralPath $wait) { Start-Sleep -Seconds (Get-Content -LiteralPath $wait) }
        $failure = Join-Path $own "$($Matches.what).error"
        if (Test-Path -LiteralPath $failure) { Write-Error (Get-Content -Raw -LiteralPath $failure); exit 1 }
        $file = if ($Matches.what -eq 'readme') { 'readme.md' } else { 'contents.json' }
        Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $own $file)
        exit 0
    }
}

switch -Regex ($line) {
    '^auth status' {
        if ($env:RFS_TEST_AUTH -eq 'fail') { Write-Error 'You are not logged into any GitHub hosts.'; exit 1 }
        $scopes = if ($env:RFS_TEST_SCOPES) { $env:RFS_TEST_SCOPES } else { "'repo', 'delete_repo'" }
        'github.com'
        "  - Token scopes: $scopes"
        exit 0
    }
    '^repo list' {
        if ($env:RFS_TEST_FAIL -eq 'list') { Write-Error 'HTTP 404: Not Found'; exit 1 }
        $repos = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $fixtures 'repos.json') | ConvertFrom-Json
        if ($args -contains '--source') { $repos = @($repos | Where-Object { -not $_.isFork }) }
        ConvertTo-Json -InputObject @($repos) -Depth 5
        exit 0
    }
    '^api repos/[^/]+/(?<name>[^/]+)/contents' {
        # no-readme is an empty repo (isEmpty), and GitHub answers 404 for an empty repo's contents.
        if ($Matches.name -eq 'no-readme') { Write-Error 'gh: This repository is empty. (HTTP 404)'; exit 1 }
        Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $fixtures 'contents.json')
        exit 0
    }
    '^api repos/[^/]+/(?<name>[^/]+)/readme' {
        if ($Matches.name -eq 'no-readme') { Write-Error 'HTTP 404: Not Found'; exit 1 }
        Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $fixtures 'readme.md')
        exit 0
    }
    '^repo (?<verb>archive|delete) ' {
        if ($env:RFS_TEST_FAIL -eq $Matches.verb) { Write-Error 'HTTP 403'; exit 1 }
        exit 0
    }
    default {
        Write-Error "stub gh: unexpected call: $line"
        exit 2
    }
}
