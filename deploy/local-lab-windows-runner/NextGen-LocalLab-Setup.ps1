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
$LogPath = Join-Path $Root 'setup-launcher.log'
$SetupFailed = $false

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


    $VBoxManage = Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
    if (-not (Test-Path -LiteralPath $VBoxManage)) {
        Write-Host 'VirtualBox is not installed. The official Oracle installer will be downloaded and verified.' -ForegroundColor Yellow
        $consent = Read-Host 'Allow VirtualBox installation? (Y/N)'
        if ($consent -notmatch '(?i)^y(es)?$') { throw 'Setup cancelled. No installation was started.' }
    } else {
        $installedVersion = ((& $VBoxManage --version 2>$null | Select-Object -First 1) -join '').Trim()
        if (-not $installedVersion) { throw 'VirtualBox was found but its version could not be verified. Repair VirtualBox before retrying.' }
        # Write directly to the console stream so the following prompt/output
        # cannot be appended to the VirtualBox version line by host rendering.
        [Console]::Out.WriteLine("VirtualBox already installed and detected: {0}" -f $installedVersion)
        [Console]::Out.WriteLine("")
        [Console]::Out.Flush()
    }

    # Ask for the enrollment code only after VirtualBox detection has completed.
    # This prevents Read-Host's trailing 'Student Portal:' prompt from being
    # appended to the VirtualBox version line in the Windows console.
    [Console]::Out.WriteLine('')
    [Console]::Out.WriteLine('DEVICE CONNECTION')
    [Console]::Out.Flush()
    $EnrollmentCode = (Read-Host 'Enter the one-time connection code shown in the Student Portal').Trim()
    if ($EnrollmentCode -notmatch '^[a-f0-9]{36}$') { throw 'The connection code is invalid or incomplete. Start a new connection in the Student Portal.' }

    New-Item -ItemType Directory -Path $Root -Force | Out-Null
    Write-Host ''
    Write-Host 'Preparing the Local Lab setup files...' -ForegroundColor Cyan
    Get-NextGenFile ($DeployBase + '/NextGen-LocalLabRunner.ps1') $RunnerPath
    Get-NextGenFile ($DeployBase + '/course-resource-profiles.json') $ProfilePath

    # The runner requests Windows UAC approval only if VirtualBox is absent.
    $env:NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED = '1'
    Write-Host ''
    Write-Host 'Refreshing this computer registration with the new one-time code...' -ForegroundColor Cyan
    Add-Content -LiteralPath $LogPath -Value ("[{0}] Fresh enrollment redemption requested; existing device identity and VM data will be retained." -f (Get-Date -Format o)) -Encoding UTF8
    Write-Host ''
    [Console]::Out.WriteLine('')
    [Console]::Out.WriteLine('Starting the Local Lab provisioning workflow...')
    [Console]::Out.Flush()
    # A newly generated Student Portal code must be redeemed even when this PC
    # already has a saved runner token. -ResetRegistration tells the runner to
    # bypass the stale token but retain the existing device ID and old token file
    # until the backend accepts the new code and a replacement token is saved.
    & $RunnerPath -SupabaseUrl $SupabaseUrl -ApiKey $ApiKey -EnrollmentCode $EnrollmentCode -ResetRegistration
    Write-Host ''
    Write-Host 'Setup process completed. Check the Student Portal for the device connection and lab status.' -ForegroundColor Green
    Add-Content -LiteralPath $LogPath -Value ("[{0}] Setup completed." -f (Get-Date -Format o)) -Encoding UTF8
} catch {
    $SetupFailed = $true
    $message = $_.Exception.Message
    Write-Host ''
    Write-Host '==========================================' -ForegroundColor Red
    Write-Host '             SETUP FAILED' -ForegroundColor Red
    Write-Host '==========================================' -ForegroundColor Red
    Write-Host $message -ForegroundColor Red
    Write-Host ''
    Write-Host ('Setup log: ' + $LogPath) -ForegroundColor Yellow
    Write-Host ('Runner log: ' + (Join-Path $Root 'runner-execution.log')) -ForegroundColor Yellow
    try {
        New-Item -ItemType Directory -Path $Root -Force | Out-Null
        Add-Content -LiteralPath $LogPath -Value ("[{0}] ERROR: {1}" -f (Get-Date -Format o), $message) -Encoding UTF8
        Add-Content -LiteralPath $LogPath -Value ("[{0}] DETAILS: {1}" -f (Get-Date -Format o), ($_ | Out-String)) -Encoding UTF8
    } catch {}
} finally {
    $env:NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED = $null
}

Write-Host ''
if ($SetupFailed) {
    Read-Host 'Setup stopped. Copy the error above or share the setup log. Press Enter to close'
    exit 1
} else {
    Read-Host 'Setup finished. Press Enter to close'
}
