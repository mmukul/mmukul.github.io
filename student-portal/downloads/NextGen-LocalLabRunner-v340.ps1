# NextGen DevSecOps AI - Internal Local Lab automated Rocky Kickstart provisioning v340
# v340 retains the VirtualBox workflow and improves GRUB input timing/diagnostics; target-host boot acceptance is required.
# v340 remasters and verifies the active BIOS/EFI Rocky boot menus, injects Kickstart/text boot arguments, removes interactive boot keystrokes, and shortens readiness polling while retaining signed guest package installation and health checks.
# Production execution remains gated by backend feature flags and signed manifest readiness.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$SupabaseUrl,
 [Parameter(Mandatory=$true)][string]$ApiKey,
 [string]$EnrollmentCode,
 [switch]$UseExistingRegistration,
 [switch]$ResetRegistration
)
$ErrorActionPreference='Stop'
$RunnerVersion='v340'
$Base=$SupabaseUrl.TrimEnd('/')+'/functions/v1/local-lab-runner'
$Root=Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner'
$TokenFile=Join-Path $Root 'runner-token.dpapi'
$DeviceFile=Join-Path $Root 'device-id.txt'
New-Item -ItemType Directory -Force -Path $Root | Out-Null

function Save-RunnerToken([string]$Token) {
 if([string]::IsNullOrWhiteSpace($Token) -or $Token.Length -lt 64){throw 'The registration service returned an invalid device credential. No credential file was changed.'}
 $secure=$Token | ConvertTo-SecureString -AsPlainText -Force
 $protected=$secure | ConvertFrom-SecureString
 if($protected -notmatch '^(?:[0-9A-Fa-f]{2})+$'){throw 'Windows did not produce a valid DPAPI credential representation.'}
 $temp=$TokenFile+'.tmp'
 try {
  [IO.File]::WriteAllText($temp,$protected,[Text.Encoding]::ASCII)
  $check=[IO.File]::ReadAllText($temp).Trim()
  if($check -ne $protected){throw 'Credential persistence verification failed.'}
  $null=ConvertTo-SecureString -String $check -ErrorAction Stop
  if(Test-Path -LiteralPath $TokenFile){
    # File.Replace requires a valid backup path; passing $null throws on Windows PowerShell.
    $backup=$TokenFile+'.bak'
    if(Test-Path -LiteralPath $backup){Remove-Item -LiteralPath $backup -Force}
    [IO.File]::Replace($temp,$TokenFile,$backup)
    if(Test-Path -LiteralPath $backup){Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue}
   }else{[IO.File]::Move($temp,$TokenFile)}
 } finally { if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue} }
}
function Read-RunnerToken {
 if(!(Test-Path -LiteralPath $TokenFile)){return $null}
 try {
  $blob=[IO.File]::ReadAllText($TokenFile).Trim().TrimStart([char]0xFEFF)
  if([string]::IsNullOrWhiteSpace($blob) -or ($blob.Length % 2) -ne 0 -or $blob -notmatch '^[0-9A-Fa-f]+$'){
   throw 'The saved credential is not a valid Windows DPAPI SecureString record.'
  }
  $secure=ConvertTo-SecureString -String $blob -ErrorAction Stop
  $ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try{$value=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)}
  if([string]::IsNullOrWhiteSpace($value) -or $value.Length -lt 64){throw 'The saved device credential is incomplete.'}
  return $value
 } catch {
  throw ('The saved Local Lab credential could not be read by this Windows user. It has been preserved (not deleted). To repair it, start a fresh one-time device connection from the Student Portal on this same computer. Details: '+$_.Exception.Message)
 }
}
if(Test-Path -LiteralPath $DeviceFile){$DeviceId=[IO.File]::ReadAllText($DeviceFile).Trim()}else{$DeviceId=([guid]::NewGuid().ToString('N')+'-'+$env:COMPUTERNAME).ToLowerInvariant();[IO.File]::WriteAllText($DeviceFile,$DeviceId,[Text.Encoding]::ASCII)}
if($DeviceId -notmatch '^[A-Za-z0-9._:-]{8,120}$'){throw 'The saved device ID is invalid. Contact your trainer before resetting this device.'}
$RunnerToken=$null
if(-not $ResetRegistration){$RunnerToken=Read-RunnerToken}
if(-not $RunnerToken){
 if($EnrollmentCode -notmatch '^[a-f0-9]{36}$'){throw 'This computer has no usable saved registration. Start a fresh one-time connection from the Student Portal; the existing device ID will be retained.'}
 $redeemBody=@{action='redeem';enrollment_code=$EnrollmentCode;device_id=$DeviceId;hostname=$env:COMPUTERNAME;os_version=(Get-CimInstance Win32_OperatingSystem).Caption;runner_version=$RunnerVersion}
 $redeemHeaders=@{apikey=$ApiKey}
 $redeem=Invoke-RestMethod -Method Post -Uri $Base -Headers $redeemHeaders -ContentType 'application/json' -Body ($redeemBody|ConvertTo-Json -Depth 8)
 if(-not $redeem.runner_token){throw ($redeem.error -or 'The registration service did not return a device credential.')}
 Save-RunnerToken ([string]$redeem.runner_token)
 $RunnerToken=Read-RunnerToken
}
function Invoke-RunnerApi([hashtable]$Body){
 $headers=@{apikey=$ApiKey;'x-runner-token'=$RunnerToken}
 try {
  Invoke-RestMethod -Method Post -Uri $Base -Headers $headers -ContentType 'application/json' -Body ($Body|ConvertTo-Json -Depth 12)
 } catch {
  $status=$null
  try { if($_.Exception.Response -and $_.Exception.Response.StatusCode){$status=[int]$_.Exception.Response.StatusCode} } catch {}
  if($status -eq 401){throw 'LOCAL_LAB_AUTHENTICATION_REQUIRED: The saved device credential is no longer accepted. Stop this runner and use Repair Device Connection in the Student Portal to generate a fresh one-time code. No installation was started.'}
  if($status -eq 403){throw 'LOCAL_LAB_ACCESS_DENIED: The device is not authorized for this Local Lab assignment. Contact your trainer.'}
  throw
 }
}
function Get-ProductInstalled([string]$ProductCode){
 $keys=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\'+$ProductCode,
         'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\'+$ProductCode)
 foreach($key in $keys){if(Test-Path $key){return $true}}
 return $false
}
function Test-ManifestSignature($Envelope){
 if($Envelope.signature_algorithm -ne 'RSA-PSS-SHA256'){throw 'The installer signature algorithm is not supported.'}
 if([string]::IsNullOrWhiteSpace([string]$Envelope.payload_json)){throw 'The signed manifest did not include its original payload bytes.'}
 $payloadJson=[string]$Envelope.payload_json
 $data=[Text.Encoding]::UTF8.GetBytes($payloadJson)
 $sig=for($i=0;$i -lt $Envelope.signature.Length;$i+=2){[Convert]::ToByte($Envelope.signature.Substring($i,2))}
 $rsa=[Security.Cryptography.RSA]::Create()
 try{
  $rsa.ImportFromPem(@'
-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAl694S8dCgWwoCBqCj1B7
FPveASIQkaMQZBUM7mQcweviIivuU3SvehrpaGp4EzcEmen3bdInuZJ838qJqlkM
3b+sA8s/qjXmvLebpLQ3I614CNi4W9iE0w1XpEcP+mzUBuTpJQq7+LmcRyBKBDoJ
RSMZlSczdcviB2AtcUjL6nfKRE39S9HgAq7tCFWAYLI1GDZIeOpJu3CANg6LvX+g
j3Pjlwg1HESmtnsFGNM1TW230KgBieRl9+z5hl4fM9DBdNSEth4DK3wRnN4W7qT8
txiKIW9Zm8JyFB8uP7oGw6ssKkV/uPMoQwyxWurJRFANfoTICtnNx3Ok4H0/ciOU
qxTsov/t0Xg1PknEos4uVG+qfWJGsJ8jRJqV9CTdu/UTnKdhfehUxMMHsSv3rdf4
JjTv3932tzfcTBxXqV2j8CdZRuyDwu2yMJ1779cD7eSZu0wMcA5wc5seZmcZp0n+
KYvAF+oMrZld9ViOCaG9nYvOVtN7oz7p5eQqNPiLbO+5AgMBAAE=
-----END PUBLIC KEY-----
'@)
  if(-not $rsa.VerifyData($data,[byte[]]$sig,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pss)){throw 'The installer signature is invalid. No software was installed.'}
 }finally{$rsa.Dispose()}
}
function Invoke-VBoxManageCleanup([string]$VBoxManage,[string[]]$Arguments,[string]$Label) {
 $stdout=Join-Path $env:TEMP ('nextgen-vbox-'+[guid]::NewGuid().ToString('N')+'.out')
 $stderr=Join-Path $env:TEMP ('nextgen-vbox-'+[guid]::NewGuid().ToString('N')+'.err')
 try {
  $p=Start-Process -FilePath $VBoxManage -ArgumentList $Arguments -PassThru -Wait -NoNewWindow `
      -RedirectStandardOutput $stdout -RedirectStandardError $stderr
  $out=if(Test-Path $stdout){Get-Content -LiteralPath $stdout -Raw -ErrorAction SilentlyContinue}else{''}
  $err=if(Test-Path $stderr){Get-Content -LiteralPath $stderr -Raw -ErrorAction SilentlyContinue}else{''}
  if($p.ExitCode -ne 0){
   $detail=(($out+" "+$err).Trim())
   Write-Warning ("$Label returned exit code $($p.ExitCode). $detail")
   return $false
  }
  return $true
 } catch {
  Write-Warning ("$Label could not be completed: "+$_.Exception.Message)
  return $false
 } finally {
  Remove-Item -LiteralPath $stdout,$stderr -Force -ErrorAction SilentlyContinue
 }
}

function Test-VirtualBoxVmEngine([string]$VBoxManage) {
 if(-not (Test-Path -LiteralPath $VBoxManage)){return @{passed=$false;detail='VirtualBox VBoxManage.exe was not found.';cleanup_passed=$false}}
 $testName='NextGen-Preflight-'+[guid]::NewGuid().ToString('N')
 $created=$false;$started=$false;$detail='Temporary VM capability test did not complete.';$cleanupPassed=$true
 try {
  $hostInfo=& $VBoxManage list hostinfo 2>&1
  if($LASTEXITCODE -ne 0){throw ('VBoxManage list hostinfo failed: '+(($hostInfo|Out-String).Trim()))}
  $create=& $VBoxManage createvm --name $testName --ostype RedHat_64 --register 2>&1
  if($LASTEXITCODE -ne 0){throw ('Temporary VM creation failed: '+(($create|Out-String).Trim()))}
  $created=$true
  $modify=& $VBoxManage modifyvm $testName --memory 512 --cpus 1 --ioapic on 2>&1
  if($LASTEXITCODE -ne 0){throw ('Temporary VM configuration failed: '+(($modify|Out-String).Trim()))}
  $launch=& $VBoxManage startvm $testName --type headless 2>&1
  if($LASTEXITCODE -ne 0){throw ('VirtualBox could not start a temporary 64-bit VM: '+(($launch|Out-String).Trim()))}
  $started=$true
  $deadline=[DateTime]::UtcNow.AddSeconds(25);$running=$false
  do {
   Start-Sleep -Seconds 2
   $info=& $VBoxManage showvminfo $testName --machinereadable 2>$null
   $running=([string]($info -join "`n") -match '(?m)^VMState="running"')
  } while(-not $running -and [DateTime]::UtcNow -lt $deadline)
  if(-not $running){throw 'VirtualBox did not report the temporary 64-bit VM as running within 25 seconds.'}
  $detail='VirtualBox successfully started a temporary 64-bit Red Hat-compatible VM. No disk or guest OS was attached.'
 } catch {
  $detail=$_.Exception.Message
 } finally {
  if($created){
   # Use a child process with redirected streams. VBoxManage can emit progress
   # to stderr; PowerShell 7 may otherwise turn that progress into an exception.
   if($started){
    $null=Invoke-VBoxManageCleanup -VBoxManage $VBoxManage -Arguments @('controlvm',$testName,'poweroff') -Label 'Temporary VM shutdown'
    Start-Sleep -Milliseconds 750
   }
   $cleanupPassed=Invoke-VBoxManageCleanup -VBoxManage $VBoxManage -Arguments @('unregistervm',$testName,'--delete') -Label 'Temporary VM unregister and delete'
   if(-not $cleanupPassed){
    # Retry unregister once; no --delete is needed because the test VM has no disk.
    Start-Sleep -Seconds 1
    $cleanupPassed=Invoke-VBoxManageCleanup -VBoxManage $VBoxManage -Arguments @('unregistervm',$testName,'--delete') -Label 'Temporary VM unregister/delete retry'
   }
  }
 }
 if(-not $cleanupPassed){$detail += ' Cleanup warning: the temporary VM could not be unregistered automatically; inspect VBoxManage list vms before retrying.'}
 return @{passed=($running -and $cleanupPassed);detail=$detail;cleanup_passed=$cleanupPassed}
}

function Install-VirtualBoxIfMissing {
 $vbPath=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
 if(Test-Path -LiteralPath $vbPath){
  $version=((& $vbPath --version 2>$null | Select-Object -First 1) -join '').Trim()
  Write-Host ("VirtualBox already installed: "+$version) -ForegroundColor Green
  return $vbPath
 }

 $installerVersion='7.2.12'
 $installerBuild='174389'
 $installerName="VirtualBox-$installerVersion-$installerBuild-Win.exe"
 $installerUrl="https://download.virtualbox.org/virtualbox/$installerVersion/$installerName"
 $installerPath=Join-Path $Root $installerName

 Write-Host "VirtualBox $installerVersion is not installed." -ForegroundColor Yellow
 Write-Host "The Local Lab setup can download the official Oracle installer and install it with administrator approval." -ForegroundColor Yellow
 $answer=Read-Host "Download and install VirtualBox $installerVersion now? (Y/N)"
 if($answer -notmatch '^(?i)y(es)?$'){throw 'VirtualBox installation was declined. No VM provisioning was started.'}

 Write-Host ("Downloading official VirtualBox installer: "+$installerName) -ForegroundColor Cyan
 Invoke-WebRequest -Uri $installerUrl -OutFile $installerPath -UseBasicParsing -TimeoutSec 900
 if(-not (Test-Path -LiteralPath $installerPath) -or (Get-Item -LiteralPath $installerPath).Length -lt 50MB){
  Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
  throw 'The VirtualBox installer download is missing or unexpectedly small. It was not executed.'
 }

 $signature=Get-AuthenticodeSignature -FilePath $installerPath
 if($signature.Status -ne 'Valid' -or [string]$signature.SignerCertificate.Subject -notmatch '(?i)Oracle'){
  Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
  throw 'The VirtualBox installer does not have a valid Oracle Authenticode signature. It was removed and not executed.'
 }
 $fileVersion=(Get-Item -LiteralPath $installerPath).VersionInfo.ProductVersion
 if($fileVersion -and $fileVersion -notmatch [regex]::Escape($installerVersion)){
  Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
  throw ("Unexpected VirtualBox installer version: "+$fileVersion+". The installer was removed.")
 }

 Write-Host "Requesting administrator approval through Windows UAC. VirtualBox installs device drivers and may require a restart." -ForegroundColor Yellow
 $process=Start-Process -FilePath $installerPath -ArgumentList @('--silent','--ignore-reboot') -Verb RunAs -Wait -PassThru
 if($process.ExitCode -notin @(0,3010)){
  throw ("VirtualBox installation failed with exit code "+$process.ExitCode+". Review the Oracle installer log and retry.")
 }
 if($process.ExitCode -eq 3010){
  throw 'VirtualBox installation completed but Windows requires a restart. Restart Windows, reconnect the Local Lab runner, and retry the approved setup.'
 }

 $deadline=[DateTime]::UtcNow.AddMinutes(2)
 do{
  Start-Sleep -Seconds 3
  if(Test-Path -LiteralPath $vbPath){break}
 }while([DateTime]::UtcNow -lt $deadline)
 if(-not (Test-Path -LiteralPath $vbPath)){
  throw 'VirtualBox installer completed but VBoxManage.exe was not found. Restart Windows or repair the VirtualBox installation before retrying.'
 }
 $installedVersion=((& $vbPath --version 2>$null | Select-Object -First 1) -join '').Trim()
 if($installedVersion -notmatch [regex]::Escape($installerVersion)){
  throw ("VirtualBox version verification failed. Detected: "+$installedVersion)
 }
 Write-Host ("VirtualBox installed and verified: "+$installedVersion) -ForegroundColor Green
 return $vbPath
}

function Get-LocalLabCourseProfile([string]$CourseName) {
 $profilePath=Join-Path $PSScriptRoot 'course-resource-profiles-v321.json'
 $key=($CourseName.ToLowerInvariant() -replace '[^a-z0-9]+','_').Trim('_')
 if(Test-Path -LiteralPath $profilePath){
  $catalog=Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json
  $profile=$catalog.courses | Where-Object { $_.course_key -eq $key -or $_.course_name -ieq $CourseName } | Select-Object -First 1
  if($profile){return $profile}
 }
 # Standalone Student Portal download fallback. Keep these limits aligned with the checked-in JSON profile.
 if($key -match '^ai_powered'){ $key='ai_powered_devsecops' } elseif($key -match 'genai|llm'){ $key='genai_llm_practitioner' } elseif($key -match 'advanced.*devsecops'){ $key='advanced_devsecops' } elseif($key -match 'devsecops'){ $key='devsecops_practitioner' } elseif($key -match '^devops'){ $key='devops' }
 $fallback=@{
  devops=@{course_key='devops';course_name='DevOps';ram_min_gb=4;ram_target_gb=4;disk_initial_gb=20;disk_max_gb=30}
  devsecops_practitioner=@{course_key='devsecops_practitioner';course_name='DevSecOps Practitioner';ram_min_gb=6;ram_target_gb=6;disk_initial_gb=25;disk_max_gb=40}
  advanced_devsecops=@{course_key='advanced_devsecops';course_name='Advanced DevSecOps';ram_min_gb=8;ram_target_gb=8;disk_initial_gb=30;disk_max_gb=45}
  genai_llm_practitioner=@{course_key='genai_llm_practitioner';course_name='GenAI & LLM Practitioner';ram_min_gb=8;ram_target_gb=8;disk_initial_gb=30;disk_max_gb=50}
  ai_powered_devsecops=@{course_key='ai_powered_devsecops';course_name='AI-Powered DevSecOps';ram_min_gb=8;ram_target_gb=8;disk_initial_gb=30;disk_max_gb=50}
 }
 if(-not $fallback.ContainsKey($key)){throw "No approved Local Lab resource profile exists for course '$CourseName'. Provisioning was blocked."}
 return [pscustomobject]$fallback[$key]
}
function Get-HostResourceSnapshot {
 $cs=Get-CimInstance Win32_ComputerSystem
 $os=Get-CimInstance Win32_OperatingSystem
 $disk=Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
 $totalRamGb=[Math]::Floor(([double]$cs.TotalPhysicalMemory/1GB)*10)/10
 $freeRamGb=[Math]::Floor(([double]$os.FreePhysicalMemory*1KB/1GB)*10)/10
 $freeDiskGb=[Math]::Floor(([double]$disk.FreeSpace/1GB)*10)/10
 return @{total_ram_gb=$totalRamGb;available_ram_gb=$freeRamGb;free_disk_gb=$freeDiskGb;cpu_count=[int](Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum}
}
function Assert-LocalLabResources($Profile,$GuestVm) {
 $host=Get-HostResourceSnapshot
 $ramRequired=[double]$GuestVm.ram_gb
 $diskRequired=[double]$GuestVm.disk_gb
 $cpuRequired=[int]$GuestVm.cpus
 # Preserve a minimum Windows reserve; do not count the whole host as guest capacity.
 $ramReserve=[Math]::Max(4.0,[Math]::Ceiling($host.total_ram_gb*0.30))
 $usableRam=[Math]::Max(0.0,$host.available_ram_gb-$ramReserve)
 $diskReserve=20.0
 $usableDisk=[Math]::Max(0.0,$host.free_disk_gb-$diskReserve)
 if($ramRequired -lt [double]$Profile.ram_min_gb){throw "Signed VM RAM ($ramRequired GB) is below the course minimum ($($Profile.ram_min_gb) GB). Provisioning blocked."}
 if($diskRequired -lt [double]$Profile.disk_initial_gb -or $diskRequired -gt [double]$Profile.disk_max_gb){throw "Signed VM disk ($diskRequired GB) is outside the course profile range ($($Profile.disk_initial_gb)-$($Profile.disk_max_gb) GB). Provisioning blocked."}
 if($cpuRequired -lt 1 -or $cpuRequired -gt [Math]::Max(1,($host.cpu_count-1))){throw 'Requested VM CPU count is invalid or leaves insufficient CPU capacity for Windows.'}
 if($usableRam -lt $ramRequired){throw "Insufficient available RAM. Host available: $($host.available_ram_gb) GB; Windows reserve: $ramReserve GB; guest requires: $ramRequired GB. Use Cloud Lab or free host resources."}
 if($usableDisk -lt $diskRequired){throw "Insufficient free disk. Host free: $($host.free_disk_gb) GB; safety reserve: $diskReserve GB; guest requires: $diskRequired GB. Free disk or use Cloud Lab."}
 return @{host=$host;windows_ram_reserve_gb=$ramReserve;usable_ram_gb=$usableRam;windows_disk_reserve_gb=$diskReserve;usable_disk_gb=$usableDisk}
}
function Get-VerifiedDownload([string]$Url,[string]$Sha256,[string]$FileName,[string]$JobId,[string]$LeaseToken) {
 if(([Uri]$Url).Scheme -ne 'https' -or $Sha256 -notmatch '^[a-fA-F0-9]{64}$'){throw 'Provisioning image requires an HTTPS URL and valid SHA-256 checksum.'}
 $path=Join-Path $Root $FileName
 if(Test-Path -LiteralPath $path){$existing=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant();if($existing -eq $Sha256.ToLowerInvariant()){return $path};Remove-Item -LiteralPath $path -Force}
 if(-not (Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue)){throw 'Windows Background Intelligent Transfer Service cmdlets are unavailable. Install/enable BITS before downloading the provisioning ISO.'}
 Write-Host "Downloading verified provisioning image: $FileName" -ForegroundColor Cyan
 $transfer=$null
 try {
  $transfer=Start-BitsTransfer -Source $Url -Destination $path -Asynchronous -DisplayName 'NextGen Local Lab provisioning image' -Description 'Checksum-verified Rocky Linux unattended provisioning image'
  $lastRenewal=[DateTime]::UtcNow
  while($transfer.JobState -in @('Connecting','Transferring','Queued','TransientError')){
   Start-Sleep -Seconds 5
   $transfer=Get-BitsTransfer -JobId $transfer.JobId -ErrorAction Stop
   if(([DateTime]::UtcNow-$lastRenewal).TotalSeconds -ge 45){
    $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$LeaseToken}
    $lastRenewal=[DateTime]::UtcNow
   }
   if($transfer.JobState -eq 'TransientError'){Resume-BitsTransfer -BitsJob $transfer -ErrorAction Stop}
  }
  if($transfer.JobState -ne 'Transferred'){throw "BITS download ended in state $($transfer.JobState)."}
  Complete-BitsTransfer -BitsJob $transfer -ErrorAction Stop
 } catch {
  if($transfer){try{Remove-BitsTransfer -BitsJob $transfer -Confirm:$false -ErrorAction SilentlyContinue}catch{}}
  if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue}
  throw ('Provisioning image download failed; partial file removed. '+$_.Exception.Message)
 }
 $actual=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
 if($actual -ne $Sha256.ToLowerInvariant()){Remove-Item -LiteralPath $path -Force;throw "SHA-256 verification failed for $FileName. The file was deleted."}
 return $path
}
function New-LocalLabKickstart([string]$Path,[string]$SshPublicKey) {
 if([string]::IsNullOrWhiteSpace($SshPublicKey) -or $SshPublicKey -notmatch '^ssh-ed25519\s+[A-Za-z0-9+/=]+(?:\s+.*)?$'){
  throw 'A valid Ed25519 SSH public key is required to generate the unattended Rocky Linux bootstrap.'
 }
 $key=$SshPublicKey.Trim().Replace("`r",'').Replace("`n",'')
 $ks=@"
#version=RHEL10
text
cdrom
lang en_US.UTF-8
keyboard us
timezone UTC --utc
rootpw --lock
firewall --enabled --service=ssh
selinux --enforcing
services --enabled=sshd
network --bootproto=dhcp --device=link --activate --onboot=on
autopart --type=lvm
bootloader --timeout=1
firstboot --disable
reboot
%packages
@^minimal-environment
openssh-server
sudo
curl
wget
git
python3
%end
%post --log=/root/nextgen-kickstart.log
id nextgen >/dev/null 2>&1 || useradd --create-home --groups wheel --shell /bin/bash nextgen
passwd -l nextgen >/dev/null 2>&1 || true
install -d -m 700 -o nextgen -g nextgen /home/nextgen/.ssh
cat > /home/nextgen/.ssh/authorized_keys <<'NEXTGEN_AUTHORIZED_KEY'
$key
NEXTGEN_AUTHORIZED_KEY
chown nextgen:nextgen /home/nextgen/.ssh/authorized_keys
chmod 600 /home/nextgen/.ssh/authorized_keys
restorecon -RF /home/nextgen/.ssh || true
printf '%s\n' 'nextgen ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/nextgen
chmod 440 /etc/sudoers.d/nextgen
visudo -cf /etc/sudoers.d/nextgen
if ! grep -q '^PubkeyAuthentication yes' /etc/ssh/sshd_config; then echo 'PubkeyAuthentication yes' >> /etc/ssh/sshd_config; fi
if ! grep -q '^PasswordAuthentication no' /etc/ssh/sshd_config; then echo 'PasswordAuthentication no' >> /etc/ssh/sshd_config; fi
if ! grep -q '^PermitRootLogin no' /etc/ssh/sshd_config; then echo 'PermitRootLogin no' >> /etc/ssh/sshd_config; fi
systemctl enable --now sshd
%end
"@
 [IO.File]::WriteAllText($Path,$ks,[Text.UTF8Encoding]::new($false))
 return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function New-TemporaryInstallPassword {
 $alphabet='ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%+'
 $bytes=New-Object byte[] 32;$rng=[Security.Cryptography.RandomNumberGenerator]::Create()
 try{$rng.GetBytes($bytes)}finally{$rng.Dispose()}
 $chars=New-Object char[] 32
 for($i=0;$i -lt $bytes.Length;$i++){$chars[$i]=$alphabet[[int]$bytes[$i]%$alphabet.Length]}
 return (-join $chars)
}
function ConvertTo-WindowsProcessArgument([string]$Value) {
 # Quote for the Windows CRT command-line parser; handles spaces, quotes and trailing slashes.
 if($null -eq $Value){return '""'}
 if($Value.Length -gt 0 -and $Value -notmatch '[\s"]'){return $Value}
 $builder=New-Object System.Text.StringBuilder
 [void]$builder.Append('"');$slashes=0
 foreach($ch in $Value.ToCharArray()){
  if($ch -eq '\'){$slashes++;continue}
  if($ch -eq '"'){
   [void]$builder.Append(('\' * ($slashes*2+1)));[void]$builder.Append('"');$slashes=0;continue
  }
  if($slashes -gt 0){[void]$builder.Append(('\' * $slashes));$slashes=0}
  [void]$builder.Append($ch)
 }
 if($slashes -gt 0){[void]$builder.Append(('\' * ($slashes*2)))}
 [void]$builder.Append('"');return $builder.ToString()
}
function Protect-VBoxManageOutput([string]$Text) {
 if($null -eq $Text){return ''}
 $safe=$Text
 # Redact complete VirtualBox key/value lines and command-line password arguments.
 $safe=[regex]::Replace($safe,'(?im)^(\s*(?:user-password|admin-password|password)\s*=\s*).*$','$1[REDACTED]')
 $safe=[regex]::Replace($safe,'(?i)(--password(?:=|\s+))("[^"]*"|''[^'']*''|[^\s,;]+)','$1[REDACTED]')
 return $safe
}
function Invoke-VBoxManageProcess([string]$VBoxManage,[string[]]$Arguments,[string]$Label) {
 $psi=New-Object System.Diagnostics.ProcessStartInfo
 $psi.FileName=$VBoxManage
 $psi.Arguments=(($Arguments | ForEach-Object { ConvertTo-WindowsProcessArgument ([string]$_) }) -join ' ')
 $psi.UseShellExecute=$false;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true;$psi.CreateNoWindow=$true
 $process=New-Object System.Diagnostics.Process;$process.StartInfo=$psi
 try{
  if(-not $process.Start()){throw "$Label could not start VBoxManage."}
  $stdoutTask=$process.StandardOutput.ReadToEndAsync();$stderrTask=$process.StandardError.ReadToEndAsync()
  $process.WaitForExit();$stdout=$stdoutTask.Result;$stderr=$stderrTask.Result
  $safeOutput=Protect-VBoxManageOutput (($stdout+"`n"+$stderr).Trim())
  if($process.ExitCode -ne 0){$detail=$safeOutput;throw "$Label failed with exit code $($process.ExitCode). $detail"}
  return $safeOutput
 }finally{$process.Dispose()}
}



function Send-VBoxKeySequence([string]$VBoxManage,[string]$VmName,[string[]]$Codes,[string]$Label) {
 # Send make/break bytes in one VBoxManage invocation so the extended-key prefix
 # is not separated by process startup or inter-command delays.
 $null=Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments (@('controlvm',$VmName,'keyboardputscancode')+$Codes) -Label ($Label+' scan sequence')
}
function Invoke-RockyBootMenuAutomation([string]$VBoxManage,[string]$VmName,[string]$VmDirectory,[string]$Label) {
 $before=Join-Path $VmDirectory ($VmName+'-grub-before.png')
 $selected=Join-Path $VmDirectory ($VmName+'-grub-selected-before-edit.png')
 $editor=Join-Path $VmDirectory ($VmName+'-grub-editor-before-args.png')
 $after=Join-Path $VmDirectory ($VmName+'-grub-after-kickstart-args.png')
 # Select the normal Install entry, then edit the kernel command line in the
 # *active Rocky ISO GRUB menu*. The generated VirtualBox auxiliary GRUB file
 # is not necessarily the BIOS menu actually displayed by the original ISO.
 Start-Sleep -Seconds 8
 try {$null=Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('controlvm',$VmName,'screenshotpng',$before) -Label ($Label+' capture GRUB before selection')} catch {}
 Send-VBoxKeySequence -VBoxManage $VBoxManage -VmName $VmName -Codes @('E0','48','E0','C8') -Label ($Label+' select normal Install entry')
 Start-Sleep -Milliseconds 900
 try {$null=Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('controlvm',$VmName,'screenshotpng',$selected) -Label ($Label+' capture selected Install entry')} catch {}
 # GRUB's edit screen starts at the menuentry line. Rocky 10.3 BIOS menu has
 # the linux command immediately below it. Move to that line, append arguments,
 # then boot the edited entry. This makes the args reach the real kernel cmdline.
 Send-VBoxKeySequence -VBoxManage $VBoxManage -VmName $VmName -Codes @('12','92') -Label ($Label+' open GRUB entry editor')
 Start-Sleep -Milliseconds 700
 Send-VBoxKeySequence -VBoxManage $VBoxManage -VmName $VmName -Codes @('E0','50','E0','D0') -Label ($Label+' move to kernel command line')
 Send-VBoxKeySequence -VBoxManage $VBoxManage -VmName $VmName -Codes @('E0','4F','E0','CF') -Label ($Label+' move to end of kernel command line')
 try {$null=Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('controlvm',$VmName,'screenshotpng',$editor) -Label ($Label+' capture GRUB editor before arguments')} catch {}
 $bootArgs=' inst.ks=cdrom:/ks.cfg inst.text'
 $null=Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('controlvm',$VmName,'keyboardputstring',$bootArgs) -Label ($Label+' append Kickstart and text-mode kernel arguments')
 Start-Sleep -Milliseconds 900
 $afterArgs=Join-Path $VmDirectory ($VmName+'-grub-editor-after-args.png')
 try {$null=Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('controlvm',$VmName,'screenshotpng',$afterArgs) -Label ($Label+' capture GRUB editor after arguments')} catch {}
 # F10 is GRUB's documented edit-screen boot action.
 Send-VBoxKeySequence -VBoxManage $VBoxManage -VmName $VmName -Codes @('44','C4') -Label ($Label+' boot edited Install entry with F10')
 Start-Sleep -Seconds 8
 try {$null=Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('controlvm',$VmName,'screenshotpng',$after) -Label ($Label+' capture installer after Kickstart handoff')} catch {}
 Write-RunnerLog ($Label+': captured GRUB editor before and after argument insertion. Verify the linux/linuxefi line visibly contains inst.ks=cdrom:/ks.cfg and inst.text before treating Kickstart as delivered. Anaconda/SSH acceptance remains pending.')
}
function Set-VBoxUnattendedMediaOrder([string]$VBoxManage,[string]$VmName,[string]$IsoPath,[string]$Label) {
    # Capture controller and path before any later -match overwrites PowerShell's $Matches.
    $info = (Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('showvminfo',$VmName,'--machinereadable') -Label ($Label + ' inspect optical media')) -split '\r?\n'
    $visoPath = $null
    $controller = $null
    foreach ($line in $info) {
        if ($line -match '^"(?<slot>[^"=]+)-(?<port>\d+)-(?<device>\d+)"="(?<path>.*)"$') {
            $slotName = [string]$Matches['slot']
            $pathValue = [string]$Matches['path']
            $candidate = $pathValue -replace '\\\\','\' -replace '\\"','"'
            if ($candidate -match '(?i)(\.viso$|aux.*iso)') {
                $visoPath = $candidate
                $controller = $slotName
                break
            }
        }
    }
    if (-not $visoPath -or -not (Test-Path -LiteralPath $visoPath)) {
        throw ($Label + ' could not locate the VirtualBox unattended auxiliary VISO. VM artifacts are preserved.')
    }
    if (-not $controller) { throw ($Label + ' could not determine the optical storage controller. VM artifacts are preserved.') }

    # Stable IDE layout: installer ISO at IDE-0-0, auxiliary VISO at IDE-0-1.
    foreach ($device in @(0,1)) {
        $slotPattern = '^"' + [regex]::Escape($controller) + '-0-' + $device + '"="(?<medium>.*)"$'
        $existingMedium = $null
        foreach ($slotEntry in $info) {
            $slotMatch = [regex]::Match([string]$slotEntry, $slotPattern)
            if ($slotMatch.Success) {
                $existingMedium = ($slotMatch.Groups['medium'].Value -replace '\\\\','\' -replace '\\\"','"').Trim()
                break
            }
        }
        # VirtualBox reports an empty optical slot as the literal value "none".
        # Detach only a real, non-empty medium; detaching "none" returns E_INVALIDARG.
        if ($existingMedium -and $existingMedium -ne 'none') {
            Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('storageattach',$VmName,'--storagectl',$controller,'--port','0','--device',[string]$device,'--type','dvddrive','--medium','none') -Label ($Label + ' detach existing DVD media') | Out-Null
        }
    }
    Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('storageattach',$VmName,'--storagectl',$controller,'--port','0','--device','0','--type','dvddrive','--medium',$IsoPath) -Label ($Label + ' attach Rocky Linux installer ISO') | Out-Null
    Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('storageattach',$VmName,'--storagectl',$controller,'--port','0','--device','1','--type','dvddrive','--medium',$visoPath) -Label ($Label + ' attach unattended auxiliary VISO') | Out-Null

    $verify = (Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('showvminfo',$VmName,'--machinereadable') -Label ($Label + ' verify installation media')) -split '\r?\n'
    $map = @{}
    foreach ($line in $verify) {
        if ($line -match '^"(?<slot>[^"=]+)-(?<port>\d+)-(?<device>\d+)"="(?<path>.*)"$') {
            $slotName = [string]$Matches['slot']
            $portNumber = [string]$Matches['port']
            $deviceNumber = [string]$Matches['device']
            $pathValue = [string]$Matches['path']
            $map[$slotName + '-' + $portNumber + '-' + $deviceNumber] = ($pathValue -replace '\\\\','\' -replace '\\"','"')
        }
    }
    $isoActual = $map[$controller + '-0-0']
    $visoActual = $map[$controller + '-0-1']
    if (-not $isoActual -or -not [string]::Equals([IO.Path]::GetFullPath($isoActual),[IO.Path]::GetFullPath($IsoPath),[StringComparison]::OrdinalIgnoreCase)) {
        throw ($Label + ' verification failed: Rocky Linux ISO is not attached at IDE port 0/device 0. VM artifacts are preserved.')
    }
    if (-not $visoActual -or -not [string]::Equals([IO.Path]::GetFullPath($visoActual),[IO.Path]::GetFullPath($visoPath),[StringComparison]::OrdinalIgnoreCase)) {
        throw ($Label + ' verification failed: unattended auxiliary VISO is not attached at IDE port 0/device 1. VM artifacts are preserved.')
    }
    Invoke-VBoxManageProcess -VBoxManage $VBoxManage -Arguments @('modifyvm',$VmName,'--boot1','dvd','--boot2','disk','--boot3','none','--boot4','none') -Label ($Label + ' set DVD-first installation boot order') | Out-Null
    return @{controller=$controller;iso=$isoActual;viso=$visoActual}
}


function Set-VBoxUnattendedBootConfig([string]$VmDirectory,[string]$AuxiliaryBasePath,[string]$KickstartPath,[string]$Label) {
 # VirtualBox 7.2 may expose the legacy extraInstallKernelParameters value
 # as "ks=cdrom:/ks.cfg" without putting it into the GRUB file. The installer
 # must receive the supported Anaconda inst.ks argument on its actual kernel
 # command line, so patch and re-read the GRUB file before allowing VM startup.
 if(-not (Test-Path -LiteralPath $KickstartPath)){throw ($Label+' Kickstart source is missing.')}
 $ks=[IO.File]::ReadAllText($KickstartPath)
 foreach($required in @('^#version=RHEL10','(?m)^text\s*$','(?m)^cdrom\s*$','(?m)^autopart\s+--type=lvm','(?m)^rootpw\s+--lock','(?m)^reboot\s*$','authorized_keys','sshd -t')){
  if($ks -notmatch $required){throw ($Label+' Kickstart validation failed: required directive/payload not found: '+$required)}
 }
 $searchRoots=@($VmDirectory,(Split-Path -Parent $AuxiliaryBasePath)) | Select-Object -Unique
 $candidates=@()
 foreach($rootPath in $searchRoots){
  if(Test-Path -LiteralPath $rootPath){
   $candidates+=@(Get-ChildItem -LiteralPath $rootPath -File -Recurse -ErrorAction SilentlyContinue | Where-Object {$_.Name -match '(?i)grub.*\.cfg$'})
  }
 }
 $candidates=@($candidates | Sort-Object FullName -Unique)
 if($candidates.Count -eq 0){throw ($Label+' could not find the generated VirtualBox GRUB configuration. Refusing to boot without verifying Kickstart handoff.')}
 $patchedFiles=@()
 foreach($file in $candidates){
  $content=[IO.File]::ReadAllText($file.FullName)
  $lines=[regex]::Split($content,'\r?\n')
  $changed=$false
  $defaultSeen=$false
  $timeoutSeen=$false
  for($j=0;$j -lt $lines.Length;$j++){
   if($lines[$j] -match '^\s*set\s+default='){$lines[$j]='set default=0';$defaultSeen=$true;$changed=$true}
   if($lines[$j] -match '^\s*set\s+timeout='){$lines[$j]='set timeout=15';$timeoutSeen=$true;$changed=$true}
  }
  if(-not $defaultSeen){$lines=@('set default=0')+$lines;$changed=$true}
  if(-not $timeoutSeen){$lines=@('set timeout=15')+$lines;$changed=$true}
  $kernelLineCount=0
  for($i=0;$i -lt $lines.Length;$i++){
   if($lines[$i] -match '^\s*(?:linux|linuxefi)\s+'){
    $kernelLineCount++
    $updated=[regex]::Replace($lines[$i],'\s+rd\.live\.check(?=\s|$)','')
    if($updated -notmatch '(?i)(?:^|\s)inst\.ks='){
     $updated+=' inst.ks=cdrom:/ks.cfg'
    }
    if($updated -notmatch '(?i)(?:^|\s)inst\.text(?:\s|$)'){$updated+=' inst.text'}
    if($updated -ne $lines[$i]){$lines[$i]=$updated;$changed=$true}
   }
  }
  if($kernelLineCount -eq 0){continue}
  if($changed){[IO.File]::WriteAllText($file.FullName,($lines -join "`n"),[Text.UTF8Encoding]::new($false))}
  $verified=[IO.File]::ReadAllText($file.FullName)
  if($verified -notmatch '(?i)inst\.ks=cdrom:/ks\.cfg' -or $verified -notmatch '(?i)inst\.text'){
   throw ($Label+' failed to inject and verify inst.ks=cdrom:/ks.cfg and inst.text in '+$file.FullName+'.')
  }
  if($verified -match '(?i)rd\.live\.check'){
   throw ($Label+' could not remove the media-check boot flag from '+$file.FullName+'.')
  }
  $patchedFiles+=,$file.FullName
  Write-Host ($Label+' patched and verified generated boot config: '+$file.FullName)
 }
 if($patchedFiles.Count -eq 0){throw ($Label+' found GRUB files but no Linux kernel boot entries to patch.')}
 # Verify that the Kickstart sidecar produced by VirtualBox is present and that
 # the VISO descriptor references the expected /ks.cfg destination.
 $ksSidecars=@()
 foreach($rootPath in $searchRoots){
  if(Test-Path -LiteralPath $rootPath){
   $ksSidecars+=@(Get-ChildItem -LiteralPath $rootPath -File -Recurse -ErrorAction SilentlyContinue | Where-Object {$_.Name -match '(?i)auxks.*\.cfg$'})
  }
 }
 if($ksSidecars.Count -eq 0){throw ($Label+' could not find the VirtualBox auxiliary Kickstart sidecar; refusing to boot.')}
 $expectedKsText=([IO.File]::ReadAllText($KickstartPath) -replace '\r\n','\n').Trim()
 $sidecarVerified=$false
 foreach($sidecar in $ksSidecars){
  $sidecarText=([IO.File]::ReadAllText($sidecar.FullName) -replace '\r\n','\n').Trim()
  if($sidecarText -eq $expectedKsText){$sidecarVerified=$true;break}
 }
 if(-not $sidecarVerified){throw ($Label+' found an auxiliary Kickstart sidecar, but its content does not exactly match generated ks.cfg. Refusing to boot.')}
 $visoFiles=@()
 foreach($rootPath in $searchRoots){
  if(Test-Path -LiteralPath $rootPath){
   $visoFiles+=@(Get-ChildItem -LiteralPath $rootPath -File -Recurse -ErrorAction SilentlyContinue | Where-Object {$_.Extension -ieq '.viso'})
  }
 }
 $visoMapped=$false
 foreach($viso in $visoFiles){
  $descriptor=[IO.File]::ReadAllText($viso.FullName)
  foreach($record in ($descriptor -split '\r?\n')){
   # VirtualBox VISO descriptors commonly encode mappings as `--file /ks.cfg=\"<source>\"` (destination first), while some versions emit source-first records. Accept either order, but require both names on the same --file mapping record.
   # VirtualBox's VISO descriptor stores file mappings as destination=source
   # tokens (for example '/ks.cfg=<path>\\unattended-auxks.cfg'); the token
   # does not necessarily contain a literal --file switch. Validate the actual
   # mapping pair rather than assuming a CLI switch is repeated in the descriptor.
   $hasDestination = $record -match '(?i)(?:^|[\s=\"''])(?:/|\\)?ks\.cfg(?:=|[\"''\s])'
   $hasSidecar = $record -match '(?i)(?:/|\\|=|[\"''])[^\r\n\"'']*unattended-auxks[^\r\n\"'']*\.cfg'
   if($hasDestination -and $hasSidecar){$visoMapped=$true;break}
  }
  if($visoMapped){break}
 }
 if(-not $visoMapped){throw ($Label+' could not verify that the auxiliary VISO maps the Kickstart sidecar to ks.cfg. VM will not start.')}
 return @($patchedFiles)
}

function Invoke-PersistentRockyVmProvisioning($GuestVm,[string]$JobId,[string]$CourseName,$Profile) {
 $vb=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
 if(-not (Test-Path -LiteralPath $vb)){throw 'VirtualBox is not installed; persistent VM provisioning cannot continue.'}
 if([string]$GuestVm.installation_method -ne 'kickstart' -or [string]$GuestVm.installation_type -ne 'minimal'){
  throw 'The signed guest manifest must explicitly request Rocky Linux Minimal with installation_method=kickstart.'
 }
 $sshKeygen=Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
 if(-not $sshKeygen){$sshKeygen=Get-Command ssh-keygen -ErrorAction SilentlyContinue}
 if(-not $sshKeygen){throw 'Windows OpenSSH Client (ssh-keygen) is required for secure, passwordless guest bootstrap. Install the Windows OpenSSH Client feature and reconnect the runner.'}
 $resourceDecision=Assert-LocalLabResources -Profile $Profile -GuestVm $GuestVm
 $vmName='NextGen-LocalLab-'+($JobId.Replace('-','').Substring(0,12))
 $vmBase=Join-Path $Root 'vms';New-Item -ItemType Directory -Force -Path $vmBase | Out-Null
 $vmDir=Join-Path $vmBase $vmName
 $diskPath=Join-Path $vmDir ($vmName+'.vdi')
 $keyBase=Join-Path $Root ('guest-ssh-'+$JobId.Replace('-',''))
 $privateKey=$keyBase;$publicKeyPath=$keyBase+'.pub'
 $sshPort=22000+([Convert]::ToInt32($JobId.Replace('-','').Substring(0,4),16)%20000)
 $existing=& $vb list vms 2>&1
 if(($existing -join "`n") -match [regex]::Escape('"'+$vmName+'"')){
  $info=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('showvminfo',$vmName,'--machinereadable') -Label 'Inspect existing job VM'
  if(($info -join "`n") -notmatch ('^name="'+[regex]::Escape($vmName)+'"')){throw 'A VM with the expected Local Lab name exists but could not be verified. No existing VM was modified.'}
  $idLine=($info | Where-Object {$_ -match '^description='} | Select-Object -First 1)
  if(-not $idLine -or $idLine -notmatch [regex]::Escape($JobId)){throw 'A VM name collision was detected. No existing VM was modified.'}
  if(-not (Test-Path -LiteralPath $privateKey) -or -not (Test-Path -LiteralPath $publicKeyPath)){throw 'The existing job VM is preserved, but its original SSH key pair is missing. Recovery cannot safely replace the key or modify the VM.'}
  $stateLine=($info | Where-Object {$_ -match '^VMState='} | Select-Object -First 1)
  if($stateLine -notmatch '="running"'){
   $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('startvm',$vmName,'--type','headless') -Label 'Restart existing job VM'
  }
  return @{vm_name=$vmName;state='existing_verified';vm_directory=$vmDir;disk_path=$diskPath;ssh_port=$sshPort;ssh_key_path=$privateKey;resource_decision=$resourceDecision;message='The existing VM belongs to this exact job. It was reused and started if powered off; no duplicate VM or disk was created.'}
 }
 $isoName='NextGen-LocalLab-'+$JobId.Substring(0,8)+'.iso'
 $iso=Get-VerifiedDownload -Url ([string]$GuestVm.provisioning_iso_url) -Sha256 ([string]$GuestVm.provisioning_iso_sha256) -FileName $isoName -JobId $JobId -LeaseToken $script:CurrentLeaseToken
 # Use the original checksum-verified Rocky ISO. No xorriso, MSYS2 or other
 # ISO-remastering utility is required on the student's Windows host.
 $bootIso=$iso
 New-Item -ItemType Directory -Force -Path $vmDir | Out-Null
 $ksPath=Join-Path $vmDir 'ks.cfg';$auxPath=Join-Path $vmDir 'unattended-aux'

 $privateKey=$keyBase;$publicKeyPath=$keyBase+'.pub'
 if(-not (Test-Path -LiteralPath $privateKey)){
  $keyOutput=& $sshKeygen.Source -q -t ed25519 -N '' -C ('nextgen-local-lab-'+$JobId) -f $privateKey 2>&1
  if($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $publicKeyPath)){throw ('Could not create the per-job guest SSH key pair: '+(($keyOutput|Out-String).Trim()))}
 }
 $pub=[IO.File]::ReadAllText($publicKeyPath).Trim()
  # Restrict the per-job private key to the current Windows account.
  & icacls.exe $privateKey /inheritance:r /grant:r ($env:USERNAME+':R') | Out-Null
  if($LASTEXITCODE -ne 0){throw 'Could not restrict access to the per-job guest SSH private key.'}
  $ksHash=New-LocalLabKickstart -Path $ksPath -SshPublicKey $pub
 $created=$false
 try {
  $guestOsType=if([string]::IsNullOrWhiteSpace([string]$GuestVm.os_type)){'RedHat_64'}else{[string]$GuestVm.os_type}
  $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('createvm','--name',$vmName,'--ostype',$guestOsType,'--basefolder',$vmBase,'--register') -Label 'Register Local Lab VM';$created=$true
  $description='NextGen Local Lab managed VM; JobId='+$JobId+'; Course='+$CourseName
  $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('modifyvm',$vmName,'--description',$description,'--memory',[string][int]($GuestVm.ram_gb*1024),'--cpus',[string][int]$GuestVm.cpus,'--ioapic','on','--boot1','dvd','--boot2','disk','--nic1','nat') -Label 'Configure Local Lab VM'
  $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('createmedium','disk','--filename',$diskPath,'--size',[string][int]($GuestVm.disk_gb*1024),'--format','VDI','--variant','Standard') -Label 'Create dedicated Local Lab disk'
  $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('storagectl',$vmName,'--name','SATA Controller','--add','sata','--controller','IntelAhci') -Label 'Create Local Lab SATA controller'
  $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('storageattach',$vmName,'--storagectl','SATA Controller','--port','0','--device','0','--type','hdd','--medium',$diskPath) -Label 'Attach dedicated Local Lab disk'
  # VirtualBox's unattended engine creates the auxiliary boot media and injects
  # the Kickstart script into the Rocky installer boot flow. No external host is needed.
  $temporaryInstallPassword=New-TemporaryInstallPassword
  try{
   $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('unattended','install',$vmName,('--iso='+$bootIso),('--script-template='+$ksPath),('--auxiliary-base-path='+$auxPath),'--locale=en_US','--time-zone=UTC',('--hostname='+$vmName.ToLowerInvariant()+'.local'),'--user=nextgen',('--password='+$temporaryInstallPassword),'--extra-install-kernel-parameters=inst.ks=cdrom:/ks.cfg inst.text') -Label 'Prepare unattended Rocky Linux installation'
  }finally{$temporaryInstallPassword=$null}
  $bootConfigs=Set-VBoxUnattendedBootConfig -VmDirectory $vmDir -AuxiliaryBasePath $auxPath -KickstartPath $ksPath -Label 'Production provisioning'
  $media=Set-VBoxUnattendedMediaOrder -VBoxManage $vb -VmName $vmName -IsoPath $bootIso -Label 'Production provisioning'
  $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('modifyvm',$vmName,('--natpf1=nextgen-ssh,tcp,127.0.0.1,'+$sshPort+',,22')) -Label 'Configure loopback-only guest SSH forwarding'
  $null=Invoke-VBoxManageProcess -VBoxManage $vb -Arguments @('startvm',$vmName,'--type','headless') -Label 'Start unattended Rocky Linux installation'
  Invoke-RockyBootMenuAutomation -VBoxManage $vb -VmName $vmName -VmDirectory $vmDir -Label 'Production boot selection'
  return @{vm_name=$vmName;state='kickstart_installing';vm_directory=$vmDir;disk_path=$diskPath;ssh_port=$sshPort;kickstart_sha256=$ksHash;ssh_key_path=$privateKey;resource_decision=$resourceDecision;message='Rocky Linux unattended installation started. Kickstart was generated locally and injected through VirtualBox unattended installation; no external Kickstart host is required. Guest SSH bootstrap and course health checks remain pending.'}
 } catch {
  # Never unregister or delete a VM automatically after an ambiguous failure.
  # Preserve partial artifacts for explicit admin recovery and diagnostics.
  throw ('Persistent VM provisioning stopped safely. VM artifacts, if created, were preserved for recovery. '+$_.Exception.Message)
 }
}


function Invoke-LocalLabSshProcess([string]$SshPath,[string[]]$Arguments,[string]$Label) {
 $psi=New-Object System.Diagnostics.ProcessStartInfo
 $psi.FileName=$SshPath
 $psi.Arguments=(($Arguments | ForEach-Object { ConvertTo-LocalLabProcessArgument ([string]$_) }) -join ' ')
 $psi.UseShellExecute=$false;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true;$psi.CreateNoWindow=$true
 $process=New-Object System.Diagnostics.Process;$process.StartInfo=$psi
 try{
  if(-not $process.Start()){throw ($Label+' could not start ssh.exe.')}
  $stdoutTask=$process.StandardOutput.ReadToEndAsync();$stderrTask=$process.StandardError.ReadToEndAsync()
  $process.WaitForExit();$stdout=$stdoutTask.Result;$stderr=$stderrTask.Result
  return [pscustomobject]@{ExitCode=[int]$process.ExitCode;StdOut=$stdout;StdErr=$stderr;Text=(($stdout+"`n"+$stderr).Trim())}
 }finally{$process.Dispose()}
}

function Wait-ForRockyGuestSsh($VmResult,[string]$JobId,[string]$LeaseToken,[int]$TimeoutMinutes=60) {
 $ssh=Get-Command ssh.exe -ErrorAction SilentlyContinue
 if(-not $ssh){$ssh=Get-Command ssh -ErrorAction SilentlyContinue}
 if(-not $ssh){throw 'Windows OpenSSH Client (ssh.exe) is required to verify the Rocky Linux guest. Install the Windows OpenSSH Client feature and retry.'}
 if(-not (Test-Path -LiteralPath $VmResult.ssh_key_path)){throw 'The job-specific guest SSH private key is missing. Guest verification cannot continue.'}
 $port=[int]$VmResult.ssh_port
 $key=[string]$VmResult.ssh_key_path
 $deadline=[DateTime]::UtcNow.AddMinutes($TimeoutMinutes)
 $lastRenewal=[DateTime]::UtcNow
 $lastDetail='Guest SSH is not accepting connections yet.'
 while([DateTime]::UtcNow -lt $deadline){
  try {
   if(([DateTime]::UtcNow-$lastRenewal).TotalSeconds -ge 45){
    $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$LeaseToken}
    $lastRenewal=[DateTime]::UtcNow
   }
   $args=@('-i',$key,'-p',[string]$port,'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL','-o','ConnectTimeout=3','-o','ServerAliveInterval=10','-o','ServerAliveCountMax=2','nextgen@127.0.0.1','cat /etc/rocky-release && test "$(systemctl is-active sshd)" = active && test -n "$(ip -4 route)" && sudo -n true')
   $sshResult=Invoke-LocalLabSshProcess -SshPath $ssh.Source -Arguments $args -Label 'Rocky Linux guest SSH readiness probe'
   if($sshResult.ExitCode -eq 0){
    $release=$sshResult.StdOut.Trim()
    if($release -notmatch '^Rocky Linux release 10(?:\.|\s)') { throw ('The guest responded over SSH but is not the expected Rocky Linux 10 release. Detected: '+$release) }
    return @{verified=$true;release=$release;ssh_port=$port;verified_at=[DateTime]::UtcNow.ToString('o')}
   }
   # ssh.exe commonly exits 255 while the guest is still installing or restarting.
   # Capture stderr as data; do not let PowerShell 5.1 NativeCommandError abort retries.
   $lastDetail=$sshResult.Text
   if($lastDetail -match '(?i)password|passphrase'){$lastDetail='[SSH diagnostic output redacted]'}
  } catch {
   if($_.Exception.Message -match 'not the expected Rocky Linux 10'){throw}
   $lastDetail=$_.Exception.Message
  }
  Start-Sleep -Seconds 3
 }
 throw ("Timed out waiting for Rocky Linux guest SSH and health checks after $TimeoutMinutes minutes. Last SSH detail: $lastDetail. The VM and disk are preserved for recovery; no existing VM was modified.")
}

function ConvertTo-LocalLabProcessArgument([string]$Value) {
 # Quote a single Windows process argument using CommandLineToArgvW-compatible escaping.
 $builder=New-Object System.Text.StringBuilder
 [void]$builder.Append('"')
 $slashes=0
 foreach($character in $Value.ToCharArray()){
  if($character -eq [char]92){$slashes++;continue}
  if($character -eq [char]34){
   if($slashes -gt 0){[void]$builder.Append(('\' * (($slashes*2)+1)))}else{[void]$builder.Append('\')}
   [void]$builder.Append('"')
  }else{
   if($slashes -gt 0){[void]$builder.Append(('\' * $slashes))}
   [void]$builder.Append($character)
  }
  $slashes=0
 }
 if($slashes -gt 0){[void]$builder.Append(('\' * ($slashes*2)))}
 [void]$builder.Append('"')
 return $builder.ToString()
}

function Install-RockyGuestPackages($VmResult,[string[]]$GuestPackages,[string]$JobId,[string]$LeaseToken) {
 if($null -eq $GuestPackages -or $GuestPackages.Count -lt 1 -or $GuestPackages.Count -gt 50){
  throw 'The signed manifest must contain between 1 and 50 approved Rocky Linux guest packages. No guest package installation was started.'
 }
 $validated=@()
 foreach($name in $GuestPackages){
  $package=[string]$name
  if($package -notmatch '^[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}$'){
   throw 'The signed manifest contains an invalid Rocky Linux package name. No guest package installation was started.'
  }
  if($validated -contains $package){throw ('Duplicate Rocky Linux package in signed manifest: '+$package)}
  $validated+=$package
 }
 $ssh=Get-Command ssh.exe -ErrorAction SilentlyContinue
 if(-not $ssh){$ssh=Get-Command ssh -ErrorAction SilentlyContinue}
 if(-not $ssh){throw 'Windows OpenSSH Client is required for Rocky Linux course package installation.'}
 if(-not (Test-Path -LiteralPath $VmResult.ssh_key_path)){throw 'The job-specific guest SSH private key is missing. Course package installation cannot continue.'}
 $packageArgs=$validated -join ' '
 $remoteCommand='sudo -n dnf -y --setopt=install_weak_deps=False install '+$packageArgs+' && for p in '+$packageArgs+'; do rpm -q "$p" >/dev/null 2>&1 || exit 31; done'
 $sshArgs=@('-i',[string]$VmResult.ssh_key_path,'-p',[string]$VmResult.ssh_port,'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL','-o','ConnectTimeout=5','-o','ServerAliveInterval=15','-o','ServerAliveCountMax=3','nextgen@127.0.0.1',$remoteCommand)
 $argumentLine=(($sshArgs | ForEach-Object { ConvertTo-LocalLabProcessArgument ([string]$_) }) -join ' ')
 $stdoutPath=Join-Path ([string]$VmResult.vm_directory) 'guest-package-install.stdout.log'
 $stderrPath=Join-Path ([string]$VmResult.vm_directory) 'guest-package-install.stderr.log'
 Remove-Item -LiteralPath $stdoutPath,$stderrPath -Force -ErrorAction SilentlyContinue
 $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$LeaseToken}
 $process=Start-Process -FilePath $ssh.Source -ArgumentList $argumentLine -PassThru -NoNewWindow -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
 $lastRenewal=[DateTime]::UtcNow;$renewalFailure=$null
 while(-not $process.HasExited){
  [void]$process.WaitForExit(20000)
  if(-not $process.HasExited -and ([DateTime]::UtcNow-$lastRenewal).TotalSeconds -ge 45){
   try{$null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$LeaseToken};$lastRenewal=[DateTime]::UtcNow}
   catch{$renewalFailure=$_.Exception.Message;break}
  }
 }
 if($renewalFailure){while(-not $process.HasExited){[void]$process.WaitForExit(5000)};throw ('The job lease could not be renewed during Rocky Linux package installation. The current DNF operation was allowed to finish; no further steps will run. '+$renewalFailure)}
 $stdout=if(Test-Path $stdoutPath){[IO.File]::ReadAllText($stdoutPath)}else{''}
 $stderr=if(Test-Path $stderrPath){[IO.File]::ReadAllText($stderrPath)}else{''}
 if($process.ExitCode -ne 0){throw ('Rocky Linux guest package installation or RPM verification failed (exit '+$process.ExitCode+'). '+(($stdout+' '+$stderr).Trim()))}
 $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$LeaseToken}
 return @{installed_packages=$validated;stdout_log=$stdoutPath;stderr_log=$stderrPath;exit_code=$process.ExitCode}
}

function Test-RockyGuestHealth($VmResult,[string[]]$GuestPackages) {
 $ssh=Get-Command ssh.exe -ErrorAction SilentlyContinue
 if(-not $ssh){$ssh=Get-Command ssh -ErrorAction SilentlyContinue}
 if(-not $ssh){throw 'Windows OpenSSH Client is required for final Rocky Linux health checks.'}
 $packages=($GuestPackages -join ' ')
 $remoteCommand='grep -q "^Rocky Linux release 10" /etc/rocky-release && test "$(systemctl is-active sshd)" = active && test -n "$(ip -4 route)" && sudo -n true && df -Pk / >/dev/null && test -w /tmp && for p in '+$packages+'; do rpm -q "$p" >/dev/null 2>&1 || exit 32; done'
 $args=@('-i',[string]$VmResult.ssh_key_path,'-p',[string]$VmResult.ssh_port,'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL','-o','ConnectTimeout=5','nextgen@127.0.0.1',$remoteCommand)
 $sshResult=Invoke-LocalLabSshProcess -SshPath $ssh.Source -Arguments $args -Label 'Final Rocky Linux health checks'
 if($sshResult.ExitCode -ne 0){throw ('Final Rocky Linux health checks failed. '+$sshResult.Text)}
 $release=$sshResult.StdOut.Trim()
 return @{schema_version=1;guest_os=$true;ssh=$true;sudo=$true;network=$true;disk=$true;course_packages=$true;all_passed=$true;package_count=$GuestPackages.Count;installed_packages=@($GuestPackages);release=$release;verified_at=[DateTime]::UtcNow.ToString('o')}
}

function Get-LocalLabPreflight {
 # If VirtualBox is already installed, run a bounded temporary VM startup
 # test. It creates no virtual disk or guest and removes only its own VM.
 $os=Get-CimInstance Win32_OperatingSystem
 $cs=Get-CimInstance Win32_ComputerSystem
 $cpu=Get-CimInstance Win32_Processor | Select-Object -First 1
 $disk=Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
 $vbPath=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
 $vbInstalled=Test-Path -LiteralPath $vbPath
 $vbVersion=$null
 if($vbInstalled){try{$vbVersion=((& $vbPath --version 2>$null | Select-Object -First 1) -join '').Trim()}catch{}}
 $vagrant=Get-Command vagrant -ErrorAction SilentlyContinue
 $vagrantVersion=$null
 if($vagrant){try{$vagrantVersion=((& $vagrant.Source --version 2>$null | Select-Object -First 1) -join '').Trim()}catch{}}
 $https=$false
 try{$null=Invoke-WebRequest -Uri ($SupabaseUrl.TrimEnd('/')+'/auth/v1/health') -Method Get -Headers @{apikey=$ApiKey} -UseBasicParsing -TimeoutSec 10;$https=$true}catch{try{if($_.Exception.Response){$https=$true}}catch{}}
 $ramGb=[Math]::Round(([double]$cs.TotalPhysicalMemory/1GB),1)
 $availableRamGb=[Math]::Round(([double]$os.FreePhysicalMemory*1KB/1GB),1)
 $cpuCount=[int](Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum
 $freeGb=if($disk){[Math]::Round(([double]$disk.FreeSpace/1GB),1)}else{0}
 $firmwareVirtualization=$null
 if($cpu -and $null -ne $cpu.VirtualizationFirmwareEnabled){$firmwareVirtualization=[bool]$cpu.VirtualizationFirmwareEnabled}
 $hypervisorPresent=[bool]$cs.HypervisorPresent
 $arch=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}

 # WMI virtualization indicators are informational only. They are known to
 # report false negatives on systems that can successfully run VirtualBox VMs.
 $windowsOk=($os.Caption -match 'Windows 10|Windows 11')
 $archOk=($arch -match 'AMD64|ARM64')
 $memoryOk=($ramGb -ge 8)
 $diskOk=($freeGb -ge 30)
 $checks=@(
  @{name='Windows';passed=$windowsOk;severity='blocker';detail=$os.Caption},
  @{name='64-bit architecture';passed=$archOk;severity='blocker';detail=$arch},
  @{name='Memory for recommended VM provisioning';passed=$memoryOk;severity='warning';detail=("$ramGb GB RAM; 8 GB recommended minimum for this profile")},
  @{name='Free disk space for VM provisioning';passed=$diskOk;severity='warning';detail=("$freeGb GB free on C:; 30 GB recommended minimum")},
  @{name='VirtualBox installation';passed=$vbInstalled;severity='action';detail=$(if($vbInstalled){$vbVersion}else{'Not installed; install after student consent'})},
  @{name='Vagrant installation';passed=([bool]$vagrant);severity='action';detail=$(if($vagrant){$vagrantVersion}else{'Not installed; install if selected provisioning method requires it'})},
  @{name='Hardware virtualization WMI indicator';passed=$true;severity='info';detail=("Firmware indicator: "+[string]$firmwareVirtualization+"; HypervisorPresent: "+[string]$hypervisorPresent+"; informational only, not an installation gate")},
  @{name='Supabase HTTPS connectivity';passed=$https;severity='blocker';detail=$(if($https){'Reachable'}else{'Not reachable'})}
 )
 $blockers=@($checks|Where-Object{$_.severity -eq 'blocker' -and -not $_.passed})
 $provisioningWarnings=@($checks|Where-Object{$_.severity -eq 'warning' -and -not $_.passed})
 $preflightPassed=($blockers.Count -eq 0)
 $vmCapability=$null
 $vmCapabilityDetail=if(-not $vbInstalled){'Not tested: VirtualBox is not installed.'}else{'VirtualBox VM startup test did not run.'}
 if($vbInstalled){
  Write-Host 'Running bounded VirtualBox VM capability test (temporary VM only; no disk or guest OS)...' -ForegroundColor Cyan
  $vmCapability=Test-VirtualBoxVmEngine -VBoxManage $vbPath
  $vmCapabilityDetail=[string]$vmCapability.detail
  if($vmCapability.passed){Write-Host ('VirtualBox VM capability: PASSED. '+$vmCapabilityDetail) -ForegroundColor Green}
  else{Write-Warning ('VirtualBox VM capability: FAILED. '+$vmCapabilityDetail)}
 }
 $provisioningReady=($preflightPassed -and $vbInstalled -and $memoryOk -and $diskOk -and $vmCapability -and $vmCapability.passed)
 return @{
  schema_version=4;checked_at=[DateTime]::UtcNow.ToString('o');hostname=$env:COMPUTERNAME
  windows_caption=$os.Caption;windows_version=$os.Version;architecture=$arch;ram_gb=$ramGb;available_ram_gb=$availableRamGb;cpu_count=$cpuCount;free_disk_gb=$freeGb
  virtualization_enabled=$firmwareVirtualization;hypervisor_present=$hypervisorPresent
  virtualization_wmi_is_informational=$true
  virtualbox_installed=$vbInstalled;virtualbox_version=$vbVersion
  virtualbox_vm_engine_test=$(if($null -ne $vmCapability){[bool]$vmCapability.passed}else{$null});virtualbox_vm_engine_detail=$vmCapabilityDetail
  vagrant_installed=([bool]$vagrant);vagrant_version=$vagrantVersion
  vagrant_provider_ready=([bool]$vagrant -and $vbInstalled)
  vm_provisioning_ready=$provisioningReady
  network_https=$https;passed=$preflightPassed
  provisioning_warnings=$provisioningWarnings;checks=$checks
 }
}

Write-Host 'NextGen Local Lab — Secure installer' -ForegroundColor Cyan
$script:LastWaitingState = $null
$preflightReport=Get-LocalLabPreflight
$vmCapabilityLabel=if($null -eq $preflightReport.virtualbox_vm_engine_test){'not tested (VirtualBox not installed)'}elseif($preflightReport.virtualbox_vm_engine_test){'PASSED'}else{'FAILED'}
Write-Host ("Preflight {0}; VirtualBox VM capability: {1}; VirtualBox: {2}; Vagrant: {3}." -f $(if($preflightReport.passed){'passed'}else{'needs attention'}),$vmCapabilityLabel,$(if($preflightReport.virtualbox_installed){$preflightReport.virtualbox_version}else{'not installed'}),$(if($preflightReport.vagrant_installed){$preflightReport.vagrant_version}else{'not installed (optional)'})) -ForegroundColor Cyan
if($preflightReport.virtualbox_vm_engine_detail){Write-Host ('VirtualBox test detail: '+$preflightReport.virtualbox_vm_engine_detail) -ForegroundColor DarkCyan}
while($true){
 try{
  $heartbeat=Invoke-RunnerApi @{action='heartbeat';hostname=$env:COMPUTERNAME;runner_version=$RunnerVersion;virtualbox_installed=$preflightReport.virtualbox_installed;virtualbox_version=$preflightReport.virtualbox_version;preflight_report=$preflightReport}
  $claim=Invoke-RunnerApi @{action='claim';device_id=$DeviceId;runner_version=$RunnerVersion;virtualbox_installed=(Test-Path (Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'))}
  if(-not $claim.job){
   if($claim.execution_enabled -eq $false -and $claim.queued_job){
    $waitingState='job_queued_validation'
    $waitingMessage='Approved Local Lab installation job is queued. Installation is paused until executor validation is complete. No software has been installed.'
   } elseif($claim.execution_enabled -eq $false){
    $waitingState='executor_validation'
    $waitingMessage='Device connected. Waiting for an approved Local Lab installation job. Installation remains safely paused.'
   } else {
    $waitingState='waiting_for_job'
    $waitingMessage='Device connected. No setup task is ready yet. This window will check automatically every 10 seconds.'
   }
   if($script:LastWaitingState -ne $waitingState){
    Write-Host $waitingMessage -ForegroundColor Yellow
    if($claim.blocked_reasons){
     foreach($reason in @($claim.blocked_reasons)){Write-Host ("  - "+[string]$reason) -ForegroundColor DarkYellow}
    }
    if($claim.readiness){
     $rdy=$claim.readiness
     Write-Host ("  Executor flags: installer={0}, executor={1}; signing key={2}; manifest={3}; host preflight={4}; fresh={5}" -f $rdy.installer_enabled,$rdy.executor_ready,$rdy.signing_key_configured,$rdy.manifest_ready,$rdy.host_preflight_ready,$rdy.host_preflight_fresh) -ForegroundColor DarkCyan
    }
    $script:LastWaitingState=$waitingState
   }
   Start-Sleep -Seconds 10
   continue
  }
  $script:LastWaitingState=$null
  $job=$claim.job
  $script:CurrentLeaseToken=$job.lease_token
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='running';progress=2;step='manifest';message='Your approved setup has started. Checking the signed installation instructions.'}
  $envl=Invoke-RunnerApi @{action='manifest';job_id=$job.id;lease_token=$job.lease_token}
  if(-not $envl.success){throw ($envl.error -or 'The approved installer instructions could not be loaded.')}
  Test-ManifestSignature $envl
  $manifest=$envl.payload_json|ConvertFrom-Json
  if($manifest.schema_version -ne '1' -or $manifest.job_id -ne $job.id -or $manifest.student_id -ne $job.student_id -or $manifest.course_id -ne $job.course_id){throw 'The signed installer instructions do not match this student, course and setup job.'}
  if([DateTime]::UtcNow -ge [DateTime]::Parse($manifest.expires_at).ToUniversalTime()){throw 'The signed installer instructions have expired. Ask your trainer to retry the setup.'}
  # VirtualBox is installed only for an approved, signed job and only after
  # explicit local consent plus the Windows UAC administrator approval.
  # VirtualBox is installed only for an approved, signed job and only after
  # explicit local consent plus the Windows UAC administrator approval.
  # If already installed, the installer function detects it and does not
  # download or reinstall it. If absent, it downloads and verifies Oracle's
  # signed installer before requesting elevation.
  $vbManage=Install-VirtualBoxIfMissing

  # Verify actual VM creation and startup capability after consent. Merely
  # finding VBoxManage.exe is not sufficient proof that the host can run VMs.
  # The test creates a uniquely named temporary VM and removes only that VM;
  # it never touches the student's existing registered/running VMs.
  Write-Host 'Checking actual VirtualBox VM startup capability...' -ForegroundColor Cyan
  $vmCapability=Test-VirtualBoxVmEngine -VBoxManage $vbManage
  if(-not $vmCapability.passed){
    throw ('VirtualBox is installed but VM startup validation failed: '+$vmCapability.detail+
      ' No course lab software was installed. Check Windows hypervisor settings, firmware virtualization and VirtualBox host drivers, then retry.')
  }
  Write-Host ('VirtualBox VM capability: READY. '+$vmCapability.detail) -ForegroundColor Green

  $count=$manifest.packages.Count;$index=0
  foreach($pkg in $manifest.packages){
   $index++;$progress=[Math]::Min(85,[int](5+($index/$count*75)))
   $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$job.id;lease_token=$job.lease_token}
   $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='running';progress=$progress;step='windows_prerequisites';message=("Checking "+$pkg.name+".")}
   if($pkg.type -ne 'msi'){throw 'The signed manifest contains an unsupported package type. No package was run.'}
   if(-not (Get-ProductInstalled $pkg.product_code)){
    $file=Join-Path $Root ([IO.Path]::GetFileName(([Uri]$pkg.url).AbsolutePath))
    if([string]::IsNullOrWhiteSpace([IO.Path]::GetFileName($file))){throw 'The approved package filename is invalid.'}
    Write-Host ("Downloading approved software: {0}" -f $pkg.name) -ForegroundColor Cyan
    $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$job.id;lease_token=$job.lease_token}
    Invoke-WebRequest -Uri $pkg.url -OutFile $file -UseBasicParsing -TimeoutSec 600
    $actual=(Get-FileHash -Path $file -Algorithm SHA256).Hash.ToLowerInvariant()
    if($actual -ne $pkg.sha256.ToLowerInvariant()){Remove-Item $file -Force;throw ("The download check failed for "+$pkg.name+". The file was removed and not installed.")}
    Write-Host ("Windows will ask you to approve installation of {0}." -f $pkg.name) -ForegroundColor Yellow
    $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$job.id;lease_token=$job.lease_token}
    # Keep the 600-second job lease alive while Windows Installer is running.
    # Do not launch another package if lease renewal fails. Let the current MSI
    # finish safely, then stop this job rather than continuing without ownership.
    $proc=Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i',"`"$file`"",'/qn','/norestart') -Verb RunAs -PassThru
    $lastRenewal=[DateTime]::UtcNow
    $leaseRenewalFailure=$null
    while(-not $proc.HasExited){
     [void]$proc.WaitForExit(20000)
     if(-not $proc.HasExited -and ([DateTime]::UtcNow-$lastRenewal).TotalSeconds -ge 45){
      try{
       $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$job.id;lease_token=$job.lease_token}
       $lastRenewal=[DateTime]::UtcNow
      }catch{$leaseRenewalFailure=$_.Exception.Message;break}
     }
    }
    if($leaseRenewalFailure){
     while(-not $proc.HasExited){[void]$proc.WaitForExit(5000)}
     throw ('The setup lease could not be renewed while Windows Installer was running. The current installer was allowed to finish, but no further packages will be started. '+$leaseRenewalFailure)
    }
    if($proc.ExitCode -notin @(0,3010)){throw ("Installation failed for "+$pkg.name+" (code "+$proc.ExitCode+").")}
    if(-not (Get-ProductInstalled $pkg.product_code)){throw ("The installation check did not find "+$pkg.name+" after setup.")}
   }
   Write-Host ("Completed: {0}" -f $pkg.name) -ForegroundColor Green
  }
  if(-not $manifest.guest_vm){throw 'The signed manifest does not include the required guest_vm provisioning definition. No persistent VM was created.'}
  $profile=Get-LocalLabCourseProfile -CourseName ([string]$manifest.course_name)
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='running';progress=55;step='resource_validation';message='Validating course resource requirements and Windows host capacity.'}
  $vmResult=Invoke-PersistentRockyVmProvisioning -GuestVm $manifest.guest_vm -JobId $job.id -CourseName ([string]$manifest.course_name) -Profile $profile
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='verification';progress=75;step='kickstart_installation';message=('Persistent Rocky Linux VM '+$vmResult.vm_name+' has started. Waiting for guest installation, SSH and base OS checks; Lab is not Ready yet.')}
  Write-Host ('Persistent VM stage: '+$vmResult.vm_name+' ('+$vmResult.state+').') -ForegroundColor Green
  Write-Host 'Waiting for unattended Rocky Linux installation and guest SSH validation...' -ForegroundColor Cyan
  $guestCheck=Wait-ForRockyGuestSsh -VmResult $vmResult -JobId $job.id -LeaseToken $job.lease_token -TimeoutMinutes 60
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='verification';progress=88;step='guest_os_verification';message=('Guest OS verified over SSH: '+$guestCheck.release+'. Installing the approved course software.')}
  Write-Host ('Guest OS verification passed: '+$guestCheck.release) -ForegroundColor Green
  $guestPackages=@($manifest.guest_packages | ForEach-Object {[string]$_})
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='verification';progress=90;step='guest_course_packages';message='Installing approved repository packages from the signed Rocky Linux manifest.'}
  $guestInstall=Install-RockyGuestPackages -VmResult $vmResult -GuestPackages $guestPackages -JobId $job.id -LeaseToken $job.lease_token
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='verification';progress=97;step='guest_health_checks';message='Course packages installed. Running final Rocky Linux, SSH, sudo, network, disk and RPM verification.'}
  $healthReport=Test-RockyGuestHealth -VmResult $vmResult -GuestPackages $guestPackages
  if(-not $healthReport.all_passed){throw 'Final guest health report did not pass every required check. Lab Ready was not reported.'}
  $completed=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='completed';progress=100;step='lab_ready';message=('Rocky Linux '+$guestCheck.release+' is ready. '+$guestPackages.Count+' approved course packages and all guest health checks passed.');health_report=$healthReport}
  if(-not $completed.success -or $completed.job.status -ne 'completed'){throw 'The backend did not confirm Local Lab completion. The VM and logs are preserved; Lab Ready was not confirmed.'}
  Write-Host ('LOCAL LAB READY: '+$vmResult.vm_name+'; '+$guestPackages.Count+' approved course packages verified.') -ForegroundColor Green
 }catch{
  $failure=$_.Exception.Message
  if($failure -like 'LOCAL_LAB_AUTHENTICATION_REQUIRED:*'){
   Write-Warning $failure
   Write-Host 'Runner stopped to prevent repeated unauthorized requests. Repair the device connection in the Student Portal, then start the newly generated command.' -ForegroundColor Yellow
   break
  }
  if($failure -like 'LOCAL_LAB_ACCESS_DENIED:*'){
   Write-Warning $failure
   break
  }
  Write-Warning ('Setup paused safely: '+$failure)
 }
 Start-Sleep -Seconds 10
}
