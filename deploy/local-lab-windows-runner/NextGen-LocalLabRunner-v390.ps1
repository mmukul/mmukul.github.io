# NextGen DevSecOps AI - Local Lab Windows Runner v390
# Run in the learner's interactive session. No administrator privileges required for enrollment/readiness.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$SupabaseUrl,[Parameter(Mandatory=$true)][string]$EnrollmentCode,[string]$ApiKey,[switch]$AcceptInstallationConsent)
$ErrorActionPreference='Stop'; $RunnerVersion='v390'
if(-not $ApiKey){$ApiKey=$env:NEXTGEN_SUPABASE_ANON_KEY}; if(-not $ApiKey){throw 'Set NEXTGEN_SUPABASE_ANON_KEY or pass -ApiKey. This is the public anon key, never a service-role key.'}
$base=$SupabaseUrl.TrimEnd('/')+'/functions/v1/local-lab-runner'
function Invoke-RunnerApi([string]$Action,[hashtable]$Body,[string]$Token){$headers=@{'apikey'=$ApiKey};if($Token){$headers['x-runner-token']=$Token};Invoke-RestMethod -Method Post -Uri $base -Headers $headers -ContentType 'application/json' -Body ($Body|ConvertTo-Json -Depth 8)}
$deviceId=([guid]::NewGuid().ToString('N')+'-'+$env:COMPUTERNAME).ToLowerInvariant()
$os=Get-CimInstance Win32_OperatingSystem; $cs=Get-CimInstance Win32_ComputerSystem; $disk=Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"; $cpu=Get-CimInstance Win32_Processor | Select-Object -First 1
$checks=@(); $checks+=@{name='Windows 10/11';passed=($os.Caption -match 'Windows 10|Windows 11');detail=$os.Caption};$checks+=@{name='64-bit OS';passed=([Environment]::Is64BitOperatingSystem);detail=$os.OSArchitecture};$checks+=@{name='RAM >= 8 GB';passed=([double]$cs.TotalPhysicalMemory -ge 8GB);detail=('{0:N1} GB' -f ($cs.TotalPhysicalMemory/1GB))};$checks+=@{name='Disk free >= 40 GB';passed=([double]$disk.FreeSpace -ge 40GB);detail=('{0:N1} GB' -f ($disk.FreeSpace/1GB))}
$virt=Get-CimInstance Win32_ComputerSystem; $checks+=@{name='Virtualization firmware';passed=([bool]$virt.HypervisorPresent -or (Get-CimInstance Win32_Processor | Where-Object {$_.VirtualizationFirmwareEnabled}).Count -gt 0);detail='Check BIOS/UEFI virtualization if this fails'}
Write-Host 'NextGen Local Lab Runner' -ForegroundColor Cyan; $checks|Format-Table -AutoSize
if(-not ($checks|Where-Object {-not $_.passed}).Count){Write-Host 'Readiness checks passed.' -ForegroundColor Green}else{Write-Warning 'Some readiness checks failed. Enrollment can continue, but installation must not proceed.'}
$redeem=Invoke-RunnerApi 'redeem' @{action='redeem';enrollment_code=$EnrollmentCode;device_id=$deviceId;hostname=$env:COMPUTERNAME;os_version=$os.Caption}
$runnerToken=[string]$redeem.runner_token; if(-not $runnerToken){throw 'Enrollment failed: no runner token returned.'}
# DPAPI protects the token for the current Windows user; it is not portable to another account/device.
$secretDir=Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner';New-Item -ItemType Directory -Force -Path $secretDir|Out-Null
$secure=$runnerToken|ConvertTo-SecureString -AsPlainText -Force; $secure|ConvertFrom-SecureString|Set-Content -Encoding ASCII (Join-Path $secretDir 'runner-token.dpapi')
$runnerToken=$null; Write-Host 'Runner enrolled. Credential protected for this Windows user.' -ForegroundColor Green
$tokenSecure=Get-Content (Join-Path $secretDir 'runner-token.dpapi')|ConvertTo-SecureString; $ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($tokenSecure);try{$token=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)}
Invoke-RunnerApi 'heartbeat' @{action='heartbeat';hostname=$env:COMPUTERNAME} $token|Out-Null
Write-Host 'Runner is online. Waiting for assigned Local Lab job.' -ForegroundColor Green
while($true){try{$claim=Invoke-RunnerApi 'claim' @{action='claim'} $token;if($claim.job){$job=$claim.job;Invoke-RunnerApi 'update' @{action='update';status='running';progress=5;step='readiness';message='Windows readiness checks collected. Installation is not enabled until a signed course package manifest is configured.';hostname=$env:COMPUTERNAME} $token|Out-Null;Invoke-RunnerApi 'update' @{action='update';status='failed';progress=5;step='package_manifest';message='Setup safely paused: signed and checksum-pinned installation manifest is not yet configured.';hostname=$env:COMPUTERNAME} $token|Out-Null;Write-Warning 'Job claimed and safely stopped: install manifest/signature verification is a required release gate.';break}else{Invoke-RunnerApi 'heartbeat' @{action='heartbeat';hostname=$env:COMPUTERNAME} $token|Out-Null}}catch{Write-Warning $_.Exception.Message};Start-Sleep -Seconds 30}
