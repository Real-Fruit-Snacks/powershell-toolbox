<#
.SYNOPSIS
Review repositories one at a time and log each decision.

.DESCRIPTION
Shows visibility, size, last push, description and URL for each repository.
Choose K to keep it, O to open it, A to archive it, D to delete it or Q to quit.
Archive requires an explicit yes. Delete requires the exact case-sensitive name.
Start with -WhatIf. GitHub stays unchanged, but the script still writes a local
log. The script never requests additional GitHub permissions.

.PARAMETER Help
Show the full command reference without using GitHub. Also accepts --help.

.PARAMETER Version
Show the version and exit. Also accepts --version.

.PARAMETER Owner
GitHub user or org to list repos for. Defaults to the account gh is logged in as.

.PARAMETER Limit
Max repos to fetch. Default 1000.

.PARAMETER SortBy
pushed (oldest first, default), name, or size (largest first).

.PARAMETER IncludeForks
Include forked repos. Skipped by default.

.PARAMETER IncludeArchived
Include archived repos. Skipped by default.

.PARAMETER LogPath
Where to write the decision log. Default: repo-review-<timestamp>.log in your
projects folder. A relative path goes in the projects folder; an absolute path
is used as given.

.EXAMPLE
.\Invoke-RepoReview.ps1 -SortBy size -WhatIf
Preview decisions, largest repository first.

.EXAMPLE
.\Invoke-RepoReview.ps1 -Owner my-org -IncludeForks -WhatIf
Preview a review for an organization.

.NOTES
Without -WhatIf, archive and delete are live GitHub operations. Use only with
repositories you manage. Deletion cannot be undone by this script.
#>

#requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $Owner,

    [ValidateRange(1, 10000)]
    [int] $Limit = 1000,

    [ValidateSet('pushed', 'name', 'size')]
    [string] $SortBy = 'pushed',

    [switch] $IncludeForks,

    [switch] $IncludeArchived,

    [string] $LogPath,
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
if ($Version) { "$([IO.Path]::GetFileNameWithoutExtension($PSCommandPath)) v1.3.1"; return }
if ($Help) {
    $helpText = Get-Help -Name $PSCommandPath -Full | Out-String -Width ([Math]::Max(40, (Get-DisplayWidth)))
    $helpText -replace '\x1b\[[0-9;]*m', ''
    return
}
if ($Owner -and $Owner -notmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]*$') {
    Write-UsageError 'Use a GitHub user or organization name for -Owner. Leave out the URL and repository name.'
}
#endregion rfs-common

Assert-Gh
if (-not $LogPath) { $LogPath = 'repo-review-{0:yyyyMMdd-HHmmss-fff}.log' -f (Get-Date) }
$LogPath = Resolve-OutputPath $LogPath

# --- fetch -------------------------------------------------------------------

$ghArgs = @('repo', 'list')
if ($Owner) { $ghArgs += $Owner }
$ghArgs += @('--limit', "$Limit", '--json', 'name,nameWithOwner,description,isPrivate,isFork,isArchived,diskUsage,pushedAt,url')

Write-Ink '[i] Looking up repositories' steel
$list = Invoke-Gh $ghArgs
if ($list.ExitCode -ne 0) { throw "Could not list repositories. Check the owner and your access. $($list.Err)" }
$repos = @(ConvertFrom-GhJson $list.Out)

if (-not $IncludeForks)    { $repos = @($repos | Where-Object { -not $_.isFork }) }
if (-not $IncludeArchived) { $repos = @($repos | Where-Object { -not $_.isArchived }) }

switch ($SortBy) {
    'pushed' { $repos = $repos | Sort-Object { if ($_.pushedAt) { [datetime]$_.pushedAt } else { [datetime]::MinValue } } }
    'name'   { $repos = $repos | Sort-Object name }
    'size'   { $repos = $repos | Sort-Object diskUsage -Descending }
}

$repos = @($repos)
if ($repos.Count -eq 0) { Write-Ink '[i] No repos matched. Check the owner and filters.' steel; return }

# Check that a decision can be recorded before offering a live action.
if (Test-Path -LiteralPath $LogPath -PathType Container) { throw 'Use a file for -LogPath, not a folder.' }
$logFile = [IO.File]::Open($LogPath, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
$logFile.Dispose()

# --- helpers -----------------------------------------------------------------

function Format-Size ([long] $KB) {
    if ($KB -ge 1048576) { return ('{0:N1} GB' -f ($KB / 1048576)) }
    if ($KB -ge 1024)    { return ('{0:N1} MB' -f ($KB / 1024)) }
    return "$KB KB"
}

function Add-ReviewLog ([string] $Action, [pscustomobject] $Repo, [string] $Note = '') {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1,-8} {2}  {3}' -f (Get-Date), $Action, $Repo.nameWithOwner, $Note
    # -WhatIf:$false: a dry run still records what it would have done.
    Add-Content -LiteralPath $LogPath -Value $line.TrimEnd() -Encoding UTF8 -WhatIf:$false
}

function Write-Summary ([string] $Label, [string] $Tail = '') {
    $status = if ($failed) { '[x]' } elseif ($Label -eq 'Stopped.') { '[i]' } else { '[ok]' }
    $ink = if ($failed) { 'fault' } elseif ($Label -eq 'Stopped.') { 'steel' } else { 'mint' }
    Write-Ink "$status $Label Kept $kept  Failed $failed$Tail" $ink
    if ($WhatIfPreference) {
        Write-Ink "    Preview only  Archive $wouldArchive  Delete $wouldDelete" amber
    } else {
        Write-Ink "    Archived $archived  Deleted $deleted" text
    }
    Write-Ink "    Log  $LogPath" mute
    if ($failed -and $fileRun) {
        [Console]::Error.WriteLine("[x] $failed action(s) failed. See $LogPath.")
        exit 1
    }
}

# --- review ------------------------------------------------------------------

$deleted = 0
$archived = 0
$kept = 0
$failed = 0
$wouldArchive = 0
$wouldDelete = 0
$total = $repos.Count
$rule = '-' * [Math]::Min(68, (Get-DisplayWidth))
$sortTitle = @{ pushed = 'oldest push first'; size = 'largest first'; name = 'by name' }
Write-Ink "[i] Repositories  $total  /  $($sortTitle[$SortBy])" steel
if ($WhatIfPreference) {
    Write-Ink '[i] Dry run. Only the local decision log will change.' steel
} else {
    Write-Ink '[!] Live review. Confirmed actions change GitHub.' amber
}
Write-Ink "    Log  $LogPath" mute
Write-Ink ''

for ($i = 0; $i -lt $total; $i++) {
    $r = $repos[$i]
    $pushed = if ($r.pushedAt) { [datetime]$r.pushedAt } else { $null }
    $when = if ($pushed) { $pushed.ToUniversalTime().ToString('yyyy-MM-dd') + ' UTC' } else { 'never' }
    $vis = if ($r.isPrivate) { 'private' } else { 'public' }
    $flags = @()
    if ($r.isFork)     { $flags += 'fork' }
    if ($r.isArchived) { $flags += 'archived' }

    Write-Ink $rule mute
    Write-Ink ('[{0}/{1}] ' -f ($i + 1), $total) ember -NoNewline
    Write-Ink $r.nameWithOwner
    $meta = @($vis, (Format-Size $r.diskUsage)) + $flags
    Write-Ink "   $($meta -join '  /  ')" steel
    Write-Ink "   Last push  $when" mute
    if ($r.description) { Write-Ink "   $($r.description)" }
    Write-Ink "   $($r.url)" mute
    Write-Ink ''

    $decided = $false
    while (-not $decided) {
        Write-Ink '   [K] Keep   [O] Open   [Q] Quit' steel
        $archiveOption = if ($r.isArchived) { '' } else { '[A] Archive   ' }
        Write-Ink "   ${archiveOption}[D] Delete" amber
        Write-Ink '   Choice > ' ember -NoNewline
        $answer = Read-Host
        $choice = if ($null -eq $answer -or ([Console]::IsInputRedirected -and "$answer" -eq '')) { 'Q' } else { "$answer".Trim().ToUpperInvariant() }

        switch ($choice) {
            'A' {
                if ($r.isArchived) { Write-Ink '[i] Already archived. Keep it or choose another action.' steel; break }
                if (-not $WhatIfPreference) {
                    Write-Ink "[!] Make $($r.nameWithOwner) read-only? [y/N] " amber -NoNewline
                    if ("$(Read-Host)".Trim() -notmatch '^(y|yes)$') {
                        Write-Ink '[i] Archive canceled. Choose another action.' steel
                        break
                    }
                }
                if (-not $PSCmdlet.ShouldProcess($r.nameWithOwner, 'Archive repository')) {
                    if ($WhatIfPreference) {
                        $wouldArchive++
                        Add-ReviewLog -Action 'WHATIF' -Repo $r -Note 'archive'
                    } else {
                        Add-ReviewLog -Action 'SKIPPED' -Repo $r -Note 'archive'
                        Write-Ink '[i] Archive skipped.' steel
                    }
                } elseif ((Invoke-Gh @('repo', 'archive', $r.nameWithOwner, '--yes')).ExitCode -eq 0) {
                    Write-Ink '[ok] Archived. The repository is read-only.' mint
                    Add-ReviewLog -Action 'ARCHIVED' -Repo $r
                    $archived++
                } else {
                    Write-Notice "Archive failed for $($r.nameWithOwner). Check your GitHub access and connection."
                    Add-ReviewLog -Action 'FAILED' -Repo $r -Note 'gh repo archive returned non-zero'
                    $failed++
                }
                $decided = $true
            }
            'D' {
                if ($WhatIfPreference) { Write-Ink '[i] Preview deletion. GitHub stays unchanged.' steel }
                else { Write-Ink "[!] Delete $($r.nameWithOwner) on GitHub. This script cannot undo it." fault }
                Write-Ink "    Type '$($r.name)' exactly or press Enter to cancel > " amber -NoNewline
                $confirm = Read-Host
                if ($confirm -cne $r.name) {
                    Write-Ink '[!] Name did not match. Deletion canceled.' amber
                    break
                }
                if (-not $PSCmdlet.ShouldProcess($r.nameWithOwner, 'Delete repository')) {
                    if ($WhatIfPreference) {
                        $wouldDelete++
                        Add-ReviewLog -Action 'WHATIF' -Repo $r -Note 'delete'
                    } else {
                        Add-ReviewLog -Action 'SKIPPED' -Repo $r -Note 'delete'
                        Write-Ink '[i] Deletion skipped.' steel
                    }
                } elseif ((Invoke-Gh @('repo', 'delete', $r.nameWithOwner, '--yes')).ExitCode -eq 0) {
                    Write-Ink "[ok] Deleted $($r.nameWithOwner)." mint
                    Add-ReviewLog -Action 'DELETED' -Repo $r
                    $deleted++
                } else {
                    Write-Notice "Delete failed for $($r.nameWithOwner). Check repository permissions and GitHub CLI access."
                    Add-ReviewLog -Action 'FAILED' -Repo $r -Note 'gh repo delete returned non-zero'
                    $failed++
                }
                $decided = $true
            }
            'K' {
                Add-ReviewLog -Action 'KEPT' -Repo $r
                $kept++
                Write-Ink '[ok] Kept.' mint
                $decided = $true
            }
            'O' {
                if ($r.url -notmatch '^https://[^/]+/[^/]+/[^/]+/?$') {
                    Write-Ink '[!] Cannot open this repository URL.' amber
                    break
                }
                Start-Process -FilePath $r.url
            }
            'Q' {
                Add-ReviewLog -Action 'QUIT' -Repo $r -Note "stopped at $($i + 1)/$total"
                Write-Ink ''
                Write-Summary -Label 'Stopped.' -Tail "  Remaining $($total - $i)"
                return
            }
            default {
                $choices = if ($r.isArchived) { 'K, O, Q or D' } else { 'K, O, Q, A or D' }
                Write-Ink "[!] Enter $choices." amber
            }
        }
    }
    Write-Ink ''
}

Write-Ink $rule mute
Write-Summary -Label 'Done.'
