<#
.SYNOPSIS
Save a Markdown report on GitHub repositories or local folders.

.DESCRIPTION
Start with -SummaryOnly for an inventory. A full report can contain private
repositories, absolute paths, commit messages and README text. Review the file
before sharing it. The script never uploads a report.

For GitHub repos (through the gh CLI) it writes a summary table, then per repo
the metadata, topics, top-level file list and README. For local folders it
treats every top-level directory under each root as a project and records git
info (remote, branch, commit count, uncommitted files), manifests, a file-type
count and the README.

A downloaded project can name network paths for Git to open, and that can offer
your Windows sign-in to another server. On Windows such a project is listed
without Git info, or with "unknown" uncommitted changes. Two cases are not covered:
a project that is itself on a network share, and a path on a drive letter that you
connected to a share.

.PARAMETER GitHub
Include GitHub repos. Needs gh, logged in with `gh auth login`.

.PARAMETER Help
Show the full command reference without using GitHub. Also accepts --help.

.PARAMETER Version
Show the version and exit. Also accepts --version.

.PARAMETER Owner
GitHub user or org for -GitHub. Defaults to the account gh is logged in as.

.PARAMETER Local
Include every folder in your projects folder (see RFS_PROJECTS; default
C:\Users\<you>\Projects).

.PARAMETER LocalRoot
Other folders whose top-level subfolders are treated as projects. Combines with -Local.

.PARAMETER OutFile
Where to write the digest. Default: repos-digest.md in your projects folder. A
relative path goes in the projects folder; an absolute path is used as given.

.PARAMETER SummaryOnly
Write the GitHub summary table and local folder names only. Skip README requests,
local file scans, paths, Git history and remotes. Names and descriptions may be private.

.PARAMETER MaxReadmeChars
Cut each README after this many characters. Default 8000.

.PARAMETER IncludeArchived
Include archived GitHub repos. Skipped by default.

.PARAMETER IncludeForks
Include forked GitHub repos. Skipped by default.

.EXAMPLE
.\Get-RepoDigest.ps1 -Local -SummaryOnly
Save a short inventory without reading the files inside each project.

.EXAMPLE
.\Get-RepoDigest.ps1 -GitHub
Your GitHub repos only.

.EXAMPLE
.\Get-RepoDigest.ps1 -Local
Everything in C:\Users\<you>\Projects, written to C:\Users\<you>\Projects\repos-digest.md.

.EXAMPLE
.\Get-RepoDigest.ps1 -GitHub -Owner Real-Fruit-Snacks -Local -OutFile all.md -MaxReadmeChars 12000
GitHub and local together, another owner, bigger README cap, written to Projects\all.md.
#>

#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]   $GitHub,
    [string]   $Owner,
    [switch]   $Local,
    [string[]] $LocalRoot = @(),
    [string]   $OutFile = 'repos-digest.md',
    [ValidateRange(1, 1000000)]
    [int]      $MaxReadmeChars = 8000,
    [switch]   $IncludeArchived,
    [switch]   $IncludeForks,
    [switch]   $SummaryOnly,
    [Alias('-Help')] [switch] $Help,
    [Alias('-Version')] [switch] $Version
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

#region rfs-common -- identical in every script; tests/Common.Tests.ps1 fails if they drift
# Each script is a complete download. Keep status messages off the object pipeline.
function Write-Ink {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)] [AllowEmptyString()] [string] $Text = '',
        [Parameter(Position = 1)] [ValidateSet('text', 'mute', 'steel', 'ember', 'amber', 'mint', 'fault')] [string] $Ink = 'text',
        [switch] $NoNewline
    )
    # Display descriptions on one line. A repository's text is never a terminal command.
    $Text = $Text -replace '[\x00-\x1f\x7f-\x9f]', ' '
    if ($env:NO_COLOR -or $env:TERM -eq 'dumb' -or [Console]::IsOutputRedirected) {
        Write-Host $Text -NoNewline:$NoNewline
        return
    }
    $light = $env:RFS_THEME -in 'dayshift', 'light'
    if ($Host.UI.SupportsVirtualTerminal) {
        $rgb = if ($light) {
            @{ text = '13;16;22'; mute = '82;91;105'; steel = '22;70;105'; ember = '173;61;10'; amber = '136;88;0'; mint = '18;114;71'; fault = '185;28;46' }
        } else {
            @{ text = '244;245;248'; mute = '179;181;192'; steel = '116;184;232'; ember = '255;146;84'; amber = '255;194;71'; mint = '61;220;151'; fault = '255;92;108' }
        }
        $esc = [char]27
        Write-Host "$esc[38;2;$($rgb[$Ink])m$Text$esc[0m" -NoNewline:$NoNewline
    } else {
        $colors = if ($light) {
            @{ text = 'Black'; mute = 'DarkGray'; steel = 'DarkBlue'; ember = 'DarkRed'; amber = 'DarkYellow'; mint = 'DarkGreen'; fault = 'DarkRed' }
        } else {
            @{ text = 'White'; mute = 'Gray'; steel = 'Cyan'; ember = 'DarkYellow'; amber = 'Yellow'; mint = 'Green'; fault = 'Red' }
        }
        Write-Host $Text -ForegroundColor $colors[$Ink] -NoNewline:$NoNewline
    }
}

function Get-DisplayWidth {
    if ([Console]::IsOutputRedirected) { return 100 }
    try {
        $columns = $Host.UI.RawUI.WindowSize.Width
        if ($columns -gt 1) { return [Math]::Min(160, ($columns - 1)) }
    } catch { Write-Verbose 'Using the default line width.' }
    return 80
}

function Write-Notice ([string] $Message) {
    if ($fileRun) { [Console]::Error.WriteLine("[!] $Message") }
    else { Write-Warning "[!] $Message" }
}

function Write-UsageError ([string] $Message) {
    if ($fileRun) {
        [Console]::Error.WriteLine("[x] $Message")
        exit 2
    }
    throw "[x] $Message"
}

function Invoke-Gh {
    # Runs gh and returns Out, Err and ExitCode. Reads gh's output as UTF-8 (Windows
    # PowerShell 5.1 otherwise decodes it with the OEM code page) and stops gh's stderr
    # from turning into a terminating error under $ErrorActionPreference = 'Stop'.
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)] [string[]] $Arguments)
    $savedPreference = $ErrorActionPreference
    # A function from a module or a closure goes by the preference of that module, and by the global one without it.
    $ghCommand = Get-Command gh -ErrorAction Ignore
    if ($ghCommand -is [System.Management.Automation.AliasInfo]) {
        # Asking for the function loads its module. Asking for the alias alone does not.
        $null = Get-Command $ghCommand.Definition -ErrorAction Ignore
        $ghCommand = $ghCommand.ResolvedCommand
    }
    $ghPreferences = @(
        Get-Variable ErrorActionPreference -Scope Global -ErrorAction Ignore
        if ($ghCommand -is [System.Management.Automation.FunctionInfo] -and $ghCommand.ScriptBlock.Module) {
            & $ghCommand.ScriptBlock.Module { Get-Variable ErrorActionPreference -Scope Script -ErrorAction Ignore }
        }
    )
    $savedGhPreferences = @($ghPreferences | ForEach-Object { $_.Value })
    $savedErrors = @($global:Error)
    $savedEncoding = $null
    try {
        $ErrorActionPreference = 'Continue'
        foreach ($ghPreference in $ghPreferences) { $ghPreference.Value = 'Continue' }
        try {
            $savedEncoding = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        } catch {
            Write-Verbose "Console encoding left as is: $_"
            $savedEncoding = $null
        }
        # Only a program sets the exit code. A function or cmdlet named gh reports a failure with an error record. What
        # a program writes to stderr arrives as error records as well, with one of two ids. An id given to Write-Error
        # never equals them: PowerShell adds a comma and the name of the command.
        $global:LASTEXITCODE = 0
        $all = & gh @Arguments 2>&1
        $code = $LASTEXITCODE
        if ($code -eq 0 -and @($all | Where-Object {
                    $_ -is [System.Management.Automation.ErrorRecord] -and
                    $_.FullyQualifiedErrorId -notin 'NativeCommandError', 'NativeCommandErrorMessage'
                }).Count) { $code = 1 }
    } finally {
        if ($savedEncoding) { [Console]::OutputEncoding = $savedEncoding }
        $ErrorActionPreference = $savedPreference
        for ($i = 0; $i -lt $ghPreferences.Count; $i++) { $ghPreferences[$i].Value = $savedGhPreferences[$i] }
        $global:Error.Clear()
        $global:Error.AddRange($savedErrors)
    }
    $records = @($all | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
    # PowerShell 7 can add a record about the exit code. It is left out when gh gave a message.
    $messages = @($records | Where-Object { $_.FullyQualifiedErrorId -ne 'ProgramExitedWithNonZeroCode' })
    if (-not $messages.Count) { $messages = $records }
    [pscustomobject]@{
        Out      = @($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
        Err      = @($messages | ForEach-Object { "$_" }) -join "`n"
        ExitCode = $code
    }
}

function Assert-Gh {
    # Stops with a plain message when gh is missing or logged out.
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw 'GitHub CLI is missing. Install it from https://cli.github.com and run gh auth login.'
    }
    if ((Invoke-Gh @('auth', 'status')).ExitCode -ne 0) {
        throw 'GitHub CLI has no active session. Run gh auth login and try again.'
    }
}
function Get-ProjectsDir {
    # The folder output files go to and -Local scans: $env:RFS_PROJECTS when set,
    # otherwise Projects in your user profile (C:\Users\<you>\Projects on Windows).
    if ($env:RFS_PROJECTS) { return $env:RFS_PROJECTS }
    Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Projects'
}

function Resolve-OutputPath ([string] $Path) {
    # Relative output paths land in the projects folder, which is created if missing.
    # Absolute paths and ~ paths are used as given.
    if ([System.IO.Path]::IsPathRooted($Path) -or $Path -like '~*') {
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    } else {
        $full = [System.IO.Path]::GetFullPath((Join-Path (Get-ProjectsDir) $Path))
    }
    $dir = Split-Path $full -Parent
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force -WhatIf:$false | Out-Null }
    $full
}

function ConvertFrom-GhJson ([string] $Json) {
    # One output object per element of a JSON array. Windows PowerShell 5.1's
    # ConvertFrom-Json returns the whole array as a single object, so @(... | ConvertFrom-Json)
    # holds one item there and N items on PowerShell 7. The foreach makes both the same.
    if ([string]::IsNullOrWhiteSpace($Json)) { return }
    $parsed = ConvertFrom-Json -InputObject $Json
    foreach ($item in $parsed) { $item }
}

# With -File, return a plain error and process status. When invoked in another
# script, preserve PowerShell's normal exceptions and warning stream.
$fileRun = @(Get-PSCallStack).Count -eq 1 -and -not $MyInvocation.Line
trap {
    if ($fileRun) {
        $message = $_.Exception.Message -replace '[\x00-\x1f\x7f-\x9f]+', ' '
        [Console]::Error.WriteLine("[x] $message")
        exit 1
    }
    throw $_
}
if ($Version) { "$([IO.Path]::GetFileNameWithoutExtension($PSCommandPath)) v1.3.0"; return }
if ($Help) {
    $helpText = Get-Help -Name $PSCommandPath -Full | Out-String -Width ([Math]::Max(40, (Get-DisplayWidth)))
    $helpText -replace '\x1b\[[0-9;]*m', ''
    return
}
if ($Owner -and $Owner -notmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]*$') {
    Write-UsageError 'Use a GitHub user or organization name for -Owner. Leave out the URL and repository name.'
}
#endregion rfs-common

$roots = @($LocalRoot)
if ($Local) { $roots = @(Get-ProjectsDir) + $roots }
if (-not $GitHub -and $roots.Count -eq 0) {
    if ($fileRun) { Write-UsageError 'Choose -Local, -LocalRoot <path> or -GitHub. Use -Help for examples.' }
    Write-Notice 'Nothing to do. Pass -GitHub, -Local, or -LocalRoot <path>.'
    return
}
if ($GitHub) { Assert-Gh }
$reportType = if ($SummaryOnly) { 'Summary' } else { 'Full report' }
Write-Ink "[i] Repository digest  /  $reportType" steel
if (-not $SummaryOnly) { Write-Ink '[!] Check README text and project details before sharing the report.' amber }

$sb = [System.Text.StringBuilder]::new()
# LF on every OS. AppendLine would use CRLF on Windows and leave README text (LF) mixed in.
function Add-Line ([string] $Line = '') { [void]$sb.Append(($Line -replace '\r\n', "`n")).Append("`n") }

function Limit-Text ([string] $Text, [int] $Max) {
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    if ($Text.Length -le $Max) { return $Text }
    return $Text.Substring(0, $Max) + "`n`n[... truncated at $Max chars ...]"
}

function Get-Fence ([string] $Text) {
    # A fence longer than any backtick run in the text, so the text can never close it.
    $longest = 0
    foreach ($m in [regex]::Matches("$Text", '`+')) { if ($m.Length -gt $longest) { $longest = $m.Length } }
    return ('`' * [Math]::Max(4, $longest + 1))
}

function Hide-UrlCredential ([string] $Url) {
    # A signed remote may also carry private parameters outside the authority.
    $Url = $Url -replace '[?#].*$', ''
    # Drops the user:password@ (or token@) part of a URL, so a credential saved in a git
    # remote never reaches the digest. Handles git's <transport>::<url> form too.
    # An ssh user with no password (ssh://git@host/path) is the login name, not a secret,
    # so it stays; scp-style remotes (git@host:path) carry no password either.
    $m = [regex]::Match($Url, '^((?:[A-Za-z][A-Za-z0-9+.-]*::)?([A-Za-z][A-Za-z0-9+.-]*)://)([^/?#]*)@')
    if (-not $m.Success) { return $Url }
    if ($m.Groups[2].Value -match 'ssh' -and $m.Groups[3].Value -notmatch ':') { return $Url }
    $m.Groups[1].Value + $Url.Substring($m.Length)
}

function Format-Pushed ($Value, [string] $Format) {
    # gh gives an ISO string; PowerShell 7's ConvertFrom-Json has already made it a DateTime.
    if (-not $Value) { return '' }
    ([datetime]$Value).ToUniversalTime().ToString($Format)
}

function Test-GhNotFound ($Result) {
    # gh says 'HTTP 404' when the thing asked for doesn't exist.
    "$($Result.Err)" -match 'HTTP 404'
}

function Get-GhError ($Result) {
    # gh's own message for a failed call, on one line.
    $text = @("$($Result.Err)" -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join ' '
    if ($text) { $text } else { "gh exited with code $($Result.ExitCode)" }
}

function Request-Gh ($Pool, [string[]] $Arguments) {
    # Runs Invoke-Gh beside this script. Receive-Gh waits for it and returns the same object.
    # Without a pool, Receive-Gh makes the call itself.
    if (-not $Pool) { return [pscustomobject]@{ Shell = $null; Handle = $null; Arguments = $Arguments } }
    $shell = [powershell]::Create()
    $shell.RunspacePool = $Pool
    [void]$shell.AddCommand('Invoke-Gh').AddArgument($Arguments)
    [pscustomobject]@{ Shell = $shell; Handle = $shell.BeginInvoke(); Arguments = $Arguments }
}

function Receive-Gh ($Call) {
    if (-not $Call.Shell) { return Invoke-Gh $Call.Arguments }
    try {
        # EndInvoke can't be interrupted. Waiting in short steps lets Ctrl+C through.
        while (-not $Call.Handle.AsyncWaitHandle.WaitOne(100)) { continue }
        $result = $Call.Shell.EndInvoke($Call.Handle) | Select-Object -First 1
        # Without an exit code gh never ran, and the other session has the reason.
        if ($null -eq $result.ExitCode) { $result.Err = "$($Call.Shell.Streams.Error)" }
        $result
    } finally { $Call.Shell.Dispose() }
}

function Add-Readme ([string] $Text, [int] $Max) {
    Add-Line
    if ($Text) {
        $body = Limit-Text $Text $Max
        $fence = Get-Fence $body
        Add-Line "$fence markdown"
        Add-Line $body
        Add-Line $fence
    } else {
        Add-Line '_No README found._'
    }
    Add-Line
}

Add-Line '# Repo digest'
Add-Line
Add-Line "$reportType generated at $([datetime]::UtcNow.ToString('yyyy-MM-dd HH:mm')) UTC"
if ($SummaryOnly) {
    Add-Line
    Add-Line '_Summary only. No README content, local paths or Git history included._'
}
Add-Line

# --- GitHub ------------------------------------------------------------------

if ($GitHub) {
    Write-Ink '[i] Listing GitHub repositories' steel
    $fields = 'name,nameWithOwner,description,isPrivate,isFork,isArchived,primaryLanguage,pushedAt,url,repositoryTopics,stargazerCount'
    $ghArgs = @('repo', 'list')
    if ($Owner) { $ghArgs += $Owner }
    $ghArgs += @('--limit', '1000', '--json', $fields)
    $list = Invoke-Gh $ghArgs
    if ($list.ExitCode -ne 0) { throw "Could not list repositories. Check the owner and your access. $($list.Err)" }

    $repos = @(@(ConvertFrom-GhJson $list.Out) | Where-Object {
            ($IncludeArchived -or -not $_.isArchived) -and ($IncludeForks -or -not $_.isFork)
        } | Sort-Object pushedAt -Descending)
    if ($repos.Count -eq 0) { Write-Notice 'No GitHub repos matched.' }

    Write-Ink "[i] GitHub matches  $($repos.Count)" steel
    Add-Line "## GitHub repos ($($repos.Count))"
    Add-Line
    Add-Line '| Repo | Lang | Private | Last push | Description |'
    Add-Line '|---|---|---|---|---|'
    foreach ($r in $repos) {
        $lang = if ($r.primaryLanguage) { $r.primaryLanguage.name } else { '' }
        $desc = "$($r.description)" -replace '\|', '\|' -replace '\r?\n', ' '
        Add-Line "| $($r.nameWithOwner) | $lang | $($r.isPrivate) | $(Format-Pushed $r.pushedAt 'yyyy-MM-dd') | $desc |"
    }
    Add-Line

    $i = 0
    $failed = 0
    # Each project takes two requests, and nearly all of the time goes into waiting for them. So the requests for the
    # next few projects run at the same time. The report keeps its order.
    $ahead = 4
    $started = 0
    $calls = [System.Collections.Generic.Queue[object]]::new()
    # The calls must reach the same gh as the list of repositories did. The other sessions get its full path, as they
    # start in another folder and know no alias of yours. A function may need more of this session than its own text, so
    # with one the calls run here, one after the other. It sees the variables of this script before yours: hence the
    # long names.
    $resolvedGh = Get-Command gh
    while ($resolvedGh.CommandType -eq 'Alias') { $resolvedGh = $resolvedGh.ResolvedCommand }
    $ghPool = $null
    if ($resolvedGh.CommandType -in 'Application', 'ExternalScript') {
        $state = [initialsessionstate]::CreateDefault()
        $state.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new('Invoke-Gh', ${function:Invoke-Gh}))
        $state.Commands.Add([System.Management.Automation.Runspaces.SessionStateAliasEntry]::new('gh', $resolvedGh.Source))
        $ghPool = [runspacefactory]::CreateRunspacePool(1, 2 * $ahead, $state, $Host)
    }
    # Invoke-Gh changes the console's encoding for each call and puts it back, which would disturb the other calls.
    # Changed here for all of them, it stays the same throughout.
    $savedEncoding = $null
    try {
        try {
            $savedEncoding = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        } catch {
            Write-Verbose "Console encoding left as is: $_"
            $savedEncoding = $null
        }
        if ($ghPool) { $ghPool.Open() }
        foreach ($r in $repos) {
            if ($SummaryOnly) { break }
            for (; $started -lt $repos.Count -and $started -lt $i + $ahead; $started++) {
                $repoApi = "repos/$($repos[$started].nameWithOwner)"
                $calls.Enqueue((Request-Gh $ghPool @('api', "$repoApi/contents")))
                $calls.Enqueue((Request-Gh $ghPool @('api', "$repoApi/readme", '-H', 'Accept: application/vnd.github.raw')))
            }
            $i++
            Write-Ink "    $i/$($repos.Count)  $($r.nameWithOwner)" mute
            Add-Line "### $($r.nameWithOwner)"
            Add-Line
            Add-Line "- URL: $($r.url)"
            if ($r.description) { Add-Line "- Description: $($r.description)" }
            $lang = if ($r.primaryLanguage) { $r.primaryLanguage.name } else { 'n/a' }
            Add-Line "- Language: $lang | Private: $($r.isPrivate) | Fork: $($r.isFork) | Archived: $($r.isArchived) | Stars: $($r.stargazerCount)"
            Add-Line "- Last push: $(Format-Pushed $r.pushedAt 'yyyy-MM-dd HH:mm') UTC"
            $topics = @($r.repositoryTopics | Where-Object { $_ } | ForEach-Object { $_.name }) -join ', '
            if ($topics) { Add-Line "- Topics: $topics" }

            # A 404 means there is nothing to fetch (an empty repo, no README). Any other
            # failure (rate limit, network, permissions) is reported, never shown as absent.
            $tree = Receive-Gh $calls.Dequeue()
            if ($tree.ExitCode -eq 0) {
                if ($tree.Out) {
                    $names = ConvertFrom-GhJson $tree.Out |
                        ForEach-Object { if ($_.type -eq 'dir') { "$($_.name)/" } else { $_.name } }
                    Add-Line "- Top level: $($names -join ', ')"
                }
            } elseif (-not (Test-GhNotFound $tree)) {
                $why = Get-GhError $tree
                $failed++
                Write-Notice "$($r.nameWithOwner): couldn't list its files: $why"
                Add-Line "- Top level: (couldn't fetch: $why)"
            }

            $readme = Receive-Gh $calls.Dequeue()
            if ($readme.ExitCode -eq 0) {
                Add-Readme -Max $MaxReadmeChars -Text $readme.Out
            } elseif (Test-GhNotFound $readme) {
                Add-Readme -Max $MaxReadmeChars -Text ''
            } else {
                $why = Get-GhError $readme
                $failed++
                Write-Notice "$($r.nameWithOwner): couldn't fetch its README: $why"
                Add-Line
                Add-Line "_README not fetched: $($why)_"
                Add-Line
            }
        }
    } finally {
        # When the loop ends early, calls are left that nobody waits for.
        while ($calls.Count) {
            $call = $calls.Dequeue()
            if ($call.Shell) { $call.Shell.Dispose() }
        }
        if ($ghPool) { $ghPool.Dispose() }
        # Last, because a call that is stopped puts back the encoding it found.
        if ($savedEncoding) { [Console]::OutputEncoding = $savedEncoding }
    }
    if ($failed) { Write-Notice "$failed GitHub call(s) failed. The digest marks what couldn't be fetched." }
}

# --- Local -------------------------------------------------------------------

if ($roots.Count -gt 0) {
    Write-Ink '[i] Listing local projects' steel
    $readableRoots = 0
    $projects = foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { Write-Notice "Not found: $root"; continue }
        $readableRoots++
        # Every top-level folder is a project, so unzipped repos without .git count too.
        Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop |
            Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
            ForEach-Object { $_.FullName }
    }
    if (-not $readableRoots -and -not $GitHub) {
        throw 'No local project folder found. Check -LocalRoot or RFS_PROJECTS. The previous report was left in place.'
    }
    $projects = @($projects | Sort-Object -Unique)
    $hasGit = -not $SummaryOnly -and [bool](Get-Command git -ErrorAction SilentlyContinue)
    function Get-ProjectFile ([string] $Root) {
        # Skip build trees and directory links before descending into them.
        $skip = '.git', 'node_modules', '.venv', 'venv', 'dist', 'build', 'bin', 'obj', 'target'
        $folders = [Collections.Generic.Stack[string]]::new()
        $folders.Push($Root)
        while ($folders.Count) {
            $folder = $folders.Pop()
            foreach ($child in Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue) {
                if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if (-not $child.PSIsContainer) { $child }
                elseif ($child.Name -notin $skip) { $folders.Push($child.FullName) }
            }
        }
    }

    function Invoke-Git ([string[]] $Arguments, [string] $InputText) {
        # Git's output, read as UTF-8, or nothing when the command fails. 'Continue' so git's
        # stderr (no commits yet) is dropped, not thrown, on 5.1.
        $ErrorActionPreference = 'Continue'
        $savedEncoding = $null
        try {
            try {
                $savedEncoding = [Console]::OutputEncoding
                [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
            } catch { $savedEncoding = $null }
            $text = @(if ($InputText) { $InputText | & git @Arguments 2>$null } else { & git @Arguments 2>$null })
            [pscustomobject]@{ Out = $text; Ok = $LASTEXITCODE -eq 0; Utf8 = [bool]$savedEncoding }
        } finally {
            if ($savedEncoding) { [Console]::OutputEncoding = $savedEncoding }
        }
    }

    # A project can name folders for Git to open, also on another computer, and opening one there can offer
    # it your Windows sign-in. So four rules, instead of reading every name the way Git would:
    # 1. Git is only sent to plain local names, never through a link. Otherwise there are no Git details.
    # 2. Git never looks into a repository below the project. Get-ChangeCount leaves those folders out.
    # 3. Git doesn't compare files when the index holds a name that Git for Windows wouldn't write.
    # 4. Optional Git features that take names from the project stay off. Get-GitDetail sets them last.
    $onWindows = $env:OS -eq 'Windows_NT'
    # \\server\share, \??\UNC\server\share, and C:name, which depends on the current folder.
    $unsafeName = '^[\\/]{2}|^[\\/]\?\?[\\/]|^[a-z]:(?![\\/])'
    # On Windows a full name starts with a drive.
    if ($onWindows) { $unsafeName += '|^[\\/]' }
    $plainFolders = [Collections.Generic.HashSet[string]]::new()

    function Resolve-GitPath ([string] $From, [string] $Name, [string] $Project) {
        # The full path of what a Git file names. Fails for a name that breaks rule 1.
        $path = [IO.Path]::Combine($From, $Name)
        # A project that is itself on a network share is read as it is.
        if ($Project -match $unsafeName) { return $path }
        if ($Name -match $unsafeName -or $path -match $unsafeName) { throw "$From names $Name" }
        $path = [IO.Path]::GetFullPath($path)
        if (-not $onWindows) { return $path }
        $folders = [Collections.Generic.Stack[string]]::new()
        for ($at = $path; $at -and -not $plainFolders.Contains($at); $at = [IO.Path]::GetDirectoryName($at)) { $folders.Push($at) }
        # From the drive down, so that nothing behind a link is opened.
        foreach ($at in $folders) {
            # Links on the way to the project are your own.
            if ("$Project\".StartsWith($at.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { continue }
            $attributes = [int][IO.FileInfo]::new($at).Attributes
            if ($attributes -eq -1) { break }
            if ($attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$at is a link" }
            [void]$plainFolders.Add($at)
        }
        $path
    }

    function Copy-GitFile ([string] $From, [string] $To, [string] $Name, [string] $Project) {
        # File.Copy keeps the index's time, which Git compares with the project's files.
        $source = Resolve-GitPath $From $Name -Project $Project
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { return }
        $target = Join-Path $To $Name
        New-Item -ItemType Directory -Path (Split-Path $target -Parent) -Force | Out-Null
        [IO.File]::Copy($source, $target, $true)
    }

    function Assert-LocalObject ([string] $Objects, [string] $Project) {
        # Git also looks for objects in the folders that info/alternates names, and in those they name.
        # Fails if one of them breaks rule 1.
        if ($Project -match $unsafeName) { return }
        $seen = @{}
        $folders = [Collections.Generic.Stack[string]]::new()
        $folders.Push($Objects)
        while ($folders.Count) {
            $folder = $folders.Pop()
            if ($seen.ContainsKey($folder)) { continue }
            if ($seen.Count -ge 100) { throw 'Too many object folders' }
            $seen[$folder] = $true
            if (-not (Test-Path -LiteralPath $folder -PathType Container)) { continue }
            $inside = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
            if ($onWindows) { $inside.Push([IO.DirectoryInfo]::new($folder)) }
            while ($inside.Count) {
                foreach ($child in $inside.Pop().GetFileSystemInfos()) {
                    if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$child is a link" }
                    if ($child.Attributes -band [IO.FileAttributes]::Directory) { $inside.Push($child) }
                }
            }
            $list = Join-Path $folder 'info/alternates'
            if (-not (Test-Path -LiteralPath $list -PathType Leaf)) { continue }
            # Only lines that can be read in one way: a comment, a name, or a name in quotes without
            # escapes. Bytes that aren't UTF-8 fail too.
            $text = [Text.UTF8Encoding]::new($false, $true).GetString([IO.File]::ReadAllBytes($list))
            foreach ($line in $text -split '\n') {
                if ($line -notmatch '\A(?:#.*|"(?<name>[^"\\\x00-\x1f]*)"|(?<name>[^"\x00-\x1f]*))\z') { throw "$list is unusual" }
                $name = $Matches['name']
                if (-not $name) { continue }
                # Git starts a relative name from the folder's real place, which a link of yours can move.
                if ($onWindows -and $name -notmatch '^[a-z]:' -and (Test-LinkAbove $folder)) { throw "$list is behind a link" }
                $folders.Push((Resolve-GitPath $folder $name -Project $Project))
            }
        }
    }

    function Test-LinkAbove ([string] $Path) {
        for ($at = $Path; $at; $at = [IO.Path]::GetDirectoryName($at)) {
            if ([IO.FileInfo]::new($at).Attributes -band [IO.FileAttributes]::ReparsePoint) { return $true }
        }
        $false
    }

    function Get-ChangeCount ([string] $Project, [string[]] $Base) {
        # The number of lines `git status` prints, or 'unknown'.
        $Base = @('-C', $Project) + $Base
        $status = $Base + '-c', 'core.quotepath=false', 'status', '--porcelain', '--ignore-submodules=all'
        if (-not $onWindows -or $Project -match $unsafeName) {
            $lines = Invoke-Git $status
            return $(if ($lines.Ok) { $lines.Out.Count } else { 'unknown' })
        }
        [void](Resolve-GitPath $Project '.gitmodules' -Project $Project)

        # Even with --ignore-submodules, status opens what the .git in a subfolder names. It doesn't look
        # at folders that a pathspec leaves out, so those are found here first: submodules from the index,
        # and other repositories and links in the folders where status looks for new files.
        $index = Invoke-Git ($Base + 'ls-files', '--stage', '-z')
        $text = $index.Out -join "`n"
        # Names can only be compared when they were read as UTF-8.
        if (-not $index.Ok -or -not $index.Utf8) { return 'unknown' }
        # Rule 3. Such a name can start with \\server, or be another way to write the name of a folder:
        # \ : ~1 .. // and a dot or space at the end.
        if ($text -match '[\\:\x01-\x08\x0a-\x1f\uFFFD]|~\d|[\t/](?:\.{0,2}|[^/\0]*[. ])[/\0]') { return 'unknown' }
        $tracked = [Collections.Generic.HashSet[string]]::new()
        $known = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $skip = [Collections.Generic.HashSet[string]]::new()
        $count = [Collections.Generic.HashSet[string]]::new()
        foreach ($entry in $text.Split([char[]]"`0", [StringSplitOptions]::RemoveEmptyEntries)) {
            $tab = $entry.IndexOf("`t")
            $name = $entry.Substring($tab + 1)
            [void]$known.Add($name)
            if ($entry.StartsWith('160000')) {
                [void]$skip.Add($name)
                # Status prints a line for a submodule with a merge conflict.
                if ($entry[$tab - 1] -ne '0') { [void]$count.Add("conflict $name") }
            }
            while (($end = $name.LastIndexOf('/')) -gt 0) {
                $name = $name.Substring(0, $end)
                if (-not $tracked.Add($name)) { break }
                [void]$known.Add($name)
            }
        }
        $new = [Collections.Generic.List[string]]::new()
        $level = @('')
        while ($level.Count) {
            $next = [Collections.Generic.List[string]]::new()
            $ask = @{}
            foreach ($folder in $level) {
                foreach ($child in [IO.DirectoryInfo]::new("$Project\$folder").GetDirectories()) {
                    $name = $folder + $child.Name
                    if ($child.Name -eq '.git' -or $skip.Contains($name)) { continue }
                    $link = [bool]($child.Attributes -band [IO.FileAttributes]::ReparsePoint)
                    # Git goes on into a folder with tracked files without a look at its .git.
                    if ($tracked.Contains($name)) {
                        if ($link) { return 'unknown' }
                        $next.Add("$name/")
                        continue
                    }
                    $stop = $link -or [IO.Directory]::Exists("$Project\$name\.git") -or [IO.File]::Exists("$Project\$name\.git")
                    # A tracked file that became a folder, or the same name in other capitals.
                    if ($known.Contains($name)) { if ($stop) { return 'unknown' }; $next.Add("$name/") }
                    else { $ask[$name] = $stop }
                }
            }
            if ($ask.Count) {
                $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
                # One text with \0 between the names, because PowerShell ends every line with \r\n. The dot is
                # there for a byte order mark that Windows PowerShell may put in front.
                $names = (@('.') + $ask.Keys + '') -join "`0"
                $ignored = (Invoke-Git ($Base + 'check-ignore', '-z', '--stdin') $names).Out -join "`n" -split "`0"
                foreach ($name in $ask.Keys) {
                    if ($name -cin $ignored) { continue }
                    if ($ask[$name]) { $new.Add($name) } else { $next.Add("$name/") }
                }
            }
            $level = $next
        }
        foreach ($name in $new) { [void]$skip.Add($name) }
        if ($skip.Count) { $status += @('--', ':/') + @($skip | ForEach-Object { ":(top,literal,exclude)$_" }) }
        # Windows takes 32,767 characters.
        if (($status -join '   ').Length -gt 30000) { return 'unknown' }
        $lines = Invoke-Git $status
        if (-not $lines.Ok) { return 'unknown' }
        foreach ($line in $lines.Out) { [void]$count.Add($line.Replace('"', '')) }
        # Status would have printed one line for a new repository, or for the new folder it is in.
        $show = if ($new.Count) { (Invoke-Git ($Base + 'config', '--get', 'status.showUntrackedFiles')).Out -join '' }
        if ($show -in 'no', 'false', 'off', '0') { $new.Clear() }
        foreach ($name in $new) {
            if ($show -ne 'all') {
                while (($end = $name.LastIndexOf('/')) -gt 0 -and -not $tracked.Contains($name.Substring(0, $end))) { $name = $name.Substring(0, $end) }
            }
            [void]$count.Add("?? $name/")
        }
        $count.Count
    }

    function Get-GitDetail ([string] $Folder) {
        # The config in a project's .git can name programs for Git to run: a file monitor, hooks,
        # filters, a signature checker, a fetch command, or another file that sets them. Unzipped
        # projects bring their own, so Git never works from that config here. It gets a temporary
        # Git folder instead: the project's HEAD, branch and index, a pointer to its objects, and
        # the settings in $keep. Those only say how to read the repository and compare files.
        $keep = 'core.repositoryformatversion', 'extensions.objectformat', 'extensions.refstorage', 'core.autocrlf',
            'core.eol', 'core.filemode', 'core.ignorecase', 'core.symlinks', 'core.precomposeunicode', 'status.showuntrackedfiles'
        $temp = Join-Path ([IO.Path]::GetTempPath()) "repo-digest-$([guid]::NewGuid())"
        $plainFolders.Clear()
        try {
            $gitDir = Resolve-GitPath $Folder '.git' -Project $Folder
            if (Test-Path -LiteralPath $gitDir -PathType Leaf) {
                # A linked worktree or a submodule. The file holds the path of its Git folder.
                if ([IO.File]::ReadAllText($gitDir) -notmatch '^gitdir: ([^\r\n]+)') { return }
                $gitDir = Resolve-GitPath $Folder $Matches[1] -Project $Folder
            }
            # A linked worktree has its own HEAD and index, and shares the rest.
            $shared = $gitDir
            $pointer = Resolve-GitPath $gitDir 'commondir' -Project $Folder
            if (Test-Path -LiteralPath $pointer -PathType Leaf) { $shared = Resolve-GitPath $gitDir ([IO.File]::ReadAllText($pointer).Trim()) -Project $Folder }
            if (-not (Test-Path -LiteralPath (Resolve-GitPath $gitDir 'HEAD' -Project $Folder) -PathType Leaf)) { return }
            $objects = Resolve-GitPath $shared 'objects' -Project $Folder
            Assert-LocalObject $objects $Folder

            foreach ($name in 'objects/info', 'refs') { New-Item -ItemType Directory -Path (Join-Path $temp $name) -Force | Out-Null }
            foreach ($name in 'HEAD', 'index') { Copy-GitFile $gitDir $temp -Name $name -Project $Folder }
            Get-ChildItem -LiteralPath $gitDir -Filter 'sharedindex.*' -File -Force | ForEach-Object { Copy-GitFile $gitDir $temp -Name $_.Name -Project $Folder }
            foreach ($name in 'packed-refs', 'shallow', 'info/exclude', 'info/attributes') { Copy-GitFile $shared $temp -Name $name -Project $Folder }
            $tables = Resolve-GitPath $shared 'reftable' -Project $Folder
            if (Test-Path -LiteralPath $tables -PathType Container) {
                Get-ChildItem -LiteralPath $tables -File -Force | ForEach-Object { Copy-GitFile $shared $temp -Name "reftable/$($_.Name)" -Project $Folder }
            }
            # The branch HEAD names, which may name another one.
            $ref = 'HEAD'
            foreach ($step in 1..5) {
                $file = Join-Path $temp $ref
                if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { break }
                if ([IO.File]::ReadAllText($file) -notmatch '^ref: (refs/[^\s~^:?*\[\\]+)\s*$' -or $Matches[1] -match '\.\.') { break }
                $ref = $Matches[1]
                Copy-GitFile $shared $temp -Name $ref -Project $Folder
            }
            $utf8 = [System.Text.UTF8Encoding]::new($false)
            if ([IO.Path]::DirectorySeparatorChar -eq '\') { $objects = $objects.Replace('\', '/') }
            $objects = $objects.Replace('\', '\\').Replace('"', '\"').Replace("`n", '\n')
            [IO.File]::WriteAllText((Join-Path $temp 'objects/info/alternates'), "`"$objects`"`n", $utf8)

            # `git config --file` only prints a file's settings, and leaves out those it includes.
            $config = Join-Path $temp 'config'
            [IO.File]::WriteAllText($config, "[core]`n`tbare = false`n", $utf8)
            $listed = Invoke-Git @("--git-dir=$temp", 'config', '--file', (Resolve-GitPath $shared 'config' -Project $Folder), '--no-includes', '--null', '--list')
            $remote = $null
            $bare = $false
            $settings = ''
            foreach ($entry in ($listed.Out -join "`n") -split "`0") {
                $key, $value = $entry -split "`n", 2
                if ($key -ceq 'remote.origin.url' -and -not $remote) { $remote = $value }
                # Git ignores core.bare in a linked worktree: it is about the folder the worktree shares.
                if ($key -eq 'core.bare' -and $shared -eq $gitDir) { $bare = $value -in $null, 'true', 'yes', 'on', '1' }
                # One plain word each, so a value cannot carry a second setting or a command.
                if ($key -in $keep -and $value -match '\A\w+\z') {
                    $section, $variable = $key -split '\.', 2
                    $settings += "[$section]`n`t$variable = $value`n"
                }
            }
            # Last, so it wins: a file monitor in your own Git settings would start and stay for the temporary folder.
            # Rule 4: the untracked cache in the index and the multi-pack index hold names of folders and packs.
            $settings += "[core]`n`tfsmonitor = false`n`tuntrackedCache = false`n`tmultiPackIndex = false`n"
            # Rule 2: otherwise a Git folder written as .GIT is an ordinary folder, and status looks inside it.
            if ($onWindows) { $settings += "`tignorecase = true`n" }
            [IO.File]::AppendAllText($config, $settings, $utf8)

            # --no-optional-locks: status leaves the index alone. Submodules bring settings of their own, so they stay shut.
            $base = "--git-dir=$temp", "--work-tree=$Folder", '--no-pager', '--no-optional-locks'
            [pscustomobject]@{
                NotRead = $false
                Remote  = $remote
                Branch  = (Invoke-Git ($base + 'rev-parse', '--abbrev-ref', 'HEAD')).Out -join ''
                Last    = (Invoke-Git ($base + 'log', '-1', '--no-show-signature', '--format=%ci %s')).Out -join ''
                Commits = (Invoke-Git ($base + 'rev-list', '--count', 'HEAD')).Out -join ''
                Changes = if ($bare) { 'unknown' } else { try { Get-ChangeCount $Folder $base } catch { Write-Verbose "No count for ${Folder}: $_"; 'unknown' } }
            }
        } catch {
            Write-Verbose "No Git details for ${Folder}: $_"
            [pscustomobject]@{ NotRead = $true }
        } finally {
            if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    Write-Ink "[i] Local projects  $($projects.Count)" steel
    Add-Line "## Local repos ($($projects.Count))"
    Add-Line
    $i = 0
    foreach ($repoPath in $projects) {
        $i++
        $project = Split-Path $repoPath -Leaf
        if ($SummaryOnly) {
            $fence = Get-Fence $project
            Add-Line "- Project $fence $project $fence"
            continue
        }
        Write-Ink "    $i/$($projects.Count)  $project" mute
        Add-Line "### $(Split-Path $repoPath -Leaf)"
        Add-Line
        Add-Line "- Path: $repoPath"

        $files = @(Get-ProjectFile $repoPath)

        $git = if ($hasGit -and (Test-Path -LiteralPath (Join-Path $repoPath '.git'))) { Get-GitDetail $repoPath }
        if ($git -and -not $git.NotRead) {
            if ($git.Remote) { Add-Line "- Remote: $(Hide-UrlCredential $git.Remote)" }
            Add-Line "- Branch: $($git.Branch) | Commits: $($git.Commits) | Uncommitted changes: $($git.Changes)"
            if ($git.Last) { Add-Line "- Last commit: $($git.Last)" }
        } else {
            if ($git) { Add-Line '- Git: not read. Run the script with -Verbose to see why.' }
            $newest = $files | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newest) { Add-Line "- Newest file: $($newest.LastWriteTime.ToString('yyyy-MM-dd')) ($($newest.Name))" }
        }

        $top = @(Get-ChildItem -LiteralPath $repoPath -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne '.git' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
        $names = $top | ForEach-Object { if ($_.PSIsContainer) { "$($_.Name)/" } else { $_.Name } }
        Add-Line "- Top level: $($names -join ', ')"
        $manifests = $top | Where-Object { $_.Name -match '^(package\.json|pyproject\.toml|requirements\.txt|Cargo\.toml|go\.mod|.*\.csproj|.*\.sln|pom\.xml|build\.gradle|Gemfile|composer\.json|Dockerfile|docker-compose\.ya?ml|Makefile|.*\.psd1)$' } |
            ForEach-Object { $_.Name }
        if ($manifests) { Add-Line "- Manifests: $($manifests -join ', ')" }

        $ext = $files | Group-Object Extension | Sort-Object Count -Descending | Select-Object -First 8 |
            ForEach-Object { "$($_.Name)=$($_.Count)" }
        if ($ext) { Add-Line "- File types: $($ext -join ', ')" }

        $readmeFile = $top | Where-Object { -not $_.PSIsContainer -and $_.Name -match '^readme(\.(md|markdown|txt|rst))?$' } | Select-Object -First 1
        Add-Readme -Max $MaxReadmeChars -Text $(if ($readmeFile) { Get-Content -LiteralPath $readmeFile.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue } else { '' })
    }
}

$outPath = Resolve-OutputPath $OutFile
[System.IO.File]::WriteAllText($outPath, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
$size = [Math]::Max(1, [Math]::Round((Get-Item -LiteralPath $outPath).Length / 1KB))
Write-Ink ''
Write-Ink "[ok] Saved $reportType ($size KB)" mint
Write-Ink "     $outPath" text
