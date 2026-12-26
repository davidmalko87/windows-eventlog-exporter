#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

# Runs the real script in a new process. Only the event log, the viewer and the pause at the end
# are replaced; functions win over cmdlets of the same name.

BeforeAll {
    function Invoke-Export {
        param([string]$Arguments = '', [string]$Events = '', [string]$Viewer = '', [string]$Culture = 'en-US', [string]$Target = 'out')
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $null = New-Item -ItemType Directory -Path $folder
        Copy-Item -Path (Join-Path $PSScriptRoot '../script.ps1') -Destination $folder
        $start = Join-Path $folder 'start.ps1'
        Set-Content -Path $start -Value @(
            "[System.Threading.Thread]::CurrentThread.CurrentCulture = '$Culture'"
            '$global:calls = Join-Path $PSScriptRoot "calls.txt"'
            'function global:New-Entry($Level, $Message, $Values) {'
            '    [PSCustomObject]@{ TimeCreated = [datetime]"2023-03-05T10:11:12"; Level = $Level; ProviderName = "Service Control Manager"'
            '                       Id = 7034; Message = $Message; Properties = @($Values | ForEach-Object { [PSCustomObject]@{ Value = $_ } }) }'
            '}'
            'function global:Get-WinEvent {'
            '    [CmdletBinding()] param([hashtable]$FilterHashtable)'
            '    $log = $FilterHashtable.LogName'
            '    Add-Content -Path $global:calls -Value "query $log levels=$($FilterHashtable.Level -join ",") since=$($FilterHashtable.StartTime.ToString("yyyy-MM-dd HH:mm", [cultureinfo]::InvariantCulture))"'
            "    $Events"
            '}'
            'function global:Invoke-Item { param($LiteralPath) Add-Content -Path $global:calls -Value "open $(Split-Path $LiteralPath -Leaf)"; ' + $Viewer + ' }'
            'function global:Start-Sleep { Add-Content -Path $global:calls -Value "pause" }'
            "& (Join-Path `$PSScriptRoot 'script.ps1') -OutputPath (Join-Path `$PSScriptRoot '$Target') $Arguments"
            'exit $LASTEXITCODE'
        )
        $engine = (Get-Process -Id $PID).Path
        $output = & $engine -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $start
        $exitCode = $LASTEXITCODE
        $read = { param($Name) $file = Join-Path $folder $Name; if (Test-Path -LiteralPath $file) { Get-Content -LiteralPath $file -Raw } else { '' } }
        [PSCustomObject]@{
            ExitCode = $exitCode; Output = $output -join "`n"; Calls = & $read 'calls.txt'
            System = & $read "$Target/system-log.txt"; Application = & $read "$Target/application-log.txt"
        }
    }
}

Describe 'The exported files' {

    It 'hold the complete message, the year, the level and the source' {
        $run = Invoke-Export -Events 'New-Entry 2 ("The service terminated. " + "x" * 300 + " END`r`nSecond line"); New-Entry 3 "Disk almost full"; New-Entry 1 "Power lost"'
        $run.ExitCode | Should -Be 0
        foreach ($text in $run.System, $run.Application) {
            $text | Should -Match 'x{300} END'
            $text | Should -Match 'Second line'
            $text | Should -Match '2023-03-05 10:11:12'
            $text | Should -Match 'Service Control Manager'
            $text | Should -Match '7034'
            foreach ($level in 'Critical', 'Error', 'Warning') { $text | Should -Match "Level\s+: $level" }
        }
        $run.Output | Should -Match 'system-log.txt \(3 entries\)'
        $run.Calls  | Should -Match 'open system-log.txt'
        $run.Calls  | Should -Match 'open application-log.txt'
    }

    It 'come from both logs and leave information entries out' {
        $run = Invoke-Export -Events 'New-Entry 2 "x"'
        $run.Calls | Should -Match 'query System levels=1,2,3 since=2022-01-12 00:00'
        $run.Calls | Should -Match 'query Application levels=1,2,3 since=2022-01-12 00:00'
    }

    It 'show the raw values when Windows has no message text' {
        (Invoke-Export -Events 'New-Entry 2 $null @("disk0", 17)').System | Should -Match 'no text for this event\) disk0; 17'
    }

    It 'write the date the same way whatever the regional format is (<Culture>)' -TestCases @(
        @{ Culture = 'th-TH' }   # counts the years differently
        @{ Culture = 'fi-FI' }   # writes 10.11.12
    ) {
        param($Culture)
        $run = Invoke-Export -Culture $Culture -Events 'New-Entry 2 "x"'
        $run.System | Should -Match 'Time\s+: 2023-03-05 10:11:12'
        (Invoke-Export -Culture $Culture).System | Should -Match 'entries since 2022-01-12 00:00'
    }

    It 'can go to a folder whose name contains brackets' {
        $run = Invoke-Export -Target 'logs [1]' -Events 'New-Entry 2 "x"'
        $run.ExitCode | Should -Be 0
        $run.System   | Should -Match 'Message : x'
    }

    It 'say so when nothing was found' {
        $run = Invoke-Export -Events 'Write-Error "No events were found" -ErrorId "NoMatchingEventsFound"'
        $run.ExitCode | Should -Be 0
        $run.System   | Should -Match 'No critical, error or warning entries since 2022-01-12'
    }
}

Describe 'Failures' {

    It 'in one log do not stop the other, and the exit code is 1' {
        $run = Invoke-Export -Events 'if ($log -eq "System") { Write-Error "Access denied" } else { New-Entry 2 "from the other log" }'
        $run.ExitCode    | Should -Be 1
        $run.Output      | Should -Match 'ERROR: the System log could not be exported: Access denied'
        $run.Output      | Should -Not -Match 'System log saved to'
        $run.Output      | Should -Not -Match 'Script completed'
        $run.Calls       | Should -Not -Match 'open system-log.txt'
        $run.Calls       | Should -Match 'pause'   # time to read the error before the window closes
        $run.Application | Should -Match 'from the other log'
    }

    It 'to read one entry do not cost the others' {
        # What Get-WinEvent does: an error for the entry, then the entry with a standard sentence as its text.
        $run = Invoke-Export -Events 'New-Entry 2 "first"; Write-Error "no text for (%1)"; New-Entry 2 "Cannot retrieve"; New-Entry 2 "last"'
        $run.ExitCode | Should -Be 0
        foreach ($text in 'first', 'Cannot retrieve', 'last') { $run.System | Should -Match "Message : $text" }
        $run.Output   | Should -Match 'System: 1 entries are incomplete: no text for \(%1\)'
    }

    It 'that repeat without end stop the export of that log' {
        $run = Invoke-Export -Events 'if ($log -eq "System") { New-Entry 2 "x"; foreach ($i in 1..500) { Write-Error "log damaged $i" } }'
        $run.ExitCode | Should -Be 1
        $run.Output   | Should -Match 'ERROR: the System log could not be exported: log damaged 101'
    }

    It 'to create the folder end the script before it queries anything' {
        $run = Invoke-Export -Target 'start.ps1\logs'   # no folder can be created below a file
        $run.ExitCode | Should -Be 1
        $run.Output   | Should -Match 'ERROR'
        $run.Calls    | Should -Be ''
    }

    It 'to open a file are only a warning' {
        $run = Invoke-Export -Events 'New-Entry 2 "x"' -Viewer 'throw "no desktop"'
        $run.ExitCode | Should -Be 0
        $run.System   | Should -Match 'Error'
    }
}

Describe 'The start date' {

    It 'is read as <Expected> from <Value> on a computer set to <Culture>' -TestCases @(
        @{ Culture = 'en-US'; Value = "'2024-01-12'";                 Expected = '2024-01-12 00:00' }
        @{ Culture = 'en-GB'; Value = "'2024-01-12'";                 Expected = '2024-01-12 00:00' }
        @{ Culture = 'th-TH'; Value = "'2024-01-12'";                 Expected = '2024-01-12 00:00' }
        @{ Culture = 'en-GB'; Value = "'2024-01-12 08:30'";           Expected = '2024-01-12 08:30' }
        @{ Culture = 'en-GB'; Value = "'12/01/2024'";                 Expected = '2024-01-12 00:00' }
        @{ Culture = 'en-US'; Value = "'01/12/2024'";                 Expected = '2024-01-12 00:00' }
        @{ Culture = 'uk-UA'; Value = "'12.01.2024'";                 Expected = '2024-01-12 00:00' }
        @{ Culture = 'uk-UA'; Value = '([datetime]::new(2024,1,12))'; Expected = '2024-01-12 00:00' }
    ) {
        param($Culture, $Value, $Expected)
        $run = Invoke-Export -Arguments "-After $Value" -Culture $Culture -Events 'New-Entry 2 "x"'
        $run.Calls  | Should -Match "query System levels=1,2,3 since=$Expected"
        $run.Output | Should -Match 'Entries since 12 January 2024'
    }

    It 'is refused when it is no date' {
        $run = Invoke-Export -Arguments "-After 'yesterday'"
        $run.ExitCode | Should -Be 1
        $run.Calls    | Should -Be ''
        $run.Output   | Should -Match "ERROR: 'yesterday' is not a date"
    }
}

Describe 'Version' {

    It 'is the same in the script and the changelog' {
        $root = Join-Path $PSScriptRoot '..'
        $null = (Get-Content -Path (Join-Path $root 'script.ps1') -Raw) -match 'Version:\s+(\d+\.\d+\.\d+)'
        $version = [regex]::Escape($Matches[1])
        Get-Content -Path (Join-Path $root 'CHANGELOG.md') -Raw | Should -Match "## \[$version\]"
    }
}
