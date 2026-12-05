# NextGen DevSecOps AI - Local Lab signed package executor v443
# This executor is fail-closed. It only installs MSI packages from a signed,
# job-bound manifest. VM provisioning and course-tool installation are separate stages.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$SupabaseUrl,
 [Parameter(Mandatory=$true)][string]$ApiKey,
 [switch]$UseExistingRegistration
)
$ErrorActionPreference='Stop'
$RunnerVersion='v443'
$Base=$SupabaseUrl.TrimEnd('/')+'/functions/v1/local-lab-runner'
$Root=Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner'
$TokenFile=Join-Path $Root 'runner-token.dpapi'
$DeviceFile=Join-Path $Root 'device-id.txt'
if(!(Test-Path $TokenFile) -or !(Test-Path $DeviceFile)){throw 'This computer is not registered. Use the Student Portal one-time connection process first.'}
$secure=Get-Content $TokenFile -Raw|ConvertTo-SecureString
$ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try{$RunnerToken=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)}
$DeviceId=(Get-Content $DeviceFile -Raw).Trim()
function Invoke-RunnerApi([hashtable]$Body){
 $headers=@{apikey=$ApiKey;'x-runner-token'=$RunnerToken}
 Invoke-RestMethod -Method Post -Uri $Base -Headers $headers -ContentType 'application/json' -Body ($Body|ConvertTo-Json -Depth 12)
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
Write-Host 'NextGen Local Lab — Secure installer' -ForegroundColor Cyan
Write-Host 'Your computer is registered. Checking for approved lab setup work...' -ForegroundColor Cyan
while($true){
 try{
  $heartbeat=Invoke-RunnerApi @{action='heartbeat';hostname=$env:COMPUTERNAME;runner_version=$RunnerVersion;virtualbox_installed=(Test-Path (Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'))}
  $claim=Invoke-RunnerApi @{action='claim';device_id=$DeviceId;runner_version=$RunnerVersion;virtualbox_installed=(Test-Path (Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'))}
  if(-not $claim.job){Write-Host 'No installation job has been assigned yet. Keep this window open.' -ForegroundColor Yellow;Start-Sleep 30;continue}
  $job=$claim.job
  $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='running';progress=2;step='manifest';message='Your approved setup has started. Checking the signed installation instructions.'}
  $envl=Invoke-RunnerApi @{action='manifest';job_id=$job.id;lease_token=$job.lease_token}
  if(-not $envl.success){throw ($envl.error -or 'The approved installer instructions could not be loaded.')}
  Test-ManifestSignature $envl
  $manifest=$envl.payload_json|ConvertFrom-Json
  if($manifest.schema_version -ne '1' -or $manifest.job_id -ne $job.id -or $manifest.student_id -ne $job.student_id -or $manifest.course_id -ne $job.course_id){throw 'The signed installer instructions do not match this student, course and setup job.'}
  if([DateTime]::UtcNow -ge [DateTime]::Parse($manifest.expires_at).ToUniversalTime()){throw 'The signed installer instructions have expired. Ask your trainer to retry the setup.'}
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
    $proc=Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i',"`"$file`"",'/qn','/norestart') -Verb RunAs -Wait -PassThru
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
  Write-Warning ('Setup paused safely: '+$_.Exception.Message)
 }
 Start-Sleep -Seconds 30
}
