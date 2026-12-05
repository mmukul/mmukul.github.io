# NextGen DevSecOps AI - Local Lab Runner v439
# Secure heartbeat/control-plane runner. It does not claim jobs until the signed executor is shipped.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$SupabaseUrl,
 [string]$EnrollmentCode,
 [string]$ApiKey,
 [switch]$ResetRegistration
)
$ErrorActionPreference='Stop'
$RunnerVersion='v439'
if(-not $ApiKey){$ApiKey=$env:NEXTGEN_SUPABASE_ANON_KEY}
if(-not $ApiKey){throw 'Public Supabase publishable/anon key is required. Never use a service-role key.'}
$base=$SupabaseUrl.TrimEnd('/')+'/functions/v1/local-lab-runner'
function Invoke-RunnerApi([string]$Action,[hashtable]$Body,[string]$Token){
 $headers=@{apikey=$ApiKey}
 if($Token){$headers['x-runner-token']=$Token}
 Invoke-RestMethod -Method Post -Uri $base -Headers $headers -ContentType 'application/json' -Body ($Body|ConvertTo-Json -Depth 10)
}
$secretDir=Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner'
New-Item -ItemType Directory -Force -Path $secretDir|Out-Null
$deviceFile=Join-Path $secretDir 'device-id.txt'
if(Test-Path $deviceFile){$deviceId=(Get-Content $deviceFile -Raw).Trim()}else{$deviceId=([guid]::NewGuid().ToString('N')+'-'+$env:COMPUTERNAME).ToLowerInvariant();Set-Content -Path $deviceFile -Value $deviceId -Encoding ASCII}
$tokenFile=Join-Path $secretDir 'runner-token.dpapi'
if($ResetRegistration -and (Test-Path $tokenFile)){Remove-Item $tokenFile -Force}
if(-not(Test-Path $tokenFile)){
 if($EnrollmentCode -notmatch '^[a-f0-9]{36}$'){throw 'A fresh one-time enrollment code is required.'}
 $redeem=Invoke-RunnerApi 'redeem' @{action='redeem';enrollment_code=$EnrollmentCode;device_id=$deviceId;hostname=$env:COMPUTERNAME;os_version=(Get-CimInstance Win32_OperatingSystem).Caption} ''
 if(-not $redeem.runner_token){throw 'Server did not return a runner token.'}
 ($redeem.runner_token|ConvertTo-SecureString -AsPlainText -Force)|ConvertFrom-SecureString|Set-Content -Encoding ASCII $tokenFile
}
$secure=Get-Content $tokenFile|ConvertTo-SecureString
$ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try{$token=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)}
$os=Get-CimInstance Win32_OperatingSystem
$cs=Get-CimInstance Win32_ComputerSystem
$disk=Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
$vbPath=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
$vbInstalled=Test-Path $vbPath
$vbVersion=$null
if($vbInstalled){try{$vbVersion=(& $vbPath --version 2>$null|Select-Object -First 1)}catch{}}
$checks=@(
 @{name='Windows 10/11';ok=($os.Caption -match 'Windows 10|Windows 11');detail=$os.Caption},
 @{name='64-bit OS';ok=[Environment]::Is64BitOperatingSystem;detail=$os.OSArchitecture},
 @{name='8 GB RAM';ok=([double]$cs.TotalPhysicalMemory -ge 8GB);detail=('{0:N1} GB' -f ($cs.TotalPhysicalMemory/1GB))},
 @{name='40 GB free disk';ok=([double]$disk.FreeSpace -ge 40GB);detail=('{0:N1} GB' -f ($disk.FreeSpace/1GB))}
)
Write-Host 'NextGen Local Lab Runner v439' -ForegroundColor Cyan
$checks|ForEach-Object{Write-Host ("{0}: {1} ({2})" -f $(if($_.ok){'PASS'}else{'CHECK'}),$_.name,$_.detail) -ForegroundColor $(if($_.ok){'Green'}else{'Yellow'})}
if(@($checks|Where-Object{-not $_.ok}).Count -gt 0){throw 'Windows preflight failed. Resolve the checks before lab installation.'}
Write-Host 'Device credential loaded from Windows DPAPI storage.' -ForegroundColor Green
Write-Host 'This runner reports device connectivity only. It will not claim or start installation jobs until the signed installer executor is shipped and enabled.' -ForegroundColor Yellow
while($true){
 try{
  $null=Invoke-RunnerApi 'heartbeat' @{action='heartbeat';hostname=$env:COMPUTERNAME;runner_version=$RunnerVersion;virtualbox_installed=$vbInstalled;virtualbox_version=$vbVersion;virtualbox_path=$(if($vbInstalled){$vbPath}else{$null});virtualbox_detection=$(if($vbInstalled){'installed'}else{'not_detected'})} $token
  Write-Host ("Connected to NextGen Local Lab. Installation remains queued. {0}" -f (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Green
 }catch{
  Write-Warning ('Local Lab connection error; retrying: '+$_.Exception.Message)
  if($_.Exception.Message -match '401|revoked|invalid|Unauthorized'){throw 'Runner credential rejected. Generate a fresh enrollment code and re-enroll this device.'}
 }
 Start-Sleep -Seconds 30
}
