# NextGen DevSecOps AI - Local Lab Runner v425
# Authenticated device runner. Installation remains gated by a server-approved package.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SupabaseUrl,
    [string]$EnrollmentCode,
    [string]$ApiKey,
    [switch]$ResetRegistration
)
$ErrorActionPreference = 'Stop'
$RunnerVersion = 'v425'
if (-not $ApiKey) { $ApiKey = $env:NEXTGEN_SUPABASE_ANON_KEY }
if (-not $ApiKey) { throw 'The public Supabase key is missing. Ask your trainer for the student setup command. Never use a service-role key.' }
$base = $SupabaseUrl.TrimEnd('/') + '/functions/v1/local-lab-runner'
function Invoke-RunnerApi([string]$Action, [hashtable]$Body, [string]$Token) {
    $headers = @{ apikey = $ApiKey }
    if ($Token) { $headers['x-runner-token'] = $Token }
    Invoke-RestMethod -Method Post -Uri $base -Headers $headers -ContentType 'application/json' -Body ($Body | ConvertTo-Json -Depth 8)
}
Write-Host ''
Write-Host 'NextGen DevSecOps AI - Local Lab Setup' -ForegroundColor Cyan
Write-Host 'Step 1 of 3: Checking this Windows computer...' -ForegroundColor Cyan
$secretDir = Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner'
New-Item -ItemType Directory -Force -Path $secretDir | Out-Null
$deviceFile = Join-Path $secretDir 'device-id.txt'
if (Test-Path $deviceFile) { $deviceId = (Get-Content $deviceFile -Raw).Trim() }
else { $deviceId = ([guid]::NewGuid().ToString('N') + '-' + $env:COMPUTERNAME).ToLowerInvariant(); Set-Content -Path $deviceFile -Value $deviceId -Encoding ASCII }
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1

# Detect an existing VirtualBox installation without changing the computer.
# Detection uses uninstall registry entries, known executable paths and VBoxManage.
$virtualBox = @{ installed = $false; version = $null; path = $null; detection = 'not_detected' }
$vbCandidates = @(
    (Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Oracle\VirtualBox\VBoxManage.exe')
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
$vbCommand = Get-Command 'VBoxManage.exe' -ErrorAction SilentlyContinue
if ($vbCommand -and $vbCommand.Source) { $vbCandidates += $vbCommand.Source }
$uninstallRoots = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$vbRegistry = foreach ($registryPath in $uninstallRoots) {
    Get-ItemProperty -Path $registryPath -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match '^Oracle VM VirtualBox' }
}
if ($vbRegistry) {
    foreach ($entry in $vbRegistry) {
        if ($entry.InstallLocation) {
            $candidate = Join-Path $entry.InstallLocation 'VBoxManage.exe'
            if (Test-Path -LiteralPath $candidate) { $vbCandidates += $candidate }
        }
    }
}
$vbCandidates = @($vbCandidates | Where-Object { $_ } | Select-Object -Unique)
if ($vbCandidates.Count -gt 0) {
    $virtualBox.installed = $true
    $virtualBox.path = $vbCandidates[0]
    try {
        $versionOutput = & $virtualBox.path --version 2>$null
        if ($LASTEXITCODE -eq 0 -and $versionOutput) { $virtualBox.version = ([string]$versionOutput).Trim() }
    } catch { }
    if (-not $virtualBox.version -and $vbRegistry) { $virtualBox.version = [string]$vbRegistry[0].DisplayVersion }
    $virtualBox.detection = 'installed'
    Write-Host ('PASS: VirtualBox is detected and its prerequisite is satisfied{0}.' -f $(if ($virtualBox.version) { ' (version ' + $virtualBox.version + ')' } else { '' })) -ForegroundColor Green
} elseif ($vbRegistry) {
    $virtualBox.detection = 'registry_entry_without_executable'
    Write-Host 'CHECK: VirtualBox appears in Windows installed-apps, but VBoxManage.exe was not found. Repair or verify the installation before provisioning.' -ForegroundColor Yellow
} else {
    Write-Host 'INFO: VirtualBox is not installed. Lab installation has not started; the approved installer must install this prerequisite.' -ForegroundColor Yellow
}
$checks = @(
    @{ name='Windows 10 or 11'; passed=($os.Caption -match 'Windows 10|Windows 11'); detail=$os.Caption },
    @{ name='64-bit Windows'; passed=([Environment]::Is64BitOperatingSystem); detail=$os.OSArchitecture },
    @{ name='At least 8 GB RAM'; passed=([double]$cs.TotalPhysicalMemory -ge 8GB); detail=('{0:N1} GB' -f ($cs.TotalPhysicalMemory/1GB)) },
    @{ name='At least 40 GB free disk space'; passed=([double]$disk.FreeSpace -ge 40GB); detail=('{0:N1} GB free' -f ($disk.FreeSpace/1GB)) },
    @{ name='Hardware virtualization enabled'; passed=([bool]$cs.HypervisorPresent -or [bool]$cpu.VirtualizationFirmwareEnabled); detail='If unavailable, enable Intel VT-x / AMD-V in BIOS/UEFI' }
)
$checks | ForEach-Object {
    $status = if ($_.passed) { 'PASS' } else { 'ACTION NEEDED' }
    Write-Host (('{0}: {1} ({2})' -f $status, $_.name, $_.detail)) -ForegroundColor $(if ($_.passed) {'Green'} else {'Yellow'})
}
if (@($checks | Where-Object { -not $_.passed }).Count -gt 0) {
    Write-Host 'Please resolve the ACTION NEEDED items. No installation has started.' -ForegroundColor Yellow
    throw 'Windows readiness checks did not pass.'
}
Write-Host ''
Write-Host 'Step 2 of 3: Registering this computer...' -ForegroundColor Cyan
$tokenFile = Join-Path $secretDir 'runner-token.dpapi'
if ($ResetRegistration -and (Test-Path -LiteralPath $tokenFile)) { Remove-Item -LiteralPath $tokenFile -Force; Write-Host 'Saved device credential cleared. A fresh enrollment code will register this same computer.' -ForegroundColor Yellow }
if (-not (Test-Path $tokenFile)) {
    if ($EnrollmentCode -notmatch '^[a-f0-9]{36}$') { throw 'Enrollment code is missing or invalid. Generate a fresh code in the Student Portal.' }
    $redeem = Invoke-RunnerApi 'redeem' @{ action='redeem'; enrollment_code=$EnrollmentCode; device_id=$deviceId; hostname=$env:COMPUTERNAME; os_version=$os.Caption } ''
    $runnerToken = [string]$redeem.runner_token
    if (-not $runnerToken) { throw 'The server did not confirm device registration. Generate a fresh enrollment code.' }
    ($runnerToken | ConvertTo-SecureString -AsPlainText -Force) | ConvertFrom-SecureString | Set-Content -Encoding ASCII $tokenFile
    $runnerToken = $null
    Write-Host 'Your Windows computer is registered securely.' -ForegroundColor Green
} else {
    Write-Host 'This Windows computer is already registered. Reusing its protected credential.' -ForegroundColor Green
}
$secure = Get-Content $tokenFile | ConvertTo-SecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try { $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
Write-Host ''
Write-Host 'Step 3 of 3: Connecting to your assigned Local Lab...' -ForegroundColor Cyan
$hostname = $env:COMPUTERNAME
$lastNotice = Get-Date
$announcedWaiting = $false
while ($true) {
    try {
        Invoke-RunnerApi 'heartbeat' @{ action='heartbeat'; hostname=$hostname; runner_version=$RunnerVersion; virtualbox_installed=$virtualBox.installed; virtualbox_version=$virtualBox.version; virtualbox_path=$virtualBox.path; virtualbox_detection=$virtualBox.detection } $token | Out-Null
        # Do not claim or fail a learner job until a verified installer executor is deployed.
        $claim = Invoke-RunnerApi 'claim' @{ action='claim'; hostname=$hostname; runner_version=$RunnerVersion } $token
        if (-not $announcedWaiting) {
            Write-Host 'SUCCESS: This Windows computer is registered and connected to your assigned Local Lab.' -ForegroundColor Green
            if ($virtualBox.installed) {
                Write-Host ('VirtualBox: Detected{0}. The prerequisite is satisfied.' -f $(if ($virtualBox.version) { ' (version ' + $virtualBox.version + ')' } else { '' })) -ForegroundColor Green
            } else {
                Write-Host 'VirtualBox: Not detected. It must be installed before lab software can be configured.' -ForegroundColor Yellow
            }
            if ($claim.execution_enabled -eq $true -and $claim.job) {
                Write-Host 'The server has assigned an installation job. This runner build does not yet contain the verified installation executor.' -ForegroundColor Yellow
            } else {
                Write-Host 'STATUS: Runner connected. Lab installation has NOT started; the server reports that the installation workflow is not enabled.' -ForegroundColor Yellow
            }
            Write-Host 'Do not register this computer again. Keep this window open for connection monitoring.' -ForegroundColor Cyan
            $announcedWaiting = $true
        }
        if (((Get-Date) - $lastNotice).TotalMinutes -ge 5) {
            Write-Host ('Your computer is still connected. Last check: {0}.' -f (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Green
            $lastNotice = Get-Date
        }
    } catch {
        Write-Warning ('The connection was interrupted. Retrying automatically: ' + $_.Exception.Message)
        if ($_.Exception.Message -match '401|revoked|invalid|Unauthorized') { throw 'The saved device credential was rejected by the server. Return to the Student Portal, generate a fresh one-time enrollment code, then rerun this script with -ResetRegistration. Do not reuse an old enrollment code.' }
    }
    Start-Sleep -Seconds 30
}
