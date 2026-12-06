# NextGen DevSecOps AI - Local Lab capability-based preflight and VM provider readiness v319
# Consolidated v319 runner with safe VirtualBox native-command cleanup.
# Fail-closed: signed, job-bound MSI prerequisites only.
# This build does NOT provision Rocky Linux, run Ansible, install course tools,
# or report Lab Ready. Do not enable executor flags until the v454 acceptance
# checklist has passed on a controlled Windows/Supabase pilot.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$SupabaseUrl,
 [Parameter(Mandatory=$true)][string]$ApiKey,
 [string]$EnrollmentCode,
 [switch]$UseExistingRegistration,
 [switch]$ResetRegistration
)
$ErrorActionPreference='Stop'
$RunnerVersion='v319'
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
  schema_version=3;checked_at=[DateTime]::UtcNow.ToString('o');hostname=$env:COMPUTERNAME
  windows_caption=$os.Caption;windows_version=$os.Version;architecture=$arch;ram_gb=$ramGb;free_disk_gb=$freeGb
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
    $waitingMessage='Device connected. No setup task is ready yet. This window will check automatically every 30 seconds.'
   }
   if($script:LastWaitingState -ne $waitingState){Write-Host $waitingMessage -ForegroundColor Yellow;$script:LastWaitingState=$waitingState}
   Start-Sleep -Seconds 30
   continue
  }
  $script:LastWaitingState=$null
  $job=$claim.job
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
  # This release intentionally does not report Lab Ready. The manifest currently covers
  # approved MSI prerequisites only; VM creation, course tools and health checks are required.
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='failed';progress=85;step='executor_scope';message='Verified Windows prerequisites are installed. Rocky Linux virtual machine, course tools and final lab health checks are not yet configured. Your trainer must complete the remaining setup stage.'}
  Write-Host 'Windows prerequisite stage completed. Lab setup is not yet ready; VM and course configuration are still required.' -ForegroundColor Yellow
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
 Start-Sleep -Seconds 30
}
