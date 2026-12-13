<#
.SYNOPSIS
    Launcher for the NOVA ICAC VECTOR Windows triage suite.

.DESCRIPTION
    Can launch the application by using the '.\run-triage.cmd' command and
    passing the parameters as normal.  This will ensure that the script is
    run with the '-NoProfile' option.

.PARAMETER Gui
    Add this switch to run a GUI version of this application interface.

.PARAMETER Operator
    Alias: '-Op'
    Examiner's name (required unless -Gui).

.PARAMETER Agency
    Alias: '-A'
    Agency name (optional).

.PARAMETER CaseNumber
    Alias: '-CN'
    Case number (required unless -Gui).

.PARAMETER CaseFile
    Optional JSON file holding Operator, Agency and CaseNumber, so they
    stay off the command line.

.PARAMETER Modules
    Alias: '-Mods'
    A comma-separated list of module names or 3-digit prefixes, e.g.:
    '001','003','010_Internet'.

.PARAMETER RunEdd
    Alias: '-Edd'
    Add this switch to run the Encrypted Disk Detector on the examined
    machine to search for partitions that may be encrypted.

.PARAMETER GetProcesses
    Alias: '-Proc'
    Add this switch to run MAGNET Process Capture to save the processes
    that are currently running on the examined machine.

.PARAMETER CaptureRam
    Alias: '-Ram'
    Add this switch to capture the RAM of the examined computer.

.PARAMETER Archive
    Alias: '-Zip'
    Add this switch to create a .zip file of the results once the scan
    is complete.

.PARAMETER OutputRoot
    Alias: '-Out'
    Folder in which the case folder is created (no trailing backslash).
    Default: the toolkit folder.

.PARAMETER DryRun
    Validate the options, print what would run, and exit without collecting
    anything.

.NOTES
    Exit codes:
        0 = completed,
        1 = completed with logged errors,
        2 = could not start (not admin, bad parameters, module load failed),
        3 = unexpected fatal error.

.EXAMPLE
    .\run-triage.ps1

.EXAMPLE
    .\run-triage.cmd -GUI

.EXAMPLE
    run-triage.cmd -DryRun [-Operator|-Op [str]] [-Agency|-A [str]] `
        [-CaseNumber|-CN [str|int]] [-Modules|-Mods [str|list]] [-RunEdd|-Edd] `
        [-GetProcesses|-Proc] [-CaptureRam|-Ram] [-Archive|-Zip] `
        [-OutputRoot|-Out [str]]

.EXAMPLE
    run-triage.cmd -DryRun -Op 'SA John Doe' -A 'Example PD' -CN '12345' `
        -Edd -Proc -Ram -Zip -Modules '001','002','003"

.EXAMPLE
    run-triage.cmd -Operator 'SA John Doe' -Agency 'Example PD' -CaseNumber  `
        '12345' [-RunEdd|-Edd] [-GetProcesses|-Proc] [-CaptureRam|-Ram] `
        [-Archive|-Zip] -Modules all

.EXAMPLE
    .\run-triage.ps1 -Operator 'SA John Doe' -Agency 'Example PD' -CaseNumber `
        '2026-12345' -CaptureRam -Archive -Modules ('006_Prefetch', `
        '010_Internet')

.LINK
    https://github.com/LongRangeBehaviorModificationSpecialist/WindowsTriageScript
#>

[CmdletBinding()]
param(
    [switch]$Gui,

    [Alias('Op')]
    [string]$Operator,

    [Alias('A')]
    [string]$Agency = "",

    [Alias('CN')]
    [string]$CaseNumber,

    [string]$CaseFile,

    [Alias('Mods')]
    [string[]]$Modules = @('all'),

    [Alias('Edd')]
    [switch]$RunEdd,

    [Alias('Proc')]
    [switch]$GetProcesses,

    [Alias('Ram')]
    [switch]$CaptureRam,

    [Alias('Zip')]
    [switch]$Archive,

    [Alias('Out')]
    [string]$OutputRoot,

    [switch]$DryRun
)

$ErrorActionPreference = [System.Management.Automation.ActionPreference]::Continue

$ComputerName = $env:COMPUTERNAME

function ConvertTo-YesNo {
    param(
        [string]$Value
    )

    switch -Regex ("$Value".Trim()) {
        "^(y|yes|true|1)$" { return $true }
        "^(n|no|false|0)$" { return $false }
        # For values that are not understood
        default { return $null }
    }
}

function Show-Usage {
    Write-Host @"

Usage:
    run-triage.cmd -Operator <name> -CaseNumber <number> [options]

Options (Y/N values default to N):
    -Agency <name>         Agency name
    -Modules <list>        all (default) or e.g. '001','003','010_Internet'
    -RunEdd|-Edd           Encrypted Disk Detector
    -GetProcesses|-Proc    Magnet Process Capture
    -CaptureRam|-Ram       Magnet RAM Capture
    -Archive|-Zip          Zip the case folder when finished
    -OutputRoot <folder>   Where to create the case folder (no trailing backslash)
    -CaseFile <file.json>  Read Operator, Agency and CaseNumber from a file
    -DryRun                Check the options and show the plan; collect nothing
    -Gui                   Use the graphical interface

Example:
        run-triage.cmd -Operator '<Name>' -Agency '<Agency>' -CaseNumber '<12345>'
        [-RunEdd|-Edd] [-GetProcesses|-Proc] [-CaptureRam|-Ram] [-Archive|-Zip]
        -Modules [<all>|'001_Device','003_Network'[etc...]]

"@
}

# Load the toolkit and its configuration
try {
    Import-Module -Name (
        Join-Path `
            -Path $PSScriptRoot `
            -ChildPath 'modules\triage.psd1') `
            -Force `
            -ErrorAction Stop
    $null       = Get-TriageConfig
    $AllModules = @(Get-TriageConfig -Key 'Modules')
}
catch {
    Write-Host "CRITICAL: cannot load the triage module => $( $_.Exception.Message )" -ForegroundColor Red
    exit 2
}

# Must be elevated (a dry run only checks the options, so it does not need to be)
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $IsAdmin -and -not $DryRun) {
    $AccessErrMsg = "CRITICAL ACCESS ERROR: This triage tool must be run as " +
            "Administrator."
    Show-Message -Message $AccessErrMsg -Level ERROR
    exit 2
}

# Validate everything and report ALL problems at once
$Problems = [System.Collections.Generic.List[string]]::new()

if ($CaseFile) {
    try {
        $Case = Get-Content `
            -LiteralPath $CaseFile `
            -Raw `
            -ErrorAction Stop |
            ConvertFrom-Json

        if (-not $PSBoundParameters.ContainsKey("Operator") -and $Case.Operator) {
            $Operator = [string]$Case.Operator
        }

        if (-not $PSBoundParameters.ContainsKey("Agency") -and $Case.Agency) {
            $Agency = [string]$Case.Agency
        }

        if (-not $PSBoundParameters.ContainsKey("CaseNumber") -and $Case.CaseNumber) {
            $CaseNumber = [string]$Case.CaseNumber
        }
    }
    catch {
        $Problems.Add(
            "Cannot read -CaseFile [ $CaseFile ] => $( $_.Exception.Message )"
        )
    }
}

if (-not $Gui) {
    if (-not $Operator) {
        $Problems.Add("-Operator is required.")
    }

    if (-not $CaseNumber) {
        $Problems.Add("-CaseNumber is required.")
    }
}

$Flags = [ordered]@{
    RunEdd       = $RunEdd
    GetProcesses = $GetProcesses
    CaptureRam   = $CaptureRam
    Archive      = $Archive
}

$Resolved = @{}

foreach ($Name in $Flags.Keys) {
    $B = ConvertTo-YesNo -Value $Flags[$Name]
    if ($null -eq $B) {
        $Problems.Add("-$Name must be Y or N (got '$( $Flags[$Name] )').")
    }
    else {
        $Resolved[$Name] = $B
    }
}

<#
Modules : 'all', full names, or 3-digit prefixes.
The config order decides the run order.
#>
$Tokens = @(($Modules -join ",") -split "[,;\s]+" | Where-Object { $_ })

if ($Tokens.Count -eq 0 -or $Tokens -contains "all") {
    $Selected = $AllModules
}
else {
    $Chosen = foreach ($Token in $Tokens) {
        $Hit = @($AllModules | Where-Object { $_ -eq $Token -or $_ -like ($Token + "_*") })

        if ($Hit.Count -eq 0) {
            $Problems.Add("Unknown module [ $Token ].  Valid : all, $( $AllModules -join ', ' )")
        }
        else {
            $Hit
        }
    }
    $Selected = @($AllModules | Where-Object { $_ -in $Chosen })
}

if ($OutputRoot -and -not (Test-Path -LiteralPath $OutputRoot -PathType Container)) {
    $Problems.Add("-OutputRoot does not exist [ $OutputRoot ]")
}

if ($Problems.Count -gt 0) {
    foreach ($Problem in $Problems) {
        Show-Message -Message $Problem -Level ERROR
    }
    Show-Usage
    exit 2
}

# Show exactly what will happen (the command line is also recorded in case_info.json)
if (-not $Gui) {
    Show-TriageBanner

    Show-Message -Message "Press [ENTER] to begin..." -MessageColor Green -NoTime
    Read-Host

    $YesNo = { param($b) if ($b) { 'YES' } else { 'NO' } }
    Show-Message -Message "---------------------------------------------------------" -NoTime
    Show-Message -Message "Operator        : $Operator" -NoTime
    Show-Message -Message "Agency          : $Agency" -NoTime
    Show-Message -Message "Case Number     : $CaseNumber" -NoTime
    Show-Message -Message "Modules         : $( $Selected -join ', ' )" -NoTime
    Show-Message -Message "EDD             : $( & $YesNo $RunEdd )" -NoTime
    Show-Message -Message "Process Capture : $( & $YesNo $GetProcesses )" -NoTime
    Show-Message -Message "RAM Capture     : $( & $YesNo $CaptureRam )" -NoTime
    Show-Message -Message "Create Archive  : $( & $YesNo $Archive )" -NoTime
    Show-Message -Message "---------------------------------------------------------`n" -NoTime
}

if ($DryRun) {
    $DryRunMsg = "DRY RUN ONLY => nothing was collected."
    Show-Message -Message $DryRunMsg -Level INFO -MessageColor DarkGreen
    exit 0
}

$Options = @{
    Operator     = $Operator
    Agency       = $Agency
    CaseNumber   = $CaseNumber
    Modules      = $Selected
    RunEdd       = $RunEdd
    GetProcesses = $GetProcesses
    CaptureRam   = $CaptureRam
    Archive      = $Archive
}

try {
    if ($Gui) {
        $Result = Get-Gui -OutputRoot $OutputRoot
        if (-not $Result) {
            exit 0
        }
    }
    else {
        Get-InitialSetup -OutputRoot $OutputRoot
        Disable-PSReadLineHistory
        Write-LaunchContext
        $ResultsFolderMsg = "Results folder => [ $global:ResultsFolder ]"
        Show-Message -Message $ResultsFolderMsg -Level INFO -AddToLog
        # The command that begins the actual scan
        $null = Invoke-DfirTriageScan -ResultsFolder $global:ResultsFolder @Options
        $Result = $global:TriageResult
    }
}
catch {
    $FatalErrMsg = "FATAL ERROR => $( $_.Exception.Message )"
    Show-Message -Message $FatalErrMsg -Level ERROR -AddToLog
    exit 3
}

if (-not $Result) {
    exit 3
}

exit $Result.ExitCode


#TODO -- Tooling. Add PSScriptAnalyzer and a few Pester tests with mocked collectors. Either would have caught most of the table above.
