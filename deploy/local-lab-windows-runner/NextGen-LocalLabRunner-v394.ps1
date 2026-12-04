# NextGen DevSecOps AI - Student Local Lab Runner v394
# Student-initiated enrollment. Run in the learner's interactive Windows session.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$SupabaseUrl,[string]$EnrollmentCode,[string]$ApiKey)
$ErrorActionPreference='Stop';$RunnerVersion='v394'
if(-not $ApiKey){$ApiKey=$env:NEXTGEN_SUPABASE_ANON_KEY};if(-not $ApiKey){throw 'Set NEXTGEN_SUPABASE_ANON_KEY or pass -ApiKey. Use only the public publishable/anon key.'}
$base=$SupabaseUrl.TrimEnd('/')+'/functions/v1/local-lab-runner'
function Invoke-RunnerApi([string]$Action,[hashtable]$Body,[string]$Token){$headers=@{'apikey'=$ApiKey};if($Token){$headers['x-runner-token']=$Token};Invoke-RestMethod -Method Post -Uri $base -Headers $headers -ContentType 'application/json' -Body ($Body|ConvertTo-Json -Depth 8)}
$secretDir=Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner';New-Item -ItemType Directory -Force -Path $secretDir|Out-Null
$deviceFile=Join-Path $secretDir 'device-id.txt';if(Test-Path $deviceFile){$deviceId=(Get-Content $deviceFile -Raw).Trim()}else{$deviceId=([guid]::NewGuid().ToString('N')+'-'+$env:COMPUTERNAME).ToLowerInvariant();Set-Content -Path $deviceFile -Value $deviceId -Encoding ASCII}
$os=Get-CimInstance Win32_OperatingSystem;$cs=Get-CimInstance Win32_ComputerSystem;$disk=Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'";$cpu=Get-CimInstance Win32_Processor|Select-Object -First 1
$checks=@();$checks+=@{name='Windows 10/11';passed=($os.Caption -match 'Windows 10|Windows 11');detail=$os.Caption};$checks+=@{name='64-bit OS';passed=([Environment]::Is64BitOperatingSystem);detail=$os.OSArchitecture};$checks+=@{name='RAM >= 8 GB';passed=([double]$cs.TotalPhysicalMemory -ge 8GB);detail=('{0:N1} GB' -f ($cs.TotalPhysicalMemory/1GB))};$checks+=@{name='Disk free >= 40 GB';passed=([double]$disk.FreeSpace -ge 40GB);detail=('{0:N1} GB' -f ($disk.FreeSpace/1GB))};$checks+=@{name='Hardware virtualization';passed=([bool]$cs.HypervisorPresent -or [bool]$cpu.VirtualizationFirmwareEnabled);detail='Enable virtualization in BIOS/UEFI if this fails'}
Write-Host 'NextGen Local Lab Runner v394' -ForegroundColor Cyan;$checks|Format-Table -AutoSize;$ready=(@($checks|Where-Object{-not $_.passed}).Count -eq 0)
$tokenFile=Join-Path $secretDir 'runner-token.dpapi'
if(-not (Test-Path $tokenFile)){
 if($EnrollmentCode -notmatch '^[a-f0-9]{36}$'){throw 'Enrollment code format is invalid or expired.'}
 $redeem=Invoke-RunnerApi 'redeem' @{action='redeem';enrollment_code=$EnrollmentCode;device_id=$deviceId;hostname=$env:COMPUTERNAME;os_version=$os.Caption}
 $runnerToken=[string]$redeem.runner_token;if(-not $runnerToken){throw 'Enrollment did not return a runner credential.'}
 ($runnerToken|ConvertTo-SecureString -AsPlainText -Force)|ConvertFrom-SecureString|Set-Content -Encoding ASCII $tokenFile;$runnerToken=$null
 Write-Host 'Windows device enrolled. Credential protected with DPAPI.' -ForegroundColor Green
}else{Write-Host 'Existing device enrollment found.' -ForegroundColor Cyan}
$secure=Get-Content $tokenFile|ConvertTo-SecureString;$ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure);try{$token=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)}
Invoke-RunnerApi 'heartbeat' @{action='heartbeat';hostname=$env:COMPUTERNAME;runner_version=$RunnerVersion} $token|Out-Null
$claimed=Invoke-RunnerApi 'claim' @{action='claim'} $token;$job=$claimed.job
if($job){
 if($ready){Invoke-RunnerApi 'update' @{action='update';status='running';progress=10;step='readiness';message='Windows runner enrolled and readiness checks passed. Waiting for the signed course installer package.';hostname=$env:COMPUTERNAME} $token|Out-Null;Write-Host 'Runner connected and readiness checks passed. Installation package is not yet enabled.' -ForegroundColor Yellow}
 else{Invoke-RunnerApi 'update' @{action='update';status='failed';progress=0;step='readiness';message='Windows readiness checks failed. Review the displayed checks before retrying.';hostname=$env:COMPUTERNAME} $token|Out-Null;throw 'Readiness checks failed. Resolve the failed checks and ask your trainer to retry the setup.'}
}else{Write-Host 'No queued Local Lab job was available for this enrolled device.' -ForegroundColor Yellow}
Write-Host 'Runner is connected. Keep this PowerShell window open.' -ForegroundColor Green
while($true){try{Invoke-RunnerApi 'heartbeat' @{action='heartbeat';hostname=$env:COMPUTERNAME;runner_version=$RunnerVersion} $token|Out-Null;Write-Host ('Runner online: '+(Get-Date -Format 'HH:mm:ss')) -ForegroundColor Green}catch{Write-Warning $_.Exception.Message;if($_.Exception.Message -match '401|revoked|invalid'){throw 'Runner authorization was revoked or expired.'}};Start-Sleep -Seconds 30}
