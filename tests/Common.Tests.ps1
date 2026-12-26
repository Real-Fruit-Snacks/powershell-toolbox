BeforeDiscovery {
    $scripts = Get-ChildItem -Path (Split-Path $PSScriptRoot -Parent) -Filter '*.ps1' | ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }
    # Test files too: 5.1 reads BOM-less UTF-8 as Windows-1252, and some of those bytes are quote characters.
    # Not offline\, which only the dev kit has: it holds third-party modules and a Python venv.
    $allPs = Get-ChildItem -Path (Split-Path $PSScriptRoot -Parent) -Include '*.ps1', '*.psd1' -Recurse |
        ForEach-Object { @{ Name = $_.FullName.Substring((Split-Path $PSScriptRoot -Parent).Length + 1); Path = $_.FullName } } |
        Where-Object { $_.Name -notmatch '^offline[\\/]' }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $all = Get-ChildItem -Path $RepoRoot -Filter '*.ps1'
    function Get-CommonBlock ([string] $Path) {
        $text = [IO.File]::ReadAllText($Path) -replace '\r\n', "`n"
        $m = [regex]::Match($text, '(?s)#region rfs-common.*?#endregion rfs-common')
        if ($m.Success) { $m.Value } else { $null }
    }
}

Describe 'Every script' {
    It '<Name> parses' -ForEach $scripts {
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }

    It '<Name> is ASCII only, so Windows PowerShell 5.1 reads it the same without a BOM' -ForEach $allPs {
        $bytes = [IO.File]::ReadAllBytes($Path)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It '<Name> uses an approved verb' -ForEach $scripts {
        $verb = ($Name -replace '\.ps1$', '') -split '-' | Select-Object -First 1
        Get-Verb -Verb $verb | Should -Not -BeNullOrEmpty
    }

    It '<Name> has a synopsis and at least one example' -ForEach $scripts {
        $help = Get-Help $Path -Full
        "$($help.Synopsis)" | Should -Not -BeLike "*$Name*"
        "$($help.description.Text)" | Should -Not -BeNullOrEmpty
        @($help.examples.example).Count | Should -BeGreaterThan 0
    }

    It '<Name> carries the shared rfs-common block' -ForEach $scripts {
        Get-CommonBlock $Path | Should -Not -BeNullOrEmpty
    }

    It '<Name> prints help and version before looking for gh' -ForEach $scripts {
        & $Path -Version | Should -BeExactly "$([IO.Path]::GetFileNameWithoutExtension($Name)) v1.3.0"
        & $Path -Help | Should -Match ([regex]::Escape($Name))
    }

    It 'all carry the same rfs-common block' {
        $blocks = @($all | ForEach-Object { Get-CommonBlock $_.FullName } | Sort-Object -Unique)
        $blocks.Count | Should -Be 1
    }

    It '<What> pass PSScriptAnalyzer' -Skip:(-not (Get-Module -ListAvailable PSScriptAnalyzer)) -ForEach @(
        @{ What = 'the scripts'; Folder = '.'; Recurse = $false; Settings = 'PSScriptAnalyzerSettings.psd1' }
        @{ What = 'the tools'; Folder = 'tools'; Recurse = $true; Settings = 'PSScriptAnalyzerSettings.psd1' }
        @{ What = 'the tests'; Folder = 'tests'; Recurse = $true; Settings = 'tests/PSScriptAnalyzerSettings.psd1' }
    ) {
        $found = Invoke-ScriptAnalyzer -Path (Join-Path $RepoRoot $Folder) -Recurse:$Recurse -Settings (Join-Path $RepoRoot $Settings)
        $found | ForEach-Object { "$($_.ScriptName):$($_.Line) $($_.RuleName) $($_.Message)" } | Should -BeNullOrEmpty
    }
}

Describe 'Write-Ink' {
    BeforeAll {
        Invoke-Expression (Import-ScriptFunction -Path (Join-Path $RepoRoot 'Get-RepoList.ps1') -Name 'Write-Ink')
    }
    AfterEach { Remove-Item Env:NO_COLOR, Env:RFS_THEME -ErrorAction SilentlyContinue }

    It 'writes plain text when NO_COLOR is set' {
        $env:NO_COLOR = '1'
        $record = Write-Ink 'ok' mint 6>&1
        $record.MessageData.Message | Should -BeExactly 'ok'
        $record.MessageData.Message | Should -Not -Match ([char]27)
        $record.MessageData.ForegroundColor | Should -Not -Be 'Green'
    }

    It 'uses Mint on a dark terminal and plain text in a pipe' {
        $record = Write-Ink 'ok' mint 6>&1
        if ([Console]::IsOutputRedirected -or $env:TERM -eq 'dumb' -or $env:NO_COLOR) {
            $record.MessageData.Message | Should -BeExactly 'ok'
        } elseif ($Host.UI.SupportsVirtualTerminal) { $record.MessageData.Message | Should -Match '38;2;61;220;151m' }
        else { $record.MessageData.ForegroundColor | Should -Be 'Green' }
    }

    It 'honors the light theme without coloring redirected text' {
        $env:RFS_THEME = 'Dayshift'
        $record = Write-Ink 'ok' mint 6>&1
        if ([Console]::IsOutputRedirected -or $env:TERM -eq 'dumb' -or $env:NO_COLOR) {
            $record.MessageData.Message | Should -BeExactly 'ok'
        } elseif ($Host.UI.SupportsVirtualTerminal) { $record.MessageData.Message | Should -Match '38;2;18;114;71m' }
        else { $record.MessageData.ForegroundColor | Should -Be 'DarkGreen' }
    }

    It 'keeps untrusted terminal text to one line without escape characters' {
        $env:NO_COLOR = '1'
        $record = Write-Ink "a`n$([char]27)[1m" steel 6>&1
        $record.MessageData.Message | Should -BeExactly 'a  [1m'
    }

    It 'rejects inks outside the palette' {
        { Write-Ink 'x' red } | Should -Throw
    }
}

Describe 'Projects folder' {
    BeforeAll {
        $listScript = Join-Path $RepoRoot 'Get-RepoList.ps1'
        Invoke-Expression (Import-ScriptFunction -Path $listScript -Name 'Get-ProjectsDir')
        Invoke-Expression (Import-ScriptFunction -Path $listScript -Name 'Resolve-OutputPath')
    }
    AfterEach { Remove-Item Env:RFS_PROJECTS -ErrorAction SilentlyContinue }

    It 'defaults to Projects in the user profile' {
        Remove-Item Env:RFS_PROJECTS -ErrorAction SilentlyContinue
        Get-ProjectsDir | Should -Be (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Projects')
    }

    It 'follows RFS_PROJECTS when set' {
        $env:RFS_PROJECTS = Join-Path $TestDrive 'elsewhere'
        Get-ProjectsDir | Should -Be (Join-Path $TestDrive 'elsewhere')
    }

    It 'puts a relative output path in the projects folder and creates it' {
        $env:RFS_PROJECTS = Join-Path $TestDrive 'new-projects'
        $path = Resolve-OutputPath 'sub/out.md'
        $path | Should -Be ([IO.Path]::GetFullPath((Join-Path $TestDrive 'new-projects/sub/out.md')))
        Test-Path (Join-Path $TestDrive 'new-projects/sub') | Should -BeTrue
    }

    It 'leaves an absolute output path alone' {
        $env:RFS_PROJECTS = Join-Path $TestDrive 'unused'
        $abs = Join-Path $TestDrive 'abs/out.md'
        Resolve-OutputPath $abs | Should -Be $abs
        Test-Path (Join-Path $TestDrive 'unused') | Should -BeFalse
    }
}

Describe 'Invoke-Gh' {
    BeforeAll {
        Invoke-Expression (Import-ScriptFunction -Path (Join-Path $RepoRoot 'Get-RepoList.ps1') -Name 'Invoke-Gh')
        $log = Join-Path $TestDrive 'gh.log'
        Enter-StubGh -LogPath $log
        function Invoke-Program ([int] $Code) {
            # A real program that writes to both streams and ends with this code.
            if ($env:OS -eq 'Windows_NT') { cmd /c "echo a note 1>&2& echo another 1>&2& echo answer& exit $Code" }
            else { sh -c "echo a note >&2; echo another >&2; echo answer; exit $Code" }
        }
    }
    AfterAll { Exit-StubGh }

    It 'returns stdout and exit code 0' {
        $r = Invoke-Gh @('auth', 'status')
        $r.ExitCode | Should -Be 0
        $r.Out | Should -Match 'Token scopes'
    }

    It 'keeps stderr apart and does not throw under ErrorActionPreference Stop' {
        $ErrorActionPreference = 'Stop'
        $env:RFS_TEST_FAIL = 'list'
        $r = Invoke-Gh @('repo', 'list')
        $r.ExitCode | Should -Be 1
        $r.Err | Should -Match '404'
        $r.Out | Should -BeNullOrEmpty
        $ErrorActionPreference | Should -Be 'Stop'
    }

    It 'takes an error of a function named gh for a failure, <When>' -ForEach @(
        @{ When = 'after a program that worked'; Before = 0 }
        @{ When = 'when no program ran before'; Before = $null }
    ) {
        Set-StrictMode -Version Latest
        function gh { Write-Error 'API failure' }
        if ($null -eq $Before) { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue }
        else { $global:LASTEXITCODE = $Before }
        $result = Invoke-Gh @('api', 'x')
        $result.ExitCode | Should -Be 1
        $result.Err | Should -Be 'API failure'
    }

    It 'takes it for a failure with the global preference on <Preference> too, and leaves that and $Error alone' -ForEach @(
        @{ Preference = 'SilentlyContinue' }, @{ Preference = 'Stop' }
    ) {
        # As from a module or a closure: this function does not see the preference that Invoke-Gh sets for itself.
        Set-Item function:gh (New-Module { }).NewBoundScriptBlock({ Write-Error 'API failure' })
        (Get-Command gh).CommandType | Should -Be 'Function'
        $saved = $global:ErrorActionPreference
        Write-Error 'from before' -ErrorAction SilentlyContinue
        $errors = @($global:Error)
        try {
            $global:ErrorActionPreference = $Preference
            $result = Invoke-Gh @('api', 'x')
            $after = $global:ErrorActionPreference
            $errorsAfter = @($global:Error)
        } finally {
            $global:ErrorActionPreference = $saved
        }
        $result.ExitCode | Should -Be 1
        $result.Err | Should -Be 'API failure'
        $after | Should -Be $Preference
        $errorsAfter.Count | Should -Be $errors.Count
        "$($errorsAfter[0])" | Should -Be 'from before'
    }

    It 'takes it for a failure when the module of the function has <Preference> as its own preference, <When>' -ForEach @(
        @{ Preference = 'SilentlyContinue'; When = 'set in a module' }
        @{ Preference = 'Stop'; When = 'set in a module' }
        @{ Preference = 'SilentlyContinue'; When = 'copied into a closure' }
        @{ Preference = 'Stop'; When = 'copied into a closure' }
        @{ Preference = 'SilentlyContinue'; When = 'behind two aliases' }
        @{ Preference = 'Stop'; When = 'behind two aliases' }
    ) {
        $module = if ($When -eq 'copied into a closure') {
            $ErrorActionPreference = $Preference
            { }.GetNewClosure().Module
        } else {
            New-Module { param($Value) $ErrorActionPreference = $Value } -ArgumentList $Preference
        }
        $ErrorActionPreference = 'Continue'
        $name = if ($When -eq 'behind two aliases') { 'Invoke-OtherGh' } else { 'gh' }
        Set-Item "function:$name" $module.NewBoundScriptBlock({ Write-Error 'API failure' })
        if ($name -ne 'gh') {
            Set-Alias other-gh $name
            Set-Alias gh other-gh
        }
        (& $module { $ErrorActionPreference }) | Should -Be $Preference
        $result = Invoke-Gh @('api', 'x')
        $result.ExitCode | Should -Be 1
        $result.Err | Should -Be 'API failure'
        (& $module { $ErrorActionPreference }) | Should -Be $Preference
    }

    It 'takes it for a failure in the first call too, which loads the module of the function, with <Preference> as its preference' -ForEach @(
        @{ Preference = 'SilentlyContinue' }, @{ Preference = 'Stop' }
    ) {
        $folder = New-Item (Join-Path $TestDrive "$Preference/GhModule") -ItemType Directory
        Set-Content (Join-Path $folder 'GhModule.psm1') @"
`$ErrorActionPreference = '$Preference'
function Invoke-ModuleGh { Write-Error 'API failure' }
Export-ModuleMember -Function Invoke-ModuleGh
"@
        $saved = $env:PSModulePath
        try {
            $env:PSModulePath = "$(Split-Path $folder)$([IO.Path]::PathSeparator)$saved"
            Set-Alias gh Invoke-ModuleGh
            Get-Module GhModule | Should -BeNullOrEmpty
            $result = Invoke-Gh @('auth', 'status')
            Get-Module GhModule | Should -Not -BeNullOrEmpty
        } finally {
            $env:PSModulePath = $saved
            Remove-Module GhModule -ErrorAction Ignore
        }
        $result.ExitCode | Should -Be 1
        $result.Err | Should -Be 'API failure'
    }

    It 'works without a global preference and does not make one' {
        Set-StrictMode -Version Latest
        $ErrorActionPreference = 'Stop'
        Set-Item function:gh (New-Module { }).NewBoundScriptBlock({ Write-Error 'API failure' })
        $saved = Get-Variable ErrorActionPreference -Scope Global
        try {
            Remove-Variable ErrorActionPreference -Scope Global
            $result = Invoke-Gh @('api', 'x')
            $after = Get-Variable ErrorActionPreference -Scope Global -ErrorAction Ignore
        } finally {
            Set-Variable ErrorActionPreference $saved.Value -Scope Global
        }
        $result.ExitCode | Should -Be 1
        $result.Err | Should -Be 'API failure'
        $after | Should -BeNullOrEmpty
    }

    It 'takes an error with the id <Id> for a failure' -ForEach @(@{ Id = 'NativeCommandError' }, @{ Id = 'NativeCommandErrorFromWrapper' }) {
        function gh { Write-Error 'API failure' -ErrorId $Id }
        (Invoke-Gh @('api', 'x')).ExitCode | Should -Be 1
    }

    It 'keeps to the message of the program when PowerShell adds one about the exit code' {
        $PSNativeCommandUseErrorActionPreference = $true
        function gh { Invoke-Program 4 }
        $result = Invoke-Gh @('api', 'x')
        $result.ExitCode | Should -Be 4
        @($result.Err -split '\n').Trim() | Should -Be 'a note', 'another'
    }

    It 'gives the reason of PowerShell when a program fails without a word' -Skip:(-not (Test-Path variable:global:PSNativeCommandUseErrorActionPreference)) {
        $PSNativeCommandUseErrorActionPreference = $true
        function gh { if ($env:OS -eq 'Windows_NT') { cmd /c 'exit 4' } else { sh -c 'exit 4' } }
        $result = Invoke-Gh @('api', 'x')
        $result.ExitCode | Should -Be 4
        $result.Err | Should -Match 'non-zero exit code: 4'
    }

    It 'does not hide the variable that a function named gh reads' {
        $command = 'answer'
        function gh { $command }
        (Invoke-Gh @('api', 'x')).Out | Should -Be 'answer'
    }

    It 'takes no exit code from before the call' {
        function gh { 'answer' }
        $global:LASTEXITCODE = 23
        $result = Invoke-Gh @('api', 'x')
        $result.ExitCode | Should -Be 0
        $result.Out | Should -Be 'answer'
    }

    It 'goes by the exit code <Code> of a program, whatever it writes to stderr' -ForEach @(@{ Code = 0 }, @{ Code = 4 }) {
        function gh { Invoke-Program $Code }
        $result = Invoke-Gh @('api', 'x')
        $result.ExitCode | Should -Be $Code
        $result.Out.Trim() | Should -Be 'answer'
        $result.Err | Should -Match 'a note'
    }
}

Describe 'ConvertFrom-GhJson' {
    BeforeAll {
        Invoke-Expression (Import-ScriptFunction -Path (Join-Path $RepoRoot 'Get-RepoList.ps1') -Name 'ConvertFrom-GhJson')
    }

    It 'emits one object per array element' {
        $items = @(ConvertFrom-GhJson '[{"a":1},{"a":2},{"a":3}]')
        $items.Count | Should -Be 3
        $items[1].a | Should -Be 2
    }

    It 'does the same when ConvertFrom-Json hands back the array as one object, as Windows PowerShell 5.1 does' {
        Mock ConvertFrom-Json { , @([pscustomobject]@{ a = 1 }, [pscustomobject]@{ a = 2 }) }
        $items = @(ConvertFrom-GhJson '[{"a":1},{"a":2}]')
        $items.Count | Should -Be 2
        $items[0].a | Should -Be 1
    }

    It 'emits nothing for an empty array or empty text' {
        @(ConvertFrom-GhJson '[]').Count | Should -Be 0
        @(ConvertFrom-GhJson '').Count | Should -Be 0
    }

    It 'is the only place the scripts parse JSON' {
        foreach ($f in Get-ChildItem -Path $RepoRoot -Filter '*.ps1') {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'ConvertFrom-Json' }, $true)
            foreach ($c in $calls) {
                $fn = $c.Parent
                while ($fn -and $fn -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $fn.Parent }
                "$($f.Name):$($c.Extent.StartLineNumber) in $(if ($fn) { $fn.Name } else { 'script body' })" | Should -BeLike '* in ConvertFrom-GhJson'
            }
        }
    }
}
