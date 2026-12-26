<#
.SYNOPSIS
List GitHub repositories with visibility, language and last push.

.DESCRIPTION
Pulls the repo list through the gh CLI, so private repos are included when your
token can see them. Emits one row per repo: Name, Description, Visibility,
Archived, Fork, Template, Empty, Language, Pushed, Stars, Url. Writes a table,
objects on the pipeline, CSV, JSON, or a Markdown table.

Needs gh (https://cli.github.com), logged in with `gh auth login`. For an org's
private repos the token also needs the read:org scope.

.PARAMETER Help
Show the full command reference without using GitHub. Also accepts --help.

.PARAMETER Version
Show the version and exit. Also accepts --version.

.PARAMETER Owner
GitHub user or org. Defaults to the account gh is logged in as.

.PARAMETER Format
Table (default), Object, Csv, Json or Markdown. Use Object in a PowerShell pipeline.

.PARAMETER Json
Shortcut for -Format Json. Also accepts --json.

.PARAMETER OutFile
Write the output to a file instead of the console. A relative path goes in your
projects folder (see RFS_PROJECTS); an absolute path is used as given. Table
output is written as plain text, Object output as Clixml.

.PARAMETER Limit
Max repos to fetch. Default 1000.

.PARAMETER ExcludeForks
Leave forks out. They are listed by default.

.EXAMPLE
.\Get-RepoList.ps1
Table of your own repos.

.EXAMPLE
.\Get-RepoList.ps1 -Owner Real-Fruit-Snacks -Format Markdown -OutFile repos.md
Writes C:\Users\<you>\Projects\repos.md.

.EXAMPLE
.\Get-RepoList.ps1 -Format Object | Where-Object Archived | Select-Object Name, Pushed

.EXAMPLE
.\Get-RepoList.ps1 -Format Csv -OutFile repos.csv -ExcludeForks
#>

#requires -Version 5.1
[CmdletBinding()]
param(
    [string] $Owner,

    [ValidateSet('Table', 'Object', 'Csv', 'Json', 'Markdown')]
    [string] $Format = 'Table',

    [string] $OutFile,

    [ValidateRange(1, 10000)]
    [int] $Limit = 1000,

    [switch] $ExcludeForks,
    [Alias('-Json')] [switch] $Json,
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

if ($Json) {
    if ($PSBoundParameters.ContainsKey('Format') -and $Format -ne 'Json') {
        Write-UsageError 'Choose either -Json or -Format.'
    }
    $Format = 'Json'
}
Assert-Gh

# --- fetch -------------------------------------------------------------------

$fields = @(
    'name', 'nameWithOwner', 'description', 'visibility',
    'isArchived', 'isFork', 'isTemplate', 'isEmpty',
    'primaryLanguage', 'pushedAt', 'stargazerCount', 'url'
) -join ','

$ghArgs = @('repo', 'list')
if ($Owner) { $ghArgs += $Owner }
$ghArgs += @('--limit', "$Limit", '--json', $fields)
if ($ExcludeForks) { $ghArgs += '--source' }

$result = Invoke-Gh $ghArgs
if ($result.ExitCode -ne 0) {
    throw "Could not list repositories. Check the owner and your access. $($result.Err)"
}

$ownerLabel = if ($Owner) { $Owner } else { 'current user' }
$repos = @(ConvertFrom-GhJson $result.Out)
if (-not $repos.Count -and $Format -eq 'Table' -and -not $OutFile) {
    Write-Ink "[i] No repositories matched for $ownerLabel. Check the owner and filters." steel
    return
}

# --- shape -------------------------------------------------------------------

$rows = foreach ($r in $repos) {
    [pscustomobject]@{
        Name        = $r.name
        Description = $r.description
        Visibility  = "$($r.visibility)".ToLower()     # public | private | internal
        Archived    = [bool]$r.isArchived
        Fork        = [bool]$r.isFork
        Template    = [bool]$r.isTemplate
        Empty       = [bool]$r.isEmpty
        Language    = if ($r.primaryLanguage) { $r.primaryLanguage.name } else { '' }
        Pushed      = if ($r.pushedAt) { ([datetime]$r.pushedAt).ToUniversalTime().ToString('yyyy-MM-dd') } else { '' }
        Stars       = [int]$r.stargazerCount
        Url         = $r.url
    }
}
$rows = @($rows | Where-Object { $_ } | Sort-Object Name)

# Compact flag string for the table and Markdown views.
function Get-Status ([pscustomobject] $Row) {
    $flags = @($Row.Visibility)
    if ($Row.Archived) { $flags += 'archived' }
    if ($Row.Fork)     { $flags += 'fork' }
    if ($Row.Template) { $flags += 'template' }
    if ($Row.Empty)    { $flags += 'empty' }
    $flags -join ', '
}

# --- output ------------------------------------------------------------------

# Object output goes straight to the pipeline (or Clixml). It must not pass
# through the $text assignment below, or `return` swallows the objects.
if ($Format -eq 'Object') {
    if ($OutFile) {
        $path = Resolve-OutputPath $OutFile
        if ($rows.Count) { $rows | Export-Clixml -LiteralPath $path }
        else { Export-Clixml -LiteralPath $path -InputObject @() }
        Write-Ink "[ok] Saved $Format to $path" mint
        Write-Ink "[i] Repositories included  $($rows.Count)" steel
    } else {
        # PowerShell's final formatter can add color after this script returns.
        # Only change its setting in a dedicated -File process, never in the caller's shell.
        if ($fileRun -and ($env:NO_COLOR -or $env:TERM -eq 'dumb' -or [Console]::IsOutputRedirected) -and
            (Get-Variable -Name PSStyle -ErrorAction SilentlyContinue)) {
            $PSStyle.OutputRendering = 'PlainText'
        }
        $rows
    }
    return
}

$text = switch ($Format) {
    'Csv' {
        if ($rows.Count) {
            # Only Windows PowerShell needs this flag. Newer versions warn on stdout.
            $options = @{}
            if ($PSVersionTable.PSVersion.Major -lt 6) { $options.NoTypeInformation = $true }
            ($rows | ConvertTo-Csv @options) -join [Environment]::NewLine
        } else { '"Name","Description","Visibility","Archived","Fork","Template","Empty","Language","Pushed","Stars","Url"' }
    }
    'Json' {
        if ($rows.Count) { ConvertTo-Json -InputObject $rows -Depth 3 }
        else { '[]' }
    }
    'Markdown' {
        $lines = @(
            "# Repos: $ownerLabel ($($rows.Count))",
            '',
            '| Repo | Description | Status | Language | Pushed |',
            '|---|---|---|---|---|'
        )
        foreach ($row in $rows) {
            $desc = "$($row.Description)" -replace '\|', '\|' -replace '\r?\n', ' '
            $lines += "| [$($row.Name)]($($row.Url)) | $desc | $(Get-Status $row) | $($row.Language) | $($row.Pushed) |"
        }
        $lines -join "`n"
    }
    'Table' {
        $width = if ($OutFile) { 120 } else { Get-DisplayWidth }
        if (-not $rows.Count) {
            "[i] No repositories matched for $ownerLabel."
        } else {
            # Keep both status and name intact in a narrow pane. Do not split a
            # long owner or description across horizontal pages in a terminal.
            $wide = $width -ge 96
            $view = foreach ($row in $rows) {
                $detail = "$($row.Description)" -replace '[\x00-\x1f\x7f-\x9f]', ' '
                $language = if ($row.Language) { $row.Language } else { '-' }
                $pushed = if ($row.Pushed) { $row.Pushed } else { 'never' }
                if ($wide) {
                    [pscustomobject]@{ Name = $row.Name; Status = Get-Status $row; Language = $language; Pushed = $pushed; Description = $detail }
                } else {
                    [pscustomobject]@{ Name = $row.Name; Status = Get-Status $row; Details = "$language  $pushed  $detail".TrimEnd() }
                }
            }
            $out = if ($wide) {
                $view | Format-Table @{e = 'Name'; width = 21 }, @{e = 'Status'; width = 19 }, @{e = 'Language'; width = 12 }, @{e = 'Pushed'; width = 10 }, Description -Wrap
            } elseif ($width -ge 60) {
                $view | Format-Table @{e = 'Name'; width = 18 }, @{e = 'Status'; width = 17 }, Details -Wrap
            } else {
                $view | Format-List Name, Status, Details
            }
            ($out | Out-String -Width ([Math]::Max(24, $width))) -replace '\x1b\[[0-9;]*m', ''
        }
    }
}

if ($OutFile) {
    $path = Resolve-OutputPath $OutFile
    [System.IO.File]::WriteAllText($path, $text, [System.Text.UTF8Encoding]::new($false))
    Write-Ink "[ok] Saved $Format to $path" mint
    Write-Ink "[i] Repositories included  $($rows.Count)" steel
} else {
    $text
}
