<#
.SYNOPSIS
    Retrieves Windows Event Log errors and warnings and opens them for review.

.DESCRIPTION
    Queries the System and Application Windows Event Logs for Critical, Error and Warning
    entries after a specified date, exports them with their complete message to text files,
    and opens each file automatically for immediate review.

    Exit codes: 0 = both files were written, 1 = at least one log could not be exported.

.PARAMETER After
    The start date from which to retrieve log entries: yyyy-MM-dd or 'yyyy-MM-dd HH:mm'.
    Any other notation is read the way Windows writes dates on this computer. The date in
    use is shown at the start. Defaults to 2022-01-12.

.PARAMETER OutputPath
    Directory where the result files will be saved. Defaults to the current
    user's Downloads folder.

.EXAMPLE
    .\script.ps1
    Runs with default settings (logs after 2022-01-12, saved to Downloads).

.EXAMPLE
    .\script.ps1 -After "2024-01-01" -OutputPath "C:\Logs"
    Retrieves logs after January 1 2024 and saves them to C:\Logs.

.EXAMPLE
    .\script.ps1 -After (Get-Date).AddDays(-7)
    Retrieves the logs of the last seven days.

.NOTES
    Author:   David Malko
    Date:     2026-12-25
    Version:  1.1.0
    Requires: Windows PowerShell 5.1 or PowerShell 7, on Windows.
    Reading event logs requires appropriate permissions.
#>

[CmdletBinding()]
param (
    [object]$After = '2022-01-12',
    [string]$OutputPath = "$env:USERPROFILE\Downloads"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-StartDate {
    # A [datetime] parameter would read 12.01.2024 as 1 December on every computer.
    param([object]$Value)
    if ($Value -is [datetime]) { return $Value }
    $text = "$Value".Trim()
    $date = [datetime]::MinValue
    $none = [System.Globalization.DateTimeStyles]::None
    $iso  = [string[]]('yyyy-MM-dd', 'yyyy-MM-dd HH:mm', 'yyyy-MM-dd HH:mm:ss', 'yyyy-MM-ddTHH:mm:ss')
    if ([datetime]::TryParseExact($text, $iso, [cultureinfo]::InvariantCulture, $none, [ref]$date)) { return $date }
    if ([datetime]::TryParse($text, [cultureinfo]::CurrentCulture, $none, [ref]$date)) { return $date }
    throw "'$text' is not a date. Use yyyy-MM-dd, for example 2024-01-31."
}

function Export-EventLogEntry {
    # Writes the critical, error and warning entries of one log to a file and returns their number.
    param([string]$LogName, [datetime]$Start, [string]$Path)

    $levelNames = @{ 1 = 'Critical'; 2 = 'Error'; 3 = 'Warning' }
    $invariant = [cultureinfo]::InvariantCulture
    $filter = @{ LogName = $LogName; Level = 1, 2, 3; StartTime = $Start }
    $problems = New-Object -TypeName System.Collections.ArrayList
    $inARow = 0
    # Not -ErrorAction Stop: Get-WinEvent reports an error for each entry whose text Windows cannot
    # build, and one of them would cost all the others.
    $entries = @(Get-WinEvent -FilterHashtable $filter -ErrorAction Continue 2>&1 | ForEach-Object {
        if ($_ -isnot [System.Management.Automation.ErrorRecord]) { $inARow = 0; $_ }
        elseif ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') {   # "nothing found" is an error too
            $null = $problems.Add($_)
            $inARow++
            if ($inARow -gt 100) { throw $_ }   # a damaged log can repeat the same error without end
        }
    })
    if ($problems.Count -gt 0) {
        if ($entries.Count -eq 0) { throw $problems[0] }
        Write-Warning "$($LogName): $($problems.Count) entries are incomplete: $($problems[0].Exception.Message)"
    }

    if ($entries.Count -eq 0) {
        "No critical, error or warning entries since $($Start.ToString('yyyy-MM-dd HH:mm', $invariant))." |
            Out-File -LiteralPath $Path -Encoding utf8
        return 0
    }

    # As a list: a table cuts every message at the width of the window.
    $entries | Select-Object -Property @(
        @{ Name = 'Time'; Expression = { $_.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss', $invariant) } }
        @{ Name = 'Level'; Expression = { $levelNames[[int]$_.Level] } }
        @{ Name = 'Source'; Expression = { $_.ProviderName } }
        @{ Name = 'EventID'; Expression = { $_.Id } }
        @{ Name = 'Message'; Expression = {
            if ($_.Message) { $_.Message }
            else { "(Windows has no text for this event) $(@($_.Properties | ForEach-Object { $_.Value }) -join '; ')" }
        } }
    ) | Format-List | Out-File -LiteralPath $Path -Encoding utf8 -Width 4096
    return $entries.Count
}

try {
    $start = ConvertTo-StartDate -Value $After

    # Ensure the output directory exists. Without -Force, which hides the error if it cannot be created.
    if (-not (Test-Path -LiteralPath $OutputPath)) {
        New-Item -ItemType Directory -Path $OutputPath | Out-Null
    }
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

Write-Host 'Script started...' -ForegroundColor Blue
Write-Host "Entries since $($start.ToString('d MMMM yyyy HH:mm', [cultureinfo]::InvariantCulture))" -ForegroundColor Blue

$failed = $false
foreach ($log in @{ Name = 'System'; File = 'system-log.txt' }, @{ Name = 'Application'; File = 'application-log.txt' }) {
    $path = Join-Path $OutputPath $log.File
    Write-Host "Retrieving $($log.Name) log entries..." -ForegroundColor Blue
    try {
        $count = Export-EventLogEntry -LogName $log.Name -Start $start -Path $path
    }
    catch {
        Write-Host "ERROR: the $($log.Name) log could not be exported: $($_.Exception.Message)" -ForegroundColor Red
        $failed = $true
        continue
    }
    Write-Host "$($log.Name) log saved to: $path ($count entries)" -ForegroundColor Green

    # Without a desktop (SSH, scheduled task) there is nothing to open the file with.
    try { Invoke-Item -LiteralPath $path }
    catch { Write-Warning "Cannot open ${path}: $($_.Exception.Message)" }
}

if ($failed) { Write-Host 'Script finished with errors.' -ForegroundColor Red }
else { Write-Host 'Script completed.' -ForegroundColor Yellow }
# The window of "Run with PowerShell" closes with the script; leave time to read it, errors above all.
Start-Sleep -Seconds 5
if ($failed) { exit 1 }
exit 0
