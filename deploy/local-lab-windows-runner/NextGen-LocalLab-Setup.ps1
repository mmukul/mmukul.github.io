# NextGen Local Lab - one-click Windows setup
# Windows PowerShell 5.1 compatible. Downloads the maintained runner and course profile
# from this same deploy folder, then starts the existing approved provisioning workflow.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$DeployBase = 'https://nextgendevsecops.in/deploy/local-lab-windows-runner'
$SupabaseUrl = 'https://hkpvigvtdckxhmnsvdrh.supabase.co'
$ApiKey = 'sb_publishable_JlIrNdsEXgjikrh9F_YxYg_DBrgimoQ'
$Root = Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner'
$RunnerPath = Join-Path $Root 'NextGen-LocalLabRunner.ps1'
$ProfilePath = Join-Path $Root 'course-resource-profiles.json'

function Get-NextGenFile([string]$Url, [string]$Destination) {
    $temporary = $Destination + '.download'
    Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
    try {
        Start-BitsTransfer -Source $Url -Destination $temporary -ErrorAction Stop
    } catch {
        Invoke-WebRequest -Uri $Url -OutFile $temporary -UseBasicParsing -TimeoutSec 300
    }
    if (-not (Test-Path -LiteralPath $temporary -PathType Leaf) -or (Get-Item -LiteralPath $temporary).Length -lt 100) {
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
        throw "Download verification failed: $Url"
    }
    Move-Item -LiteralPath $temporary -Destination $Destination -Force
}

try {
    Write-Host ''
    Write-Host '==========================================' -ForegroundColor Cyan
    Write-Host '       NextGen DevSecOps AI' -ForegroundColor Cyan
    Write-Host '          Local Lab Setup' -ForegroundColor Cyan
    Write-Host '==========================================' -ForegroundColor Cyan
    Write-Host ''
    Write-Host 'This setup will verify or install VirtualBox, download the approved Rocky Linux image,' -ForegroundColor Gray
    Write-Host 'provision your assigned course VM, and connect this computer to the Student Portal.' -ForegroundColor Gray
    Write-Host 'Existing Local Lab VMs and disks will not be deleted.' -ForegroundColor Green
    Write-Host ''

    $EnrollmentCode = (Read-Host 'Enter the one-time connection code shown in the Student Portal').Trim()
    if ($EnrollmentCode -notmatch '^[a-f0-9]{36}$') { throw 'The connection code is invalid or incomplete. Start a new connection in the Student Portal.' }

    $VBoxManage = Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
    if (-not (Test-Path -LiteralPath $VBoxManage)) {
        Write-Host 'VirtualBox is not installed. The official Oracle installer will be downloaded and verified.' -ForegroundColor Yellow
        $consent = Read-Host 'Allow VirtualBox installation? (Y/N)'
        if ($consent -notmatch '(?i)^y(es)?$') { throw 'Setup cancelled. No installation was started.' }
    } else {
        $installedVersion = ((& $VBoxManage --version 2>$null | Select-Object -First 1) -join '').Trim()
        if (-not $installedVersion) { throw 'VirtualBox was found but its version could not be verified. Repair VirtualBox before retrying.' }
        Write-Host ("VirtualBox already installed and detected: " + $installedVersion) -ForegroundColor Green
    }

    New-Item -ItemType Directory -Path $Root -Force | Out-Null
    Write-Host ''
    Write-Host 'Preparing the Local Lab setup files...' -ForegroundColor Cyan
    Get-NextGenFile ($DeployBase + '/NextGen-LocalLabRunner.ps1') $RunnerPath
    Get-NextGenFile ($DeployBase + '/course-resource-profiles.json') $ProfilePath

    # The runner requests Windows UAC approval only if VirtualBox is absent.
    $env:NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED = '1'
    Write-Host 'Starting the Local Lab provisioning workflow...' -ForegroundColor Cyan
    & $RunnerPath -SupabaseUrl $SupabaseUrl -ApiKey $ApiKey -EnrollmentCode $EnrollmentCode
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "Local Lab runner exited with code $LASTEXITCODE." }

    Write-Host ''
    Write-Host 'Setup process completed. Check the Student Portal for the device connection and lab status.' -ForegroundColor Green
} catch {
    Write-Host ''
    Write-Host ('SETUP FAILED: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host ('Diagnostic log: ' + (Join-Path $Root 'runner-execution.log')) -ForegroundColor Yellow
    exit 1
} finally {
    $env:NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED = $null
}

Write-Host ''
Read-Host 'Press Enter to close'
