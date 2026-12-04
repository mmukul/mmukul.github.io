# NextGen DevSecOps AI - Student Local Lab Runner v398
# Student-initiated enrollment and connection. Run in the learner's interactive Windows session.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SupabaseUrl,
    [string]$EnrollmentCode,
    [string]$ApiKey
)
$ErrorActionPreference = 'Stop'
$RunnerVersion = 'v398'

if (-not $ApiKey) { $ApiKey = $env:NEXTGEN_SUPABASE_ANON_KEY }
if (-not $ApiKey) { throw 'Setup cannot continue: the public Supabase key is missing. Ask your trainer for the correct student setup command. Never use a service-role key.' }
$base = $SupabaseUrl.TrimEnd('/') + '/functions/v1/local-lab-runner'
function Invoke-RunnerApi([string]$Action, [hashtable]$Body, [string]$Token) {
    $headers = @{ 'apikey' = $ApiKey }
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
$checks = @(
    @{ name='Windows 10 or 11'; passed=($os.Caption -match 'Windows 10|Windows 11'); detail=$os.Caption },
    @{ name='64-bit Windows'; passed=([Environment]::Is64BitOperatingSystem); detail=$os.OSArchitecture },
    @{ name='At least 8 GB RAM'; passed=([double]$cs.TotalPhysicalMemory -ge 8GB); detail=('{0:N1} GB' -f ($cs.TotalPhysicalMemory/1GB)) },
    @{ name='At least 40 GB free disk space'; passed=([double]$disk.FreeSpace -ge 40GB); detail=('{0:N1} GB free' -f ($disk.FreeSpace/1GB)) },
    @{ name='Hardware virtualization enabled'; passed=([bool]$cs.HypervisorPresent -or [bool]$cpu.VirtualizationFirmwareEnabled); detail='If unavailable, enable Intel VT-x / AMD-V in BIOS/UEFI' }
)
$checks | ForEach-Object {
    $status = if ($_.passed) { 'PASS' } else { 'ACTION NEEDED' }
    $color = if ($_.passed) { 'Green' } else { 'Yellow' }
    Write-Host (('{0}: {1} ({2})' -f $status, $_.name, $_.detail)) -ForegroundColor $color
}
$ready = (@($checks | Where-Object { -not $_.passed }).Count -eq 0)
if (-not $ready) {
    Write-Host ''
    Write-Host 'Your computer does not meet all Local Lab requirements yet.' -ForegroundColor Yellow
    Write-Host 'Please resolve the ACTION NEEDED item(s) above, then run the setup command again.' -ForegroundColor Yellow
    throw 'Local Lab readiness check did not pass. No installation has started.'
}

Write-Host ''
Write-Host 'Step 2 of 3: Registering this computer...' -ForegroundColor Cyan
$tokenFile = Join-Path $secretDir 'runner-token.dpapi'
if (-not (Test-Path $tokenFile)) {
    if ($EnrollmentCode -notmatch '^[a-f0-9]{36}$') { throw 'The enrollment code is missing or invalid. Return to the Student Portal and generate a new code.' }
    $redeem = Invoke-RunnerApi 'redeem' @{ action='redeem'; enrollment_code=$EnrollmentCode; device_id=$deviceId; hostname=$env:COMPUTERNAME; os_version=$os.Caption }
    $runnerToken = [string]$redeem.runner_token
    if (-not $runnerToken) { throw 'The server did not confirm device registration. Generate a fresh enrollment code in the Student Portal and try again.' }
    ($runnerToken | ConvertTo-SecureString -AsPlainText -Force) | ConvertFrom-SecureString | Set-Content -Encoding ASCII $tokenFile
    $runnerToken = $null
    Write-Host 'SUCCESS: This Windows computer is registered. Its access credential is protected by Windows.' -ForegroundColor Green
} else {
    Write-Host 'This Windows computer is already registered. Reusing its protected credential.' -ForegroundColor Green
}
$secure = Get-Content $tokenFile | ConvertTo-SecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try { $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }

Write-Host ''
Write-Host 'Step 3 of 3: Connecting to NextGen...' -ForegroundColor Cyan
Invoke-RunnerApi 'heartbeat' @{ action='heartbeat'; hostname=$env:COMPUTERNAME; runner_version=$RunnerVersion } $token | Out-Null
Write-Host 'SUCCESS: Your computer is connected and all readiness checks passed.' -ForegroundColor Green
Write-Host ''
Write-Host 'LOCAL LAB STATUS: Waiting for your trainer to enable the installation package.' -ForegroundColor Yellow
Write-Host 'Your computer is registered and online, but VirtualBox and the course lab have NOT been installed yet.' -ForegroundColor Yellow
Write-Host 'You do not need to run the setup command again. Keep this window open while you wait.' -ForegroundColor Cyan
Write-Host 'The Student Portal and your trainer will show the next status when installation becomes available.' -ForegroundColor Cyan
Write-Host ''

# Do not claim the queued job until a signed installation package is enabled.
# Keep the device online so the portal can show it as connected.
$lastNotice = Get-Date
while ($true) {
    try {
        Invoke-RunnerApi 'heartbeat' @{ action='heartbeat'; hostname=$env:COMPUTERNAME; runner_version=$RunnerVersion } $token | Out-Null
        if (((Get-Date) - $lastNotice).TotalMinutes -ge 5) {
            Write-Host ('Still connected at {0}. Waiting for your trainer to enable Local Lab installation.' -f (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Green
            $lastNotice = Get-Date
        }
    } catch {
        Write-Warning ('Connection temporarily unavailable: ' + $_.Exception.Message)
        Write-Warning 'The runner will retry automatically. Keep this window open.'
        if ($_.Exception.Message -match '401|revoked|invalid') { throw 'This device registration is no longer valid. Return to the Student Portal and contact your trainer.' }
    }
    Start-Sleep -Seconds 30
}
