# NextGen DevSecOps AI - Internal Local Lab manifest-driven staged Rocky Kickstart provisioning v392.39
# v328 fixes the reserved $Host variable collision and retains RSA-PSS-SHA256 verification
# using Windows PowerShell 5.1-compatible RSA public-key import.
# Production execution remains gated by backend feature flags and signed manifest readiness.
param(
 [string]$SupabaseUrl,
 [string]$ApiKey,
 [string]$EnrollmentCode,
 [switch]$ResetRegistration
)
if([string]::IsNullOrWhiteSpace($SupabaseUrl)){throw 'SupabaseUrl is required.'}
if([string]::IsNullOrWhiteSpace($ApiKey)){throw 'ApiKey is required.'}
if([string]::IsNullOrWhiteSpace($EnrollmentCode)){$EnrollmentCode=[string]$env:NEXTGEN_LOCAL_LAB_ENROLLMENT_CODE}
$env:NEXTGEN_LOCAL_LAB_ENROLLMENT_CODE=$null
if([string]::IsNullOrWhiteSpace($EnrollmentCode)){throw 'EnrollmentCode is required.'}
$ErrorActionPreference='Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false); $OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch {}
$RunnerVersion='v393.34'
$Base=$SupabaseUrl.TrimEnd('/')+'/functions/v1/local-lab-runner'
$Root=Join-Path $env:LOCALAPPDATA 'NextGen\LocalLabRunner'
$TokenFile=Join-Path $Root 'runner-token.dpapi'
$DeviceFile=Join-Path $Root 'device-id.txt'
$LogFile=Join-Path $Root 'runner-execution.log'
[void][System.IO.Directory]::CreateDirectory([string]$Root)

function Write-RunnerLog([string]$Message,[string]$Level='INFO') {
 try {
  $line='[{0}] [{1}] {2}' -f [DateTime]::UtcNow.ToString('o'),$Level,($Message -replace '[\r\n]+',' ')
  Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
 } catch {}
}

Write-RunnerLog ('RUNNER_IDENTITY version='+$RunnerVersion+' script='+$PSCommandPath+' sha256='+((Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash))

function Ensure-LocalLabDirectorySafe {
 param(
  [Parameter(Mandatory=$true)][ValidateNotNullOrEmpty()][string]$DirectoryPath,
  [Parameter(Mandatory=$true)][ValidateNotNullOrEmpty()][string]$StageName
 )
 $fullPath=$null
 try {
  $fullPath=[System.IO.Path]::GetFullPath([string]$DirectoryPath)
  if([string]::IsNullOrWhiteSpace($fullPath)){throw 'Resolved directory path is empty.'}
  # Use the .NET directory API directly; it is idempotent and does not
  # create, replace, or remove any existing VM, disk, or key files.
  $directoryInfo=[System.IO.Directory]::CreateDirectory([string]$fullPath)
  if($null -eq $directoryInfo -or -not [System.IO.Directory]::Exists([string]$fullPath)){
   throw 'Windows did not confirm that the working directory exists after creation.'
  }
  Write-RunnerLog ($StageName+' ready; path='+$fullPath)
  return [string]$fullPath
 } catch {
  $exception=$_.Exception
  $detail='type='+$exception.GetType().FullName+
   '; message='+$exception.Message+
   '; error_id='+$_.FullyQualifiedErrorId+
   '; category='+$_.CategoryInfo.ToString()+
   '; position='+$_.InvocationInfo.PositionMessage+
   '; stack='+$_.ScriptStackTrace
  if($null -ne $fullPath){Write-RunnerLog ($StageName+' failed; path='+$fullPath+'; '+$detail) 'ERROR'}
  else{Write-RunnerLog ($StageName+' failed; input_path='+[string]$DirectoryPath+'; '+$detail) 'ERROR'}
  throw ($StageName+' failed: '+$exception.Message+' (path: '+[string]$DirectoryPath+')')
 }
}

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
if($ResetRegistration){
 Write-RunnerLog "Fresh credential redemption explicitly requested; existing device identity retained; old token will not be used."
}else{
 $RunnerToken=Read-RunnerToken
}
if(-not $RunnerToken){
 if($EnrollmentCode -notmatch '^[a-f0-9]{36}$'){throw 'This computer has no usable saved registration. Start a fresh one-time connection from the Student Portal; the existing device ID will be retained.'}
 Write-RunnerLog "Enrollment redemption started; reset_registration=$([bool]$ResetRegistration); device_id=$DeviceId; runner_version=$RunnerVersion"
 $redeemBody=@{action='redeem';enrollment_code=$EnrollmentCode;device_id=$DeviceId;hostname=$env:COMPUTERNAME;os_version=(Get-CimInstance Win32_OperatingSystem).Caption;runner_version=$RunnerVersion}
 $redeemHeaders=@{apikey=$ApiKey}
 try {
  $redeem=Invoke-RestMethod -Method Post -Uri $Base -Headers $redeemHeaders -ContentType 'application/json' -Body ($redeemBody|ConvertTo-Json -Depth 8) -TimeoutSec 45
 } catch {
  $status='not received';$body='';$exception=$_.Exception
  try{
   $response=$exception.Response
   if($null -ne $response){
    try{$status=[string][int]$response.StatusCode}catch{}
    $stream=$response.GetResponseStream()
    if($null -ne $stream){
     $reader=New-Object System.IO.StreamReader($stream)
     try{$body=$reader.ReadToEnd()}finally{$reader.Dispose()}
    }
   }
  }catch{}
  $safe=''
  try{$payload=$body|ConvertFrom-Json -ErrorAction Stop;if($payload.error){$safe=[string]$payload.error}elseif($payload.message){$safe=[string]$payload.message}}catch{}
  if([string]::IsNullOrWhiteSpace($safe)){$safe=[string]$exception.Message}
  if([string]::IsNullOrWhiteSpace($safe)){$safe='The request failed without an HTTP response or exception message.'}
  if($safe.Length -gt 1200){$safe=$safe.Substring(0,1200)}
  $inner=''
  if($exception.InnerException){$inner='; inner='+$exception.InnerException.GetType().FullName+': '+$exception.InnerException.Message}
  Write-RunnerLog ("Enrollment redemption failed; http_status=$status; exception_type="+$exception.GetType().FullName+"; device_id=$DeviceId; detail=$safe"+$inner) 'ERROR'
  throw ("LOCAL_LAB_ENROLLMENT_REDEMPTION_FAILED: HTTP $status. $safe. The previous credential file and device identity were preserved. Check the network connection and retry with a newly generated Student Portal code if this one has expired.")
 }
 if(-not $redeem.success -or -not $redeem.runner_token){throw ($redeem.error -or 'The registration service did not return a new device credential. The previous credential file was preserved.')}
 Save-RunnerToken ([string]$redeem.runner_token)
 $RunnerToken=Read-RunnerToken
 Write-RunnerLog ("Device credential saved and read back successfully; runner_id="+[string]$redeem.runner_id+"; device_id=$DeviceId; runner_version=$RunnerVersion")
}
function Invoke-RunnerApi([hashtable]$Body){
 $actionName=[string]$Body.action
 $headers=@{apikey=$ApiKey;'x-runner-token'=$RunnerToken}
 $safeJob=if($Body.job_id){[string]$Body.job_id}else{''}
 Write-RunnerLog ("API request started: action=$actionName; job_id=$safeJob")
 try {
  $response=Invoke-RestMethod -Method Post -Uri $Base -Headers $headers -ContentType 'application/json' -Body ($Body|ConvertTo-Json -Depth 12) -TimeoutSec 45
  # Supabase may return an application-level failure with HTTP 200. Never treat
  # success:false as a successful lease transition or continue provisioning.
  if($null -ne $response.PSObject.Properties['success'] -and $response.success -eq $false){
   $apiError=[string]$response.error
   if([string]::IsNullOrWhiteSpace($apiError)){$apiError='The backend returned success=false without an error message.'}
   Write-RunnerLog ("API rejected action=$actionName; job_id=$safeJob; error=$apiError") 'ERROR'
   throw ("LOCAL_LAB_API_REJECTED: action '$actionName' was rejected: $apiError")
  }
  Write-RunnerLog ("API request succeeded: action=$actionName; job_id=$safeJob")
  return $response
 } catch {
  $status=$null
  $requestBody=''
  try {
   $resp=$_.Exception.Response
   if($resp){
    if($resp.StatusCode){$status=[int]$resp.StatusCode}
    $stream=$resp.GetResponseStream()
    if($stream){$reader=New-Object System.IO.StreamReader($stream);try{$requestBody=$reader.ReadToEnd()}finally{$reader.Dispose()}}
   }
  } catch {}
  $reference=''
  $diagnosticParts=@()
  try {
   $payload=$requestBody|ConvertFrom-Json -ErrorAction Stop
   if($payload.request_id){$reference=[string]$payload.request_id}
   if($payload.action){$actionName=[string]$payload.action}
   if($payload.code){$diagnosticParts+=('code='+[string]$payload.code)}
   if($payload.error){$diagnosticParts+=('error='+[string]$payload.error)}
   # v324 Edge Function returns these fields for authenticated runner requests.
   # Preserve them in the local log instead of discarding the database exception.
   if($payload.diagnostic_message){$diagnosticParts+=('diagnostic_message='+[string]$payload.diagnostic_message)}
   if($payload.diagnostic_details){$diagnosticParts+=('diagnostic_details='+[string]$payload.diagnostic_details)}
   if($payload.diagnostic_hint){$diagnosticParts+=('diagnostic_hint='+[string]$payload.diagnostic_hint)}
   if($diagnosticParts.Count -gt 0){$requestBody=$diagnosticParts -join '; '}
  } catch {}
  $detail=$_.Exception.Message
  if($requestBody){$detail += '; response='+$requestBody}
  if($reference){$detail += '; reference='+$reference}
  Write-RunnerLog ("API request failed: action=$actionName; job_id=$safeJob; http_status=$status; detail=$detail") 'ERROR'
  if($status -eq 401){throw 'LOCAL_LAB_AUTHENTICATION_REQUIRED: The saved device credential is no longer accepted. Stop this runner and use Repair Device Connection in the Student Portal to generate a fresh one-time code. No installation was started.'}
  if($status -eq 403){throw 'LOCAL_LAB_ACCESS_DENIED: The device is not authorized for this Local Lab assignment. Contact your trainer.'}
  if($status -ge 500){
   if($reference){throw ("LOCAL_LAB_BACKEND_ERROR: Supabase returned HTTP $status during '$actionName'. Reference: $reference. Check Supabase Edge Function logs using this reference. No installation was started.")}
   throw ("LOCAL_LAB_BACKEND_ERROR: Supabase returned HTTP $status during '$actionName'. Check the local-lab-runner Edge Function logs. No installation was started.")
  }
  if($_.Exception.Message -like 'LOCAL_LAB_API_REJECTED:*'){throw}
  throw ("LOCAL_LAB_API_ERROR: action '$actionName' failed. $detail")
 }
}
function Invoke-RunnerHeartbeat([hashtable]$Body){
 # Heartbeat is safe to retry: it does not claim a job or change a lease.
 # Each Invoke-RunnerApi call creates a fresh HTTP request/connection.
 $delays=@(2,5,10)
 for($attempt=0;$attempt -le $delays.Count;$attempt++){
  try {
   return Invoke-RunnerApi $Body
  } catch {
   $failure=$_.Exception.Message
   # Never retry revoked credentials, authorization failures, or explicit API rejection.
   if($failure -like 'LOCAL_LAB_AUTHENTICATION_REQUIRED:*' -or
      $failure -like 'LOCAL_LAB_ACCESS_DENIED:*' -or
      $failure -like 'LOCAL_LAB_API_REJECTED:*'){
    throw
   }
   $transient=($failure -like 'LOCAL_LAB_API_ERROR:*' -or
               $failure -like 'LOCAL_LAB_BACKEND_ERROR:*')
   if(-not $transient -or $attempt -ge $delays.Count){throw}
   $delay=$delays[$attempt]
   Write-RunnerLog ("Heartbeat connection failed; retry $($attempt+1)/$($delays.Count) in ${delay}s. "+$failure) 'WARN'
   Start-Sleep -Seconds $delay
  }
 }
}
function Send-RunnerProgress([hashtable]$Body){
 # Progress is informative, not an authorization mechanism. Retryable reporting
 # failures are logged; lease renewal, manifest, claim and completion remain strict.
 try { return Invoke-RunnerApi $Body }
 catch {
  $progressFailure=$_.Exception.Message
  if($progressFailure -notlike 'LOCAL_LAB_BACKEND_ERROR:*'){throw}
  Write-RunnerLog ("Progress update deferred; action="+[string]$Body.action+"; step="+[string]$Body.step+"; detail="+$progressFailure) 'WARN'
  return $null
 }
}
function Get-ProductInstalled([string]$ProductCode){
 $keys=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\'+$ProductCode,
         'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\'+$ProductCode)
 foreach($key in $keys){if(Test-Path $key){return $true}}
 return $false
}
function Read-DerElement([byte[]]$Bytes,[int]$Offset) {
 if($Offset -lt 0 -or $Offset -ge $Bytes.Length){throw 'Invalid DER public-key structure.'}
 $tag=[int]$Bytes[$Offset]
 $pos=$Offset+1
 if($pos -ge $Bytes.Length){throw 'Truncated DER public-key length.'}
 $first=[int]$Bytes[$pos]; $pos++
 if(($first -band 0x80) -eq 0){$length=$first}
 else {
  $count=$first -band 0x7F
  if($count -eq 0 -or $count -gt 4 -or ($pos+$count) -gt $Bytes.Length){throw 'Unsupported DER public-key length.'}
  $length=0
  for($i=0;$i -lt $count;$i++){$length=($length -shl 8) -bor [int]$Bytes[$pos];$pos++}
 }
 if($length -lt 0 -or ($pos+$length) -gt $Bytes.Length){throw 'DER public-key element exceeds its buffer.'}
 return [pscustomobject]@{Tag=$tag;ContentOffset=$pos;Length=$length;NextOffset=($pos+$length)}
}
function Get-RsaParametersFromSubjectPublicKeyInfo([string]$Pem) {
 $base64=($Pem -replace '-----BEGIN PUBLIC KEY-----','' -replace '-----END PUBLIC KEY-----','' -replace '\s','')
 try{$der=[Convert]::FromBase64String($base64)}catch{throw 'The embedded RSA public key is not valid PEM/base64.'}
 $outer=Read-DerElement $der 0
 if($outer.Tag -ne 0x30 -or $outer.NextOffset -ne $der.Length){throw 'The embedded RSA public key has an invalid outer sequence.'}
 $algorithm=Read-DerElement $der $outer.ContentOffset
 if($algorithm.Tag -ne 0x30){throw 'The embedded public key algorithm identifier is invalid.'}
 $bitString=Read-DerElement $der $algorithm.NextOffset
 if($bitString.Tag -ne 0x03 -or $bitString.Length -lt 2){throw 'The embedded RSA public key bit string is invalid.'}
 if($der[$bitString.ContentOffset] -ne 0){throw 'The embedded RSA public key has unsupported unused bits.'}
 $rsaDerOffset=$bitString.ContentOffset+1
 $rsaSequence=Read-DerElement $der $rsaDerOffset
 if($rsaSequence.Tag -ne 0x30 -or $rsaSequence.NextOffset -ne $bitString.NextOffset){throw 'The embedded RSA key sequence is malformed.'}
 $modulusElement=Read-DerElement $der $rsaSequence.ContentOffset
 $exponentElement=Read-DerElement $der $modulusElement.NextOffset
 if($modulusElement.Tag -ne 0x02 -or $exponentElement.Tag -ne 0x02 -or $exponentElement.NextOffset -ne $rsaSequence.NextOffset){throw 'The embedded RSA modulus/exponent is malformed.'}
 $modulus=New-Object byte[] $modulusElement.Length
 [Array]::Copy($der,$modulusElement.ContentOffset,$modulus,0,$modulusElement.Length)
 $exponent=New-Object byte[] $exponentElement.Length
 [Array]::Copy($der,$exponentElement.ContentOffset,$exponent,0,$exponentElement.Length)
 while($modulus.Length -gt 1 -and $modulus[0] -eq 0){$modulus=$modulus[1..($modulus.Length-1)]}
 while($exponent.Length -gt 1 -and $exponent[0] -eq 0){$exponent=$exponent[1..($exponent.Length-1)]}
 $parameters=New-Object System.Security.Cryptography.RSAParameters
 $parameters.Modulus=[byte[]]$modulus
 $parameters.Exponent=[byte[]]$exponent
 return $parameters
}
function Test-ManifestSignature($Envelope){
 if($Envelope.signature_algorithm -ne 'RSA-PSS-SHA256'){throw 'The installer signature algorithm is not supported.'}
 if([string]::IsNullOrWhiteSpace([string]$Envelope.payload_json)){throw 'The signed manifest did not include its original payload bytes.'}
 $payloadJson=[string]$Envelope.payload_json
 $signatureHex=[string]$Envelope.signature
 # Validate and decode the hexadecimal signature before cryptographic verification.
 if([string]::IsNullOrWhiteSpace($signatureHex) -or ($signatureHex.Length % 2) -ne 0 -or $signatureHex -notmatch '^[0-9A-Fa-f]+$'){
  throw 'The signed manifest signature is not a valid even-length hexadecimal value. No installation was started.'
 }
 if($signatureHex.Length -ne 768){throw 'The signed manifest signature length does not match the expected 3072-bit RSA key. No installation was started.'}
 $data=[Text.Encoding]::UTF8.GetBytes($payloadJson)
 $sig=New-Object byte[] ($signatureHex.Length / 2)
 for($i=0;$i -lt $signatureHex.Length;$i+=2){$sig[$i/2]=[Convert]::ToByte($signatureHex.Substring($i,2),16)}
 $publicKeyPem=@'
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
'@
 $rsa=$null
 try {
  # Windows PowerShell 5.1/.NET Framework does not implement RSA.ImportFromPem.
  # Import the DER SubjectPublicKeyInfo as RSAParameters into CNG instead.
  $rsa=New-Object System.Security.Cryptography.RSACng
  $rsa.ImportParameters((Get-RsaParametersFromSubjectPublicKeyInfo $publicKeyPem))
  if(-not $rsa.VerifyData($data,[byte[]]$sig,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pss)){
   throw 'The installer signature is invalid. No software was installed.'
  }
 }catch{
  throw ('Manifest RSA-PSS verification failed safely: '+$_.Exception.Message)
 }finally{if($null -ne $rsa){$rsa.Dispose()}}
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
  $modify=& $VBoxManage modifyvm $testName --memory 6144 --cpus 1 --ioapic on 2>&1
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
  $detail='VirtualBox successfully started a temporary 6 GB 64-bit Red Hat-compatible VM. No disk or guest OS was attached.'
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

 if($env:NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED -ne '1'){
  throw 'VirtualBox is not installed. Approve its installation in the NextGen Local Lab EXE, or install VirtualBox manually before retrying. No VM provisioning was started.'
 }
 $env:NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED=$null
 Write-Host "VirtualBox $installerVersion is required. Downloading the official installer after your explicit approval." -ForegroundColor Cyan
 Write-Host "Windows will ask for administrator approval only if driver installation requires it." -ForegroundColor Yellow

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

function Install-OpenSSHClientIfMissing {
 $sshPath=Join-Path $env:WINDIR 'System32\OpenSSH\ssh-keygen.exe'
 if(Test-Path -LiteralPath $sshPath){return $sshPath}
 $capabilityName='OpenSSH.Client~~~~0.0.1.0'
 Write-Host 'Installing the built-in Windows OpenSSH Client automatically...' -ForegroundColor Cyan
 $command="`$ErrorActionPreference='Stop'; Add-WindowsCapability -Online -Name '$capabilityName' -ErrorAction Stop | Out-Null; `$cap=Get-WindowsCapability -Online -Name '$capabilityName'; if(`$cap.State -ne 'Installed'){exit 3}"
 $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
 $powershell=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
 $process=Start-Process -FilePath $powershell -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -Verb RunAs -Wait -PassThru
 if($process.ExitCode -ne 0){
  if($process.ExitCode -eq 3010){throw 'Windows OpenSSH installation requires a restart. Restart Windows and run the same setup file again.'}
  throw ('Windows OpenSSH Client installation did not complete (exit '+$process.ExitCode+'). Approve the Windows administrator prompt and retry.')
 }
 if(-not (Test-Path -LiteralPath $sshPath)){throw 'Windows reports that OpenSSH installation completed, but ssh-keygen.exe is missing. Restart Windows and retry.'}
 Write-RunnerLog 'Windows OpenSSH Client installed and verified.'
 return $sshPath
}

function Get-LocalLabCourseProfile([string]$CourseName) {
 $profilePath=Join-Path $PSScriptRoot 'course-resource-profiles.json'
 $key=($CourseName.ToLowerInvariant() -replace '[^a-z0-9]+','_').Trim('_')
 if(Test-Path -LiteralPath $profilePath){
  $catalog=Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json
  $profile=$catalog.courses | Where-Object { $_.course_key -eq $key -or $_.course_name -ieq $CourseName } | Select-Object -First 1
  if($profile){return $profile}
 }
 # Standalone Student Portal fallback. Keep course VM sizing aligned with the checked-in JSON profile.
 if($key -match '^ai_powered'){ $key='ai_powered_devsecops' } elseif($key -match 'genai|llm'){ $key='genai_llm_practitioner' } elseif($key -match 'advanced.*devsecops'){ $key='advanced_devsecops' } elseif($key -match 'devsecops'){ $key='devsecops_practitioner' } elseif($key -match '^devops'){ $key='devops' }
 $fallback=@{
  devops=@{course_key='devops';cpu_target_vcpus=2;course_name='DevOps';ram_min_gb=6;ram_target_gb=6;disk_initial_gb=20;disk_max_gb=30}
  devsecops_practitioner=@{course_key='devsecops_practitioner';cpu_target_vcpus=2;course_name='DevSecOps Practitioner';ram_min_gb=6;ram_target_gb=6;disk_initial_gb=25;disk_max_gb=40}
  advanced_devsecops=@{course_key='advanced_devsecops';cpu_target_vcpus=2;course_name='Advanced DevSecOps';ram_min_gb=6;ram_target_gb=6;disk_initial_gb=30;disk_max_gb=45}
  genai_llm_practitioner=@{course_key='genai_llm_practitioner';cpu_target_vcpus=2;course_name='GenAI & LLM Practitioner';ram_min_gb=6;ram_target_gb=6;disk_initial_gb=30;disk_max_gb=50}
  ai_powered_devsecops=@{course_key='ai_powered_devsecops';cpu_target_vcpus=2;course_name='AI-Powered DevSecOps';ram_min_gb=6;ram_target_gb=6;disk_initial_gb=30;disk_max_gb=50}
 }
 if(-not $fallback.ContainsKey($key)){throw "No approved Local Lab resource profile exists for course '$CourseName'. Provisioning was blocked."}
 return [pscustomobject]$fallback[$key]
}
function Get-AvailablePhysicalMemoryBytes {
 # Windows' Available Bytes counter includes reclaimable standby/cache memory.
 # Win32_OperatingSystem.FreePhysicalMemory alone can under-report memory
 # Windows can make available to a new process/VM.
 try {
  $counter=Get-Counter -Counter '\Memory\Available Bytes' -ErrorAction Stop
  $value=[double]$counter.CounterSamples[0].CookedValue
  if($value -gt 0){return $value}
 } catch { Write-RunnerLog "Available Bytes performance counter unavailable; using CIM fallback. $($_.Exception.Message)" 'WARN' }
 $os=Get-CimInstance Win32_OperatingSystem
 return ([double]$os.FreePhysicalMemory*1KB)
}
function Get-HostResourceSnapshot {
 $cs=Get-CimInstance Win32_ComputerSystem
 $disk=Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
 $totalRamGb=[Math]::Round(([double]$cs.TotalPhysicalMemory/1GB),1)
 $availableRamGb=[Math]::Round((Get-AvailablePhysicalMemoryBytes)/1GB,1)
 $freeDiskGb=[Math]::Round(([double]$disk.FreeSpace/1GB),1)
 return @{total_ram_gb=$totalRamGb;available_ram_gb=$availableRamGb;free_disk_gb=$freeDiskGb;cpu_count=[int](Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum}
}
function Assert-LocalLabResources($Profile,$GuestVm) {
 $hostSnapshot=Get-HostResourceSnapshot
 $ramRequired=[double]$GuestVm.ram_gb
 $diskRequired=[double]$GuestVm.disk_gb
 $cpuRequired=[int]$GuestVm.cpus
 $diskReserve=20.0
 $usableDisk=[Math]::Max(0.0,$hostSnapshot.free_disk_gb-$diskReserve)
 if($ramRequired -lt [double]$Profile.ram_min_gb){throw "Signed VM RAM ($ramRequired GB) is below the course minimum ($($Profile.ram_min_gb) GB). Provisioning blocked."}
 if($diskRequired -lt [double]$Profile.disk_initial_gb -or $diskRequired -gt [double]$Profile.disk_max_gb){throw "Signed VM disk ($diskRequired GB) is outside the course profile range ($($Profile.disk_initial_gb)-$($Profile.disk_max_gb) GB). Provisioning blocked."}
 if($cpuRequired -lt 1 -or $cpuRequired -gt $hostSnapshot.cpu_count){throw 'Requested VM CPU count is invalid or exceeds the host logical CPU count.'}
 $expectedCpu=[int]$Profile.cpu_target_vcpus
 if($expectedCpu -gt 0 -and $cpuRequired -ne $expectedCpu){throw "Signed VM CPU count ($cpuRequired) does not match the course profile ($expectedCpu). Provisioning blocked."}
  # Available RAM is diagnostic only. The 6 GB temporary VirtualBox VM test
  # is the pre-claim allocation check; the persistent VM start is authoritative.
 if($usableDisk -lt $diskRequired){throw "Insufficient free disk. Host free: $($hostSnapshot.free_disk_gb) GB; safety reserve: $diskReserve GB; guest requires: $diskRequired GB. Free disk or use Cloud Lab."}
 return @{host=$hostSnapshot;required_guest_ram_gb=$ramRequired;usable_disk_gb=$usableDisk;memory_check='actual VirtualBox 6 GB startup test'}
}
function Get-VerifiedDownload([string]$Url,[string]$Sha256,[string]$FileName,[string]$JobId,[string]$LeaseToken) {
 if(([Uri]$Url).Scheme -ne 'https' -or $Sha256 -notmatch '^[a-fA-F0-9]{64}$'){throw 'Provisioning image requires an HTTPS URL and valid SHA-256 checksum.'}
 $downloads=Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
 $downloads=Ensure-LocalLabDirectorySafe -DirectoryPath ([string]$downloads) -StageName 'ISO Downloads directory'
 $path=Join-Path $downloads $FileName
 $partialPath=$path+'.part'
 Write-Host ''
 Write-Host 'LOCAL LAB PROVISIONING IMAGE' -ForegroundColor Cyan
 Write-Host ('ISO file: '+$path) -ForegroundColor Gray
 if(Test-Path -LiteralPath $path){
  Write-Host 'Checking existing ISO file...' -ForegroundColor Cyan
  $existing=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
  if($existing -eq $Sha256.ToLowerInvariant()){
   Write-Host 'ISO already exists and SHA-256 verification passed.' -ForegroundColor Green
   Write-Host ('Ready to use: '+$path) -ForegroundColor Green
   return $path
  }
  Write-Host 'Existing ISO does not match this image checksum; replacing the invalid checksum-named file.' -ForegroundColor Yellow
  Remove-Item -LiteralPath $path -Force
 }
 # Reuse a previously completed ISO even if an older runner named it by job ID.
 $legacyCandidate=Get-ChildItem -LiteralPath $downloads -Filter 'NextGen-LocalLab-*.iso' -File -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -ne $path } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
 if($legacyCandidate){
  $legacyHash=(Get-FileHash -LiteralPath $legacyCandidate.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
  if($legacyHash -eq $Sha256.ToLowerInvariant()){
   [IO.File]::Move($legacyCandidate.FullName,$path)
   Write-Host ('Reused previously downloaded verified ISO: '+$path) -ForegroundColor Green
   return $path
  }
 }
 [long]$resumeBytes=0
 if(Test-Path -LiteralPath $partialPath -PathType Leaf){
  $resumeBytes=[long](Get-Item -LiteralPath $partialPath).Length
  if($resumeBytes -gt 0){
   Write-Host ("Resuming previous download: {0:N1} MB already saved." -f ($resumeBytes/1MB)) -ForegroundColor Yellow
  }
 }
 $response=$null;$inputStream=$null;$outputStream=$null
 try {
  Write-Host ('Downloading: '+[IO.Path]::GetFileName($path)) -ForegroundColor Cyan
  Write-Host ('Partial download is retained at: '+$partialPath) -ForegroundColor Gray
  $request=[System.Net.HttpWebRequest]::Create($Url)
  $request.Method='GET'
  $request.AllowAutoRedirect=$true
  $request.Timeout=30000
  $request.ReadWriteTimeout=30000
  $request.UserAgent='NextGen-LocalLab-Runner'
  try{[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12}catch{}
  if($resumeBytes -gt 0){$request.AddRange($resumeBytes)}
  try {
   $response=$request.GetResponse()
  } catch [System.Net.WebException] {
   $webError=$_.Exception
   if($webError.Response -and [int]$webError.Response.StatusCode -eq 416 -and (Test-Path -LiteralPath $partialPath)){
    $webError.Response.Close()
    $candidate=(Get-FileHash -LiteralPath $partialPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if($candidate -eq $Sha256.ToLowerInvariant()){
     if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}
     [IO.File]::Move($partialPath,$path)
     Write-Host 'Existing partial image was already complete. SHA-256 verification PASSED.' -ForegroundColor Green
     return $path
    }
    Remove-Item -LiteralPath $partialPath -Force
    throw 'The server rejected the resume offset and the saved partial image was incomplete. The partial file was reset; run setup again to download from the beginning.'
   }
   throw
  }
  if([int]$response.StatusCode -lt 200 -or [int]$response.StatusCode -ge 300){throw ('ISO server returned HTTP '+[int]$response.StatusCode)}
  $append=$false
  $contentRangeHeader=[string]$response.Headers['Content-Range']
  $contentRangeMatch=[regex]::Match($contentRangeHeader,'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',[System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  if($resumeBytes -gt 0 -and [int]$response.StatusCode -eq 206){
   if(-not $contentRangeMatch.Success -or [long]$contentRangeMatch.Groups[1].Value -ne $resumeBytes){
    throw 'ISO server returned an invalid resume range. The saved partial image was preserved.'
   }
   $append=$true
  }elseif($resumeBytes -gt 0 -and [int]$response.StatusCode -eq 200){
   # Server does not support byte ranges; safely restart this same checksum-named partial file.
   $resumeBytes=0
   Write-Host 'Image server does not support resume; restarting the same partial file safely.' -ForegroundColor Yellow
  }elseif([int]$response.StatusCode -ne 200 -and [int]$response.StatusCode -ne 206){
   throw ('Unexpected ISO response status '+[int]$response.StatusCode)
  }
  [long]$total=0
  if($contentRangeMatch.Success -and $contentRangeMatch.Groups[3].Value -ne '*'){$total=[long]$contentRangeMatch.Groups[3].Value}
  elseif($response.ContentLength -gt 0){$total=$resumeBytes+[long]$response.ContentLength}
  $inputStream=$response.GetResponseStream()
  if($append){
   $outputStream=New-Object System.IO.FileStream($partialPath,[System.IO.FileMode]::Append,[System.IO.FileAccess]::Write,[System.IO.FileShare]::Read)
  }else{
   $outputStream=New-Object System.IO.FileStream($partialPath,[System.IO.FileMode]::Create,[System.IO.FileAccess]::Write,[System.IO.FileShare]::Read)
  }
  [long]$received=$resumeBytes
  $buffer=New-Object byte[] (1MB)
  $lastRenewal=[DateTime]::UtcNow
  while(($read=$inputStream.Read($buffer,0,$buffer.Length)) -gt 0){
   $outputStream.Write($buffer,0,$read)
   $received += $read
   if($total -gt 0){
    $percent=[Math]::Min(100,[Math]::Floor(($received*100.0)/$total))
    $status=("{0}%  {1:N1} MB / {2:N1} MB" -f $percent,($received/1MB),($total/1MB))
   }else{$status=("{0:N1} MB downloaded" -f ($received/1MB))}
   Write-Host ("`rISO download: "+$status+"     ") -NoNewline -ForegroundColor Cyan
   if(([DateTime]::UtcNow-$lastRenewal).TotalSeconds -ge 45){
    $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$LeaseToken}
    $lastRenewal=[DateTime]::UtcNow
   }
  }
  $outputStream.Flush()
  Write-Host ''
 } catch {
  if($outputStream){try{$outputStream.Flush()}catch{};try{$outputStream.Dispose()}catch{};$outputStream=$null}
  if($inputStream){try{$inputStream.Dispose()}catch{};$inputStream=$null}
  if($response){try{$response.Close()}catch{};$response=$null}
  $saved=0
  if(Test-Path -LiteralPath $partialPath){$saved=(Get-Item -LiteralPath $partialPath).Length}
  throw ("ISO download paused/failed. Saved data was preserved ({0:N1} MB). Run setup again to resume. {1}" -f ($saved/1MB),$_.Exception.Message)
 } finally {
  if($outputStream){$outputStream.Dispose()}
  if($inputStream){$inputStream.Dispose()}
  if($response){$response.Close()}
 }
 if(-not (Test-Path -LiteralPath $partialPath -PathType Leaf)){throw 'ISO download finished but the partial image file is missing.'}
 $actual=(Get-FileHash -LiteralPath $partialPath -Algorithm SHA256).Hash.ToLowerInvariant()
 if($actual -ne $Sha256.ToLowerInvariant()){
  Remove-Item -LiteralPath $partialPath -Force
  throw "SHA-256 verification failed for $FileName. The incomplete/corrupt partial file was removed; run setup again to download a fresh image."
 }
 if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}
 [IO.File]::Move($partialPath,$path)
 Write-Host 'ISO download completed. SHA-256 verification PASSED.' -ForegroundColor Green
 Write-Host ('Verified ISO location: '+$path) -ForegroundColor Green
 Write-Host 'VirtualBox will now use this verified ISO to create the Local Lab VM.' -ForegroundColor Green
 return $path
}
function Set-LocalLabInstallerBootConfig([string]$VBoxManage,[string]$VmName,[string]$IsoPath) {
 # Restore the supplied UEFI/DVD-first baseline. Preserve all existing virtual disks and
 # select only a genuinely empty optical-drive slot on an existing SATA ctl.
 $modify=& $VBoxManage modifyvm $VmName --firmware efi --graphicscontroller vmsvga --vram 128 --accelerate3d off --monitorcount 1 --boot1 dvd --boot2 disk --boot3 none --boot4 none 2>&1
 if($LASTEXITCODE -ne 0){throw ('Could not set UEFI/DVD-first installer configuration. '+(($modify|Out-String).Trim()))}
 $info=@(& $VBoxManage showvminfo $VmName --machinereadable 2>&1)
 if($LASTEXITCODE -ne 0){throw ('Could not inspect VM storage after installer preparation. '+(($info|Out-String).Trim()))}
 $isoName=[IO.Path]::GetFileName($IsoPath)
 $storageLines=@($info | Where-Object { [string]$_ -match '^".+-\d+-\d+"=' })
 $isoLine=@($storageLines | Where-Object { [string]$_ -like ('*'+$isoName+'*') } | Select-Object -First 1)
 if($isoLine.Count -eq 0){
  $controllers=@()
  foreach($line in $info){
   if(([string]$line).Trim() -match '^storagecontrollername(?<index>\d+)="(?<name>[^"]+)"'){
    $idx=$Matches.index; $name=$Matches.name; $type=''; $portCount=0
    foreach($detail in $info){
     $entry=([string]$detail).Trim()
     if($entry -match ('^storagecontrollertype'+$idx+'="(?<type>[^"]+)"$')){$type=$Matches.type}
     # VirtualBox output may quote numeric values; accept both forms.
     if($entry -match ('^storagecontrollerportcount'+$idx+'="?(?<count>\d+)"?$')){$portCount=[int]$Matches['count']}
    }
    $controllers+=,[pscustomobject]@{Name=$name;Type=$type;PortCount=$portCount;Index=$idx}
   }
  }
  $controller=@($controllers | Where-Object {$_.Type -match '(?i)sata|ahci' -or $_.Name -match '(?i)sata'} | Select-Object -First 1)
  if($controller.Count -eq 0){
   $controllerName='NextGen DVD SATA Controller'
   $create=& $VBoxManage storagectl $VmName --name $controllerName --add sata --controller IntelAhci --portcount 2 2>&1
   if($LASTEXITCODE -ne 0){throw ('Could not create a SATA DVD controller. '+(($create|Out-String).Trim()))}
   $info=@(& $VBoxManage showvminfo $VmName --machinereadable 2>&1)
   if($LASTEXITCODE -ne 0){throw 'Could not refresh VM information after creating a SATA DVD controller.'}
   $controllers=@()
   foreach($line in $info){
    if(([string]$line).Trim() -match '^storagecontrollername(?<index>\d+)="(?<name>[^"]+)"'){
     $idx=$Matches.index; $name=$Matches.name; $type=''; $portCount=0
     foreach($detail in $info){
      $entry=([string]$detail).Trim()
      if($entry -match ('^storagecontrollertype'+$idx+'="(?<type>[^"]+)"$')){$type=$Matches.type}
      if($entry -match ('^storagecontrollerportcount'+$idx+'="?(?<count>\d+)"?$')){$portCount=[int]$Matches['count']}
     }
     $controllers+=,[pscustomobject]@{Name=$name;Type=$type;PortCount=$portCount;Index=$idx}
    }
   }
   $controller=@($controllers | Where-Object {$_.Name -eq $controllerName} | Select-Object -First 1)
   if($controller.Count -eq 0){throw 'The newly created SATA DVD controller could not be verified.'}
  }
  $selected=$controller[0]
  $portLimit=[int]$selected.PortCount
  Write-RunnerLog ('SATA_CONTROLLER_DISCOVERED name="'+$selected.Name+'" type='+$selected.Type+' index='+$selected.Index+' port_count='+$portLimit)
  if($portLimit -lt 1){throw ('VirtualBox did not report a valid SATA port count for controller '+$selected.Name+'. Refusing to guess or replace a disk.')}
  $freePort=-1
  $portStates=@()
  for($port=0;$port -lt $portLimit;$port++){
   $foundAttachment=$false; $medium=''
   foreach($line in $info){
    $entry=([string]$line).Trim()
    if($entry -match ('^"'+[regex]::Escape($selected.Name)+'-'+$port+'-0"=(?<medium>.*)$')){
     $foundAttachment=$true
     $medium=$Matches.medium.Trim().Trim('"').Trim()
     break
    }
   }
   # none, <none>, emptydrive, or no attachment record means the slot is free.
   $isFree=(-not $foundAttachment) -or [string]::IsNullOrWhiteSpace($medium) -or ($medium -match '^(?i:none|<none>|emptydrive)$')
   $portStates+=('{0}:{1}' -f $port, $(if($isFree){'free'}else{'occupied'}))
   if($isFree -and $freePort -lt 0){$freePort=$port}
  }
  Write-RunnerLog ('SATA_SCAN controller="'+$selected.Name+'" type='+$selected.Type+' port_count='+$portLimit+' states='+($portStates -join ','))
  if($freePort -lt 0){throw ('No free SATA port is available for the Rocky ISO on controller '+$selected.Name+' (detected '+$portLimit+' ports). No existing medium was replaced.')}
  Write-RunnerLog ('SATA_ISO_ATTACH controller="'+$selected.Name+'" port='+$freePort+' iso="'+$IsoPath+'"')
  $attach=& $VBoxManage storageattach $VmName --storagectl $selected.Name --port $freePort --device 0 --type dvddrive --medium $IsoPath 2>&1
  if($LASTEXITCODE -ne 0){throw ('Rocky ISO attachment failed on detected controller '+$selected.Name+' port '+$freePort+'. '+(($attach|Out-String).Trim()))}
  $info=@(& $VBoxManage showvminfo $VmName --machinereadable 2>&1)
  if($LASTEXITCODE -ne 0){throw 'Could not verify VM after attaching Rocky ISO.'}
  $storageLines=@($info | Where-Object { [string]$_ -match '^".+-\d+-\d+"=' })
  $isoLine=@($storageLines | Where-Object { [string]$_ -like ('*'+$isoName+'*') } | Select-Object -First 1)
  if($isoLine.Count -eq 0){throw 'Rocky ISO attachment did not appear in VirtualBox VM storage configuration.'}
  Write-RunnerLog ('SATA_ISO_ATTACH_VERIFIED controller="'+$selected.Name+'" port='+$freePort+' attachment='+[string]$isoLine[0])
 }
 # VirtualBox unattended can attach the auxiliary VISO before the bootable
 # Rocky ISO. DVD-first firmware boot may select non-bootable auxiliary media first.
 # Keep the bootable ISO in the lower optical port and VISO in the next port.
 # The VDI at SATA port 0 is never moved or modified.
 $info=@(& $VBoxManage showvminfo $VmName --machinereadable 2>&1)
 if($LASTEXITCODE -ne 0){throw 'Could not inspect optical-drive order before VM boot.'}
 $storageLines=@($info | Where-Object { [string]$_ -match '^".+-\d+-\d+"=' })
 $isoAttachment=@($storageLines | Where-Object { [string]$_ -like ('*'+$isoName+'*') } | Select-Object -First 1)
 $visoAttachment=@($storageLines | Where-Object { [string]$_ -match '(?i)\.viso' } | Select-Object -First 1)
 if($isoAttachment.Count -eq 0){throw 'Bootable Rocky ISO is not attached; refusing to start a blank VM.'}
 if($visoAttachment.Count -gt 0){
  $isoEntry=[string]$isoAttachment[0]
  $visoEntry=[string]$visoAttachment[0]
  $isoMatch=[regex]::Match($isoEntry,'^"(?<controller>.+)-(?<port>\d+)-(?<device>\d+)"=')
  $visoMatch=[regex]::Match($visoEntry,'^"(?<controller>.+)-(?<port>\d+)-(?<device>\d+)"=')
  if($isoMatch.Success -and $visoMatch.Success -and
     [string]::Equals($isoMatch.Groups['controller'].Value,$visoMatch.Groups['controller'].Value,[StringComparison]::OrdinalIgnoreCase) -and
     [int]$visoMatch.Groups['port'].Value -lt [int]$isoMatch.Groups['port'].Value){
   $controllerName=$isoMatch.Groups['controller'].Value
   $isoPort=[int]$isoMatch.Groups['port'].Value
   $visoPort=[int]$visoMatch.Groups['port'].Value
   $controllerIndex=-1
   $controllerPattern='^storagecontrollername(?<idx>\d+)="'+[regex]::Escape($controllerName)+'"$'
   foreach($detail in $info){
    if(([string]$detail).Trim() -match $controllerPattern){$controllerIndex=[int]$Matches.idx;break}
   }
   $portCount=0
   if($controllerIndex -ge 0){
    foreach($detail in $info){
     if(([string]$detail).Trim() -match ('^storagecontrollerportcount'+$controllerIndex+'="?(?<count>\d+)"?$')){$portCount=[int]$Matches.count;break}
    }
   }
   $tempPort=-1
   for($candidate=0;$candidate -lt $portCount;$candidate++){
    if($candidate -eq $isoPort -or $candidate -eq $visoPort){continue}
    $occupied=@($storageLines | Where-Object { [string]$_ -match ('^"'+[regex]::Escape($controllerName)+'-'+$candidate+'-\d+"=') })
    if($occupied.Count -eq 0){$tempPort=$candidate;break}
   }
   if($tempPort -lt 0){throw 'Cannot safely order Rocky ISO before auxiliary VISO: no free SATA port is available.'}
   $visoPath=($visoEntry -replace '^"[^"]+"=','').Trim().Trim('"')
   Write-RunnerLog ('OPTICAL_BOOT_ORDER_FIX controller="'+$controllerName+'" rocky_iso_port='+$isoPort+' auxiliary_viso_port='+$visoPort+' temp_port='+$tempPort)
   $move1=& $VBoxManage storageattach $VmName --storagectl $controllerName --port $tempPort --device 0 --type dvddrive --medium $visoPath 2>&1
   if($LASTEXITCODE -ne 0){throw ('Could not stage auxiliary VISO while correcting boot order. '+(($move1|Out-String).Trim()))}
   $move2=& $VBoxManage storageattach $VmName --storagectl $controllerName --port $visoPort --device 0 --type dvddrive --medium $IsoPath 2>&1
   if($LASTEXITCODE -ne 0){throw ('Could not move bootable Rocky ISO ahead of auxiliary VISO. '+(($move2|Out-String).Trim()))}
   $move3=& $VBoxManage storageattach $VmName --storagectl $controllerName --port $isoPort --device 0 --type dvddrive --medium $visoPath 2>&1
   if($LASTEXITCODE -ne 0){throw ('Could not restore auxiliary VISO after ordering boot media. '+(($move3|Out-String).Trim()))}
   $info=@(& $VBoxManage showvminfo $VmName --machinereadable 2>&1)
   if($LASTEXITCODE -ne 0){throw 'Could not verify optical boot order after reordering media.'}
   $storageLines=@($info | Where-Object { [string]$_ -match '^".+-\d+-\d+"=' })
   $isoAttachment=@($storageLines | Where-Object { [string]$_ -like ('*'+$isoName+'*') } | Select-Object -First 1)
   $visoAttachment=@($storageLines | Where-Object { [string]$_ -match '(?i)\.viso' } | Select-Object -First 1)
   if($isoAttachment.Count -eq 0 -or $visoAttachment.Count -eq 0){throw 'Optical boot media verification failed after reordering; VM was not started.'}
  }
  # Verify final media order even when no move was necessary.
  $finalIsoMatch=[regex]::Match([string]$isoAttachment[0],'^"(?<controller>.+)-(?<port>\d+)-(?<device>\d+)"=')
  $finalVisoMatch=[regex]::Match([string]$visoAttachment[0],'^"(?<controller>.+)-(?<port>\d+)-(?<device>\d+)"=')
  if(-not $finalIsoMatch.Success -or -not $finalVisoMatch.Success){throw 'Could not parse final Rocky ISO and auxiliary VISO attachment locations; VM was not started.'}
  if(-not [string]::Equals($finalIsoMatch.Groups['controller'].Value,$finalVisoMatch.Groups['controller'].Value,[StringComparison]::OrdinalIgnoreCase)){
   Write-RunnerLog ('OPTICAL_BOOT_ORDER_NOT_COMPARABLE rocky_iso='+[string]$isoAttachment[0]+'; auxiliary_viso='+[string]$visoAttachment[0]) 'WARN'
  }else{
   if([int]$finalIsoMatch.Groups['port'].Value -ge [int]$finalVisoMatch.Groups['port'].Value){
    throw 'Optical boot order verification failed: Rocky ISO is not on a lower port than the auxiliary VISO. VM was not started.'
   }
   Write-RunnerLog ('OPTICAL_BOOT_ORDER_VERIFIED bootable_rocky_iso_precedes_auxiliary_viso=true; iso='+[string]$isoAttachment[0]+'; viso='+[string]$visoAttachment[0])
  }
 }
 $bootLine=@($info | Where-Object { [string]$_ -match '^boot1=' } | Select-Object -First 1)
 if($bootLine.Count -eq 0 -or [string]$bootLine[0] -notmatch '^boot1="?dvd"?$'){
  throw ('DVD-first boot order was not retained by VirtualBox. Observed: '+(($bootLine|Out-String).Trim()))
 }
 $visoLines=@($storageLines | Where-Object { [string]$_ -match '(?i)\.viso' })
 Write-RunnerLog ('Installer boot configuration verified; firmware=UEFI; graphics=VMSVGA 128MB; boot1=dvd; ISO='+[string]$isoLine[0]+'; auxiliary_viso_count='+$visoLines.Count)
 return $info
}


function Set-RockyAuxGrubKickstart([string]$VmDirectory) {
 # Patch VirtualBox-generated auxiliary GRUB before the VISO boots.
 # GRUB entry 0 is the normal installer; entry 1 runs the media test.
 $grubPath=Join-Path $VmDirectory 'unattended-auxgrub.cfg'
 if(-not (Test-Path -LiteralPath $grubPath -PathType Leaf)){throw ('Missing generated auxiliary GRUB file: '+$grubPath)}
 $content=[IO.File]::ReadAllText($grubPath)
 if($content -notmatch "(?m)^\s*menuentry\s+'Install Rocky Linux Minimal 10\.3'"){throw 'Expected Rocky normal-install GRUB entry was not found; refusing to guess.'}
 if($content -notmatch "(?m)^\s*menuentry\s+'Test this media & install Rocky Linux Minimal 10\.3'"){throw 'Expected Rocky media-test GRUB entry was not found; refusing to guess.'}
 $updated=[regex]::Replace($content,'(?m)^\s*set\s+default\s*=\s*"?\d+"?\s*$','set default="0"',1)
 if($updated -eq $content){throw 'Generated GRUB default setting was not found.'}
 $pattern="(?s)(menuentry\s+'Install Rocky Linux Minimal 10\.3'[^\r\n]*\{.*?^\s*linux(?:efi)?\s+[^\r\n]+)"
 $found=[regex]::Matches($updated,$pattern,[Text.RegularExpressions.RegexOptions]::Multiline)
 if($found.Count -ne 1){throw ('Expected one normal-install kernel line; found '+$found.Count)}
 $kernel=$found[0].Groups[1].Value
 $replacement=$kernel
 if($replacement -notmatch '(?:^|\s)inst\.ks='){
  $replacement+=' inst.ks=cdrom:/ks.cfg'
 }
 if($replacement -notmatch '(?:^|\s)inst\.cmdline(?:\s|$)'){
  $replacement+=' inst.cmdline'
 }
 if($replacement -ne $kernel){
  $updated=$updated.Substring(0,$found[0].Index)+$replacement+$updated.Substring($found[0].Index+$found[0].Length)
 }
 if($updated -notmatch '(?m)^\s*set default="0"\s*$' -or
    $updated -notmatch '(?m)^\s*linux(?:efi)?\s+.*\sinst\.ks=cdrom:/ks\.cfg(?:\s|$)' -or
    $updated -notmatch '(?m)^\s*linux(?:efi)?\s+.*\sinst\.cmdline(?:\s|$)'){
  throw 'Post-patch GRUB validation failed: Kickstart command-line mode is required.'
 }
 [IO.File]::WriteAllText($grubPath,$updated,[Text.UTF8Encoding]::new($false))
 $hash=(Get-FileHash -LiteralPath $grubPath -Algorithm SHA256).Hash.ToLowerInvariant()
 Write-RunnerLog ('ROCKY_AUX_GRUB_PATCHED default_entry=0 media_test_skipped=true kickstart=cdrom:/ks.cfg command_line_mode=true sha256='+$hash)
 return $hash
}


function Reset-RockyAuxiliaryMedia([string]$VmDirectory,[string]$AuxiliaryBasePath) {
 # VirtualBox VISO images are generated artifacts. If a prior interrupted
 # attempt left one behind, it can still contain an obsolete Kickstart
 # (including unsupported options such as autopart --drives=sda).
 # Remove only VirtualBox-generated auxiliary media; never touch the VDI,
 # VM registration, SSH keys, enrollment token, or primary Rocky ISO.
 $targets=@(
  $AuxiliaryBasePath,
  ($AuxiliaryBasePath+'.viso'),
  ($AuxiliaryBasePath+'.iso'),
  ($AuxiliaryBasePath+'.nvram')
 )
 foreach($target in $targets){
  if(Test-Path -LiteralPath $target){
   $item=Get-Item -LiteralPath $target -Force -ErrorAction Stop
   if($item.PSIsContainer){
    Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
   }else{
    Remove-Item -LiteralPath $target -Force -ErrorAction Stop
   }
   Write-RunnerLog ('STALE_AUXILIARY_MEDIA_REMOVED path="'+$target+'"')
  }
 }
 Write-RunnerLog 'AUXILIARY_MEDIA_REGENERATION_REQUIRED=true; old VISO artifacts cleared; job VDI and SSH identity preserved'
}

function Restore-RockyAuxKickstart([string]$VmDirectory,[string]$SshPublicKey) {
 # VirtualBox unattended install can create/truncate its auxiliary Kickstart
 # output while preparing the VISO. Restore the job-specific Kickstart after
 # VBoxManage returns and before the VM is allowed to boot.
 $targets=@((Join-Path $VmDirectory 'ks.cfg'),(Join-Path $VmDirectory 'unattended-auxks.cfg'))
 foreach($target in $targets){
  $null=New-LocalLabKickstart -Path $target -SshPublicKey $SshPublicKey
  $null=Repair-RockyKickstartStorageDirective -Path $target
  $item=Get-Item -LiteralPath $target -ErrorAction Stop
  if($item.Length -lt 500){throw ('Restored Rocky Kickstart is unexpectedly small: '+$target+' ('+$item.Length+' bytes).')}
  $content=[IO.File]::ReadAllText($target)
  foreach($required in @('autopart --type=lvm','bootloader --timeout=1','user --name=nextgen --groups=wheel --shell=/bin/bash','lang en_US.UTF-8','keyboard us','timezone UTC --utc','network --bootproto=dhcp --device=link --activate --onboot=on','%packages','openssh-server','%post','NEXTGEN_AUTHORIZED_KEY')){
   if($content -notmatch [regex]::Escape($required)){throw ('Restored Kickstart validation failed; missing '+$required+' in '+$target)}
  }
  if([regex]::Matches($content,'(?im)^\s*autopart\s+--type=lvm\s*$').Count -ne 1 -or
     $content -match '(?im)^\s*ignoredisk\b|(?im)^\s*autopart\b.*--drives\s*=|(?im)^\s*clearpart\b|(?im)^\s*%include\b'){
   throw ('Restored Kickstart must use the verified single-disk autopart policy without ignoredisk, unsupported --drives, or dynamic %include: '+$target)
  }
 }
 $a=(Get-FileHash -LiteralPath $targets[0] -Algorithm SHA256).Hash.ToLowerInvariant()
 $b=(Get-FileHash -LiteralPath $targets[1] -Algorithm SHA256).Hash.ToLowerInvariant()
 if($a -ne $b){throw 'The primary and VirtualBox auxiliary Kickstart files do not match.'}
 Write-RunnerLog ('ROCKY_KICKSTART_RESTORED_AND_VERIFIED bytes='+ (Get-Item -LiteralPath $targets[0]).Length +' sha256='+$a+' primary='+$targets[0]+' auxiliary='+$targets[1])
 return $a
}


function Assert-LocalLabSingleInstallationDisk([string]$VBoxManage,[string]$VmName,[string]$ExpectedDiskPath) {
 $info=@(& $VBoxManage showvminfo $VmName --machinereadable 2>&1)
 if($LASTEXITCODE -ne 0){throw ('Could not verify VM disk attachments before Rocky installation. '+(($info|Out-String).Trim()))}
 $diskLines=@($info | Where-Object {
  ([string]$_).Trim() -match '^".+-\d+-\d+"=' -and
  ([string]$_).Trim() -match '(?i)\.vdi"?$'
 })
 if($diskLines.Count -ne 1){
  throw ('Rocky installation requires exactly one attached VDI. Found '+$diskLines.Count+'. No disk was formatted or replaced; VM and all disks are preserved.')
 }
 $portZeroLine=@($info | Where-Object { ([string]$_).Trim() -match '^"SATA Controller-0-0"=' } | Select-Object -First 1)
 if($portZeroLine.Count -ne 1){
  throw 'The job-owned installation VDI is not attached at SATA Controller port 0. Installation was stopped without modifying any disk.'
 }
 $attachedRaw=([string]$portZeroLine[0] -replace '^\s*"SATA Controller-0-0"=','').Trim().Trim('"')
 $attachedPath=($attachedRaw -replace '\\\\','\')
 try{$attachedPath=[IO.Path]::GetFullPath($attachedPath).TrimEnd('\')}catch{}
 $expected=[IO.Path]::GetFullPath($ExpectedDiskPath).TrimEnd('\')
 if(-not [string]::Equals($attachedPath,$expected,[StringComparison]::OrdinalIgnoreCase)){
  throw ('The only attached VDI is not the job-owned installation disk. Expected: '+$expected+'; found: '+$attachedPath+'. All disks were preserved.')
 }
 Write-RunnerLog ('VERIFIED_SINGLE_INSTALLATION_VDI count=1 path="'+$attachedPath+'"')
 return $true
}

function Repair-RockyKickstartStorageDirective([string]$Path) {
 if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){throw ('Kickstart file is missing: '+$Path)}
 $content=[IO.File]::ReadAllText($Path)
 # Rocky Linux 10.3 Anaconda rejects autopart --drives. Always normalize
 # every autopart directive to the supported single-disk automatic LVM form.
 $content=[regex]::Replace($content,'(?im)^\s*autopart\b[^\r\n]*$','autopart --type=lvm')
 if([regex]::Matches($content,'(?im)^\s*autopart\s+--type=lvm\s*$').Count -ne 1){
  throw ('Kickstart storage normalization did not produce exactly one supported autopart directive: '+$Path)
 }
 if($content -match '(?im)^\s*ignoredisk\b|(?im)^\s*autopart\b[^\r\n]*--drives\b|(?im)^\s*clearpart\b'){
  throw ('Unsupported or destructive Kickstart storage directive remains after normalization: '+$Path)
 }
 [IO.File]::WriteAllText($Path,$content,[Text.UTF8Encoding]::new($false))
 $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
 Write-RunnerLog ('ROCKY_KICKSTART_STORAGE_DIRECTIVE_NORMALIZED path="'+$Path+'" directive="autopart --type=lvm" sha256='+$hash)
 return $hash
}

function Repair-RockyKickstartStorageDirective([string]$Path) {
 if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){throw ('Kickstart file is missing: '+$Path)}
 $content=[IO.File]::ReadAllText($Path)
 # Rocky Linux 10.3 Anaconda rejects autopart --drives. Normalize every
 # autopart line to the supported automatic LVM form before VirtualBox reads it.
 $content=[regex]::Replace($content,'(?im)^\s*autopart\b[^\r\n]*$','autopart --type=lvm')
 if([regex]::Matches($content,'(?im)^\s*autopart\s+--type=lvm\s*$').Count -ne 1){
  throw ('Kickstart storage normalization did not produce exactly one supported autopart directive: '+$Path)
 }
 if($content -match '(?im)^\s*ignoredisk\b|(?im)^\s*autopart\b[^\r\n]*--drives\b|(?im)^\s*clearpart\b'){
  throw ('Unsupported or destructive Kickstart storage directive remains after normalization: '+$Path)
 }
 [IO.File]::WriteAllText($Path,$content,[Text.UTF8Encoding]::new($false))
 $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
 Write-RunnerLog ('ROCKY_KICKSTART_STORAGE_DIRECTIVE_NORMALIZED path="'+$Path+'" directive="autopart --type=lvm" sha256='+$hash)
 return $hash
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
user --name=nextgen --groups=wheel --shell=/bin/bash
firewall --enabled --service=ssh
selinux --enforcing
services --enabled=sshd
network --bootproto=dhcp --device=link --activate --onboot=on
autopart --type=lvm
bootloader --timeout=1
firstboot --disable
reboot
%pre --interpreter=/bin/bash --log=/tmp/nextgen-storage-pre.log
set -x
echo 'NEXTGEN_STORAGE_DISCOVERY_BEGIN'
# Load the standard VirtualBox AHCI/SATA and SCSI disk drivers before probing.
modprobe libata || true
modprobe scsi_mod || true
modprobe sd_mod || true
modprobe ahci || true
udevadm settle --timeout=30 || true
# Give the virtual disk a bounded period to enumerate.
for attempt in `$(seq 1 30); do
  disk_count=`$(for p in /sys/block/*; do
    [ -e "`$p" ] || continue
    [ -r "`$p/removable" ] || continue
    [ "`$(cat "`$p/removable" 2>/dev/null)" = "0" ] || continue
    [ -r "`$p/size" ] || continue
    [ "`$(cat "`$p/size" 2>/dev/null)" -gt 0 ] || continue
    basename "`$p"
  done | wc -l)
  [ "`$disk_count" -ge 1 ] && break
  sleep 1
  udevadm settle --timeout=2 || true
done
echo 'NEXTGEN_BLOCK_DEVICE_INVENTORY_BEGIN'
cat /proc/partitions || true
lsblk -dn -o NAME,TYPE,SIZE,MODEL,RM || true
echo 'NEXTGEN_BLOCK_DEVICE_INVENTORY_END'
mapfile -t nextgen_disks < <(
  for p in /sys/block/*; do
    [ -e "`$p" ] || continue
    [ -r "`$p/removable" ] || continue
    [ "`$(cat "`$p/removable" 2>/dev/null)" = "0" ] || continue
    [ -r "`$p/size" ] || continue
    [ "`$(cat "`$p/size" 2>/dev/null)" -gt 0 ] || continue
    basename "`$p"
  done
)
echo "NEXTGEN_VISIBLE_FIXED_DISK_COUNT=`${#nextgen_disks[@]}"
if [ "`${#nextgen_disks[@]}" -ne 1 ]; then
  echo 'NEXTGEN_STORAGE_ERROR: expected exactly one non-removable disk; see /tmp/nextgen-storage-pre.log.'
  exit 1
fi
nextgen_disk="`${nextgen_disks[0]}"
echo "NEXTGEN_SELECTED_INSTALL_DISK=/dev/`${nextgen_disk}"
echo 'NEXTGEN_STORAGE_DISCOVERY_OK'
%end
%packages
@^minimal-environment
openssh-server
sudo
curl
python3
%end
%post --log=/root/nextgen-kickstart.log
id nextgen >/dev/null 2>&1 || useradd --create-home --groups wheel --shell /bin/bash nextgen
passwd -d nextgen >/dev/null 2>&1 || true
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
 return (Repair-RockyKickstartStorageDirective -Path $Path)
}
function Invoke-PersistentRockyVmProvisioning($GuestVm,[string]$JobId,[string]$CourseName,$Profile) {
 $script:ProvisioningStage='Starting persistent VM provisioning'
 Write-RunnerLog 'Persistent VM provisioning started.'
 $vb=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
 if(-not (Test-Path -LiteralPath $vb)){throw 'VirtualBox is not installed; persistent VM provisioning cannot continue.'}
 if([string]$GuestVm.installation_method -ne 'kickstart' -or [string]$GuestVm.installation_type -ne 'minimal'){
  throw 'The signed guest manifest must explicitly request Rocky Linux Minimal with installation_method=kickstart.'
 }
 $sshKeygenPath=Install-OpenSSHClientIfMissing
 $sshKeygen=Get-Command $sshKeygenPath -ErrorAction SilentlyContinue
 if(-not $sshKeygen){$sshKeygen=$sshKeygenPath}
 $resourceDecision=Assert-LocalLabResources -Profile $Profile -GuestVm $GuestVm
 $vmName='NextGen-LocalLab-'+($JobId.Replace('-','').Substring(0,12))
 $vmBase=Ensure-LocalLabDirectorySafe -DirectoryPath ([string](Join-Path $Root 'vms')) -StageName 'Local Lab VM base directory'
 $vmDir=Join-Path $vmBase $vmName
 $diskPath=Join-Path $vmDir ($vmName+'.vdi')
 $legacyKeyBase=Join-Path $Root ('guest-ssh-'+$JobId.Replace('-',''))
 $keyBase=Join-Path $vmDir 'guest-ssh'
 $script:ProvisioningStage='Preparing job-specific SSH key';Write-RunnerLog $script:ProvisioningStage
 $privateKey=$keyBase;$publicKeyPath=$keyBase+'.pub'
 $sshPort=22000+([Convert]::ToInt32($JobId.Replace('-','').Substring(0,4),16)%20000)
 $existing=& $vb list vms 2>&1
 if(($existing -join "`n") -match [regex]::Escape('"'+$vmName+'"')){
  $info=& $vb showvminfo $vmName --machinereadable 2>&1
  if($LASTEXITCODE -ne 0 -or (($info -join "`n") -notmatch ('^name="'+[regex]::Escape($vmName)+'"'))){throw 'A VM with the expected Local Lab name exists but could not be verified. No existing VM was modified.'}
  $idLine=($info | Where-Object {$_ -match '^description='} | Select-Object -First 1)
  if(-not $idLine -or $idLine -notmatch [regex]::Escape($JobId)){throw 'A VM name collision was detected. No existing VM was modified.'}
  # v392.26 and earlier stored the key in the runner root. Prefer the durable
  # job directory location; migrate an intact legacy pair without changing its
  # contents. Never generate a replacement key for an already-created VM.
  $privateKey=$keyBase;$publicKeyPath=$keyBase+'.pub'
  if((-not (Test-Path -LiteralPath $privateKey) -or -not (Test-Path -LiteralPath $publicKeyPath)) -and
     (Test-Path -LiteralPath $legacyKeyBase) -and (Test-Path -LiteralPath ($legacyKeyBase+'.pub'))){
   Copy-Item -LiteralPath $legacyKeyBase -Destination $privateKey -ErrorAction Stop
   Copy-Item -LiteralPath ($legacyKeyBase+'.pub') -Destination $publicKeyPath -ErrorAction Stop
   Write-RunnerLog ('Existing job SSH key pair copied into durable VM directory; path='+$privateKey)
  }
  if(-not (Test-Path -LiteralPath $privateKey) -or -not (Test-Path -LiteralPath $publicKeyPath)){
   Write-RunnerLog ('Existing VM key recovery required; VM preserved; expected_private_key='+$privateKey+'; legacy_private_key='+$legacyKeyBase) 'ERROR'
   throw 'The existing job VM is preserved, but its original SSH key pair is missing from both the VM directory and legacy runner directory. Do not recreate the VM or key. Recover the original key backup before guest verification.'
  }
  $stateLine=($info | Where-Object {$_ -match '^VMState='} | Select-Object -First 1)
  $vmState=([string]$stateLine -replace '^VMState=','').Trim('"')
  if($vmState -eq 'running'){
   $guiExe=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VirtualBox.exe'
   if(-not (Test-Path -LiteralPath $guiExe)){throw ('The existing VM is running, but VirtualBox GUI frontend was not found: '+$guiExe+'. VM and disk remain preserved.')}
   try{
    $guiProcess=Start-Process -FilePath $guiExe -ArgumentList @('--startvm',$vmName) -PassThru -ErrorAction Stop
    Write-RunnerLog ('Requested visible VirtualBox GUI attachment to existing VM; name='+$vmName+'; gui_pid='+$guiProcess.Id)
   }catch{throw ('The existing VM is running, but its visible console could not be opened: '+$_.Exception.Message+'. VM and disk remain preserved.')}
   return @{vm_name=$vmName;state='existing_running';vm_directory=$vmDir;disk_path=$diskPath;ssh_port=$sshPort;ssh_key_path=$privateKey;vbox_manage_path=$vb;resource_decision=$resourceDecision;message='Existing VM was already running. Its GUI console was opened; no VM, disk, key or registration was recreated.'}
  }
  if($vmState -ne 'poweroff'){throw ('Existing VM state is '+$vmState+'. Recovery will not modify a VM in an uncertain state. VM and disk are preserved.')}
  # v392.30 incorrectly treated an existing VM registration as proof that
  # unattended installation had been prepared. Resume only the missing install
  # preparation, reusing the verified VDI and the original durable SSH key.
  $script:ProvisioningStage='Verifying existing Local Lab disk'
  $diskInfo=& $vb showmediuminfo disk $diskPath 2>&1
  if($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $diskPath)){
   throw ('Existing VM disk could not be verified at its expected job path. No disk was created, replaced or detached. Details: '+(($diskInfo|Out-String).Trim()))
  }
  $diskAttachment=$info | Where-Object {$_ -match '^"SATA Controller-0-0"='} | Select-Object -First 1
  if($diskAttachment){
   $attachedDiskRaw=([string]$diskAttachment -replace '^"SATA Controller-0-0"=','').Trim().Trim('"')
   $attachedDiskPath=($attachedDiskRaw -replace '\\{2,}','\')
   try{$attachedDiskPath=[IO.Path]::GetFullPath($attachedDiskPath).TrimEnd('\')}catch{}
   $expectedDiskPath=[IO.Path]::GetFullPath($diskPath).TrimEnd('\')
   if(-not [string]::Equals($attachedDiskPath,$expectedDiskPath,[StringComparison]::OrdinalIgnoreCase)){
    throw ('Existing VM SATA port 0 contains a different disk. It has been preserved; automatic recovery stopped rather than replacing it. Attachment: '+$diskAttachment)
   }
  }
  if(-not $diskAttachment){
   $script:ProvisioningStage='Reattaching verified existing Local Lab disk'
   $attachDisk=& $vb storageattach $vmName --storagectl 'SATA Controller' --port 0 --device 0 --type hdd --medium $diskPath 2>&1
   if($LASTEXITCODE -ne 0){throw ('Could not attach the verified existing VDI; disk preserved. '+(($attachDisk|Out-String).Trim()))}
  }
  $null=Assert-LocalLabSingleInstallationDisk -VBoxManage $vb -VmName $vmName -ExpectedDiskPath $diskPath
  $script:ProvisioningStage='Preparing verified Rocky Linux installer ISO'
  $isoName='NextGen-LocalLab-RockyLinux-'+([string]$GuestVm.provisioning_iso_sha256).Substring(0,12)+'.iso'
  $iso=Get-VerifiedDownload -Url ([string]$GuestVm.provisioning_iso_url) -Sha256 ([string]$GuestVm.provisioning_iso_sha256) -FileName $isoName -JobId $JobId -LeaseToken $script:CurrentLeaseToken
  $ksPath=Join-Path $vmDir 'ks.cfg'
  $auxPath=Join-Path $vmDir 'unattended-aux'
  Reset-RockyAuxiliaryMedia -VmDirectory $vmDir -AuxiliaryBasePath $auxPath
  $pub=[IO.File]::ReadAllText($publicKeyPath).Trim()
  $script:ProvisioningStage='Regenerating unattended Kickstart from preserved SSH key'
  $ksHash=New-LocalLabKickstart -Path $ksPath -SshPublicKey $pub
  Write-RunnerLog 'ROCKY_KICKSTART_STORAGE_POLICY=single_verified_vdi_autopart_lvm; ignoredisk=disabled; drives_option=disabled; clearpart=disabled'
  $script:ProvisioningStage='Preparing VirtualBox unattended installation for existing VM'
  $unattendedPasswordBytes=New-Object byte[] 32
  $unattendedRng=[System.Security.Cryptography.RandomNumberGenerator]::Create()
  try{$unattendedRng.GetBytes($unattendedPasswordBytes)}finally{$unattendedRng.Dispose()}
  $unattendedPassword=([BitConverter]::ToString($unattendedPasswordBytes)).Replace('-','')
  [Array]::Clear($unattendedPasswordBytes,0,$unattendedPasswordBytes.Length)
  $unattendedResult=& $vb unattended install $vmName ('--iso='+$iso) ('--script-template='+$ksPath) ('--auxiliary-base-path='+$auxPath) '--user=nextgen' ('--password='+$unattendedPassword) '--full-user-name=NextGen Local Lab' '--locale=en_US' '--time-zone=UTC' ('--hostname='+$vmName.ToLowerInvariant()+'.local') 2>&1
  $unattendedExitCode=$LASTEXITCODE
  $unattendedPassword=$null
  if($unattendedExitCode -ne 0){throw ('VirtualBox unattended install preparation failed for the existing VM (exit '+$unattendedExitCode+'). Existing VDI and SSH key were preserved. '+(($unattendedResult|Out-String).Trim()))}
  $ksHash=Restore-RockyAuxKickstart -VmDirectory $vmDir -SshPublicKey $pub
  # VirtualBox unattended preparation must not detach or replace the job VDI.
  $null=Assert-LocalLabSingleInstallationDisk -VBoxManage $vb -VmName $vmName -ExpectedDiskPath $diskPath
  Write-RunnerLog 'KICKSTART_TARGET_DISK_VERIFIED guest_device=single-visible-block-disk host_controller=SATA_Controller host_port=0; option5_installation_destination=single-disk-autopart'
  $null=Set-RockyAuxGrubKickstart -VmDirectory $vmDir
  $script:ProvisioningStage='Verifying BIOS, graphics, DVD attachment and installer boot order'
  $verifyInfo=Set-LocalLabInstallerBootConfig -VBoxManage $vb -VmName $vmName -IsoPath $iso
  $natRule='nextgen-ssh,tcp,127.0.0.1,'+$sshPort+',,22'
  $natInfo=& $vb showvminfo $vmName --machinereadable 2>&1
  if(($natInfo -join "`n") -notmatch [regex]::Escape($natRule)){
   $natResult=& $vb modifyvm $vmName ('--natpf1='+$natRule) 2>&1
   if($LASTEXITCODE -ne 0){throw ('Could not configure guest SSH forwarding. Existing VDI preserved. '+(($natResult|Out-String).Trim()))}
  }
  $script:ProvisioningStage='Starting recovered Rocky Linux installer in visible console'
  $start=& $vb startvm $vmName --type gui 2>&1
  if($LASTEXITCODE -ne 0){throw ('Recovered existing VM could not start in GUI mode. VDI and key preserved. '+(($start|Out-String).Trim()))}
  $postInfo=& $vb showvminfo $vmName --machinereadable 2>&1
  $postState=([string](@($postInfo|Where-Object {$_ -match '^VMState='}|Select-Object -First 1)[0]) -replace '^VMState=','').Trim('"')
  if($postState -ne 'running'){throw ('VirtualBox did not report the recovered installer VM as running; state='+$postState+'. Existing VM and VDI preserved.')}
  Write-RunnerLog ('Existing VM installer recovery started; VM='+$vmName+'; state='+$postState+'; ISO='+$iso+'; VDI preserved; Kickstart SHA256='+$ksHash)
  return @{vm_name=$vmName;state='kickstart_installing';vm_directory=$vmDir;disk_path=$diskPath;ssh_port=$sshPort;kickstart_sha256=$ksHash;ssh_key_path=$privateKey;vbox_manage_path=$vb;resource_decision=$resourceDecision;message='Recovered the existing VM installation configuration using its verified VDI and original SSH key. Rocky Linux unattended installer started in the visible console.'}
 }
 $script:ProvisioningStage='Preparing verified ISO path';Write-RunnerLog $script:ProvisioningStage
 $isoName='NextGen-LocalLab-RockyLinux-'+([string]$GuestVm.provisioning_iso_sha256).Substring(0,12)+'.iso'
 $iso=Get-VerifiedDownload -Url ([string]$GuestVm.provisioning_iso_url) -Sha256 ([string]$GuestVm.provisioning_iso_sha256) -FileName $isoName -JobId $JobId -LeaseToken $script:CurrentLeaseToken
 $script:ProvisioningStage='Creating Local Lab working directory'
 Write-RunnerLog ($script:ProvisioningStage+'; path='+[string]$vmDir)
 # Use the direct .NET API at this exact stage. This avoids PowerShell
 # function argument binding entirely and is safe when the directory exists.
 try {
  $resolvedVmDir=[System.IO.Path]::GetFullPath([string]$vmDir)
  $null=[System.IO.Directory]::CreateDirectory($resolvedVmDir)
  if(-not [System.IO.Directory]::Exists($resolvedVmDir)){throw 'Windows did not confirm the Local Lab working directory exists.'}
  $vmDir=$resolvedVmDir
  Write-RunnerLog ('Local Lab working directory ready; path='+$vmDir)
 } catch {
  $e=$_.Exception
  $detail='type='+$e.GetType().FullName+
   '; message='+$e.Message+
   '; error_id='+$_.FullyQualifiedErrorId+
   '; category='+$_.CategoryInfo.ToString()+
   '; position='+$_.InvocationInfo.PositionMessage+
   '; stack='+$_.ScriptStackTrace
  Write-RunnerLog ('Local Lab working directory creation failed; path='+[string]$vmDir+'; '+$detail) 'ERROR'
  throw ('Local Lab working directory creation failed: '+$e.Message+'; path='+[string]$vmDir)
 }
 $ksPath=Join-Path $vmDir 'ks.cfg';$auxPath=Join-Path $vmDir 'unattended-aux'
 Reset-RockyAuxiliaryMedia -VmDirectory $vmDir -AuxiliaryBasePath $auxPath

  $script:ProvisioningStage='Preparing SSH key';Write-RunnerLog $script:ProvisioningStage
  $privateKey=$keyBase;$publicKeyPath=$keyBase+'.pub'
  if(-not (Test-Path -LiteralPath $privateKey)){
   # Keep the per-job private key beside the VM disk, not in the transient
   # runner working/root area. The VM directory is retained for resume/recovery.
   # Windows PowerShell 5.1 can drop/reshape empty native arguments when
   # invoking ssh-keygen through the call operator. Pass an explicit native
   # command line so -N receives an empty passphrase as the required argument.
   $keyComment='nextgen-local-lab-'+[string]$JobId
   $psi=New-Object System.Diagnostics.ProcessStartInfo
   $psi.FileName=[string]$sshKeygen.Source
   $psi.Arguments='-q -t ed25519 -N "" -C "'+$keyComment.Replace('"','\"')+'" -f "'+([string]$privateKey).Replace('"','\"')+'"'
   $psi.UseShellExecute=$false
   $psi.CreateNoWindow=$true
   $psi.RedirectStandardOutput=$true
   $psi.RedirectStandardError=$true
   $keyProcess=New-Object System.Diagnostics.Process
   $keyProcess.StartInfo=$psi
   try {
    if(-not $keyProcess.Start()){throw 'Windows could not start ssh-keygen.'}
    $keyStdout=$keyProcess.StandardOutput.ReadToEnd()
    $keyStderr=$keyProcess.StandardError.ReadToEnd()
    $keyProcess.WaitForExit()
    $keyExitCode=$keyProcess.ExitCode
    $keyOutput=(@($keyStdout,$keyStderr)|Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join [Environment]::NewLine
   } finally { $keyProcess.Dispose() }
   if($keyExitCode -ne 0 -or -not (Test-Path -LiteralPath $publicKeyPath)){
    throw ('Could not create the per-job guest SSH key pair (ssh-keygen exit '+$keyExitCode+'): '+$keyOutput.Trim())
   }
   Write-RunnerLog ('Per-job Ed25519 SSH key pair created successfully in durable VM directory; path='+$privateKey)
  } else { Write-RunnerLog ('Existing per-job SSH key found in durable VM directory; preserving it; path='+$privateKey) }
  if(-not (Test-Path -LiteralPath $privateKey) -or -not (Test-Path -LiteralPath $publicKeyPath)){
   throw ('The per-job SSH key pair was not persisted in the VM directory. Private key: '+$privateKey)
  }
  $keyCheck=& $sshKeygen.Source -y -f $privateKey 2>&1
  if($LASTEXITCODE -ne 0){throw ('The per-job SSH private key cannot be read by OpenSSH: '+(($keyCheck|Out-String).Trim()))}
  $derivedPublic=([string]($keyCheck|Select-Object -First 1)).Trim()
  $storedPublic=([IO.File]::ReadAllText($publicKeyPath)).Trim()
  if($derivedPublic -ne $storedPublic){throw 'The per-job SSH public key does not match its private key. The VM has not been started.'}
  Write-RunnerLog ('Per-job SSH key persistence and pair consistency verified; path='+$privateKey)
 $pub=[IO.File]::ReadAllText($publicKeyPath).Trim()
  # Restrict the per-job private key to the current Windows account.
  & icacls.exe $privateKey /inheritance:r /grant:r ($env:USERNAME+':R') | Out-Null
  if($LASTEXITCODE -ne 0){throw 'Could not restrict access to the per-job guest SSH private key.'}
  $script:ProvisioningStage='Generating Rocky Linux unattended installation file';Write-RunnerLog $script:ProvisioningStage
 $ksHash=New-LocalLabKickstart -Path $ksPath -SshPublicKey $pub
  Write-RunnerLog 'ROCKY_KICKSTART_STORAGE_POLICY=single_verified_vdi_autopart_lvm; ignoredisk=disabled; drives_option=disabled; clearpart=disabled'
 $created=$false
 try {
  $guestOsType=if([string]::IsNullOrWhiteSpace([string]$GuestVm.os_type)){'RedHat_64'}else{[string]$GuestVm.os_type}
  $script:ProvisioningStage='Registering VirtualBox VM';Write-RunnerLog $script:ProvisioningStage
   $result=& $vb createvm --name $vmName --ostype $guestOsType --basefolder $vmBase --register 2>&1
  if($LASTEXITCODE -ne 0){throw ('VirtualBox VM registration failed: '+(($result|Out-String).Trim()))};$created=$true
  $registeredVms=& $vb list vms 2>&1
  if($LASTEXITCODE -ne 0 -or (($registeredVms -join [Environment]::NewLine) -notmatch [regex]::Escape('"'+$vmName+'"'))){throw ('VirtualBox created the VM but did not list it in the current VirtualBox profile. VM and files are preserved. VBoxManage output: '+(($registeredVms|Out-String).Trim()))}
  $registeredInfo=& $vb showvminfo $vmName --machinereadable 2>&1
  if($LASTEXITCODE -ne 0){throw ('VirtualBox registered the VM but showvminfo failed: '+(($registeredInfo|Out-String).Trim()))}
  $registeredUuid=([string](@($registeredInfo|Where-Object {$_ -match '^UUID='}|Select-Object -First 1)[0]) -replace '^UUID=','').Trim('"')
  Write-RunnerLog ('VirtualBox VM registered and visible to VBoxManage list vms; name='+$vmName+'; uuid='+$registeredUuid+'; basefolder='+$vmBase)
  $description='NextGen Local Lab managed VM; JobId='+$JobId+'; Course='+$CourseName
  $script:ProvisioningStage='Configuring VirtualBox VM settings';Write-RunnerLog $script:ProvisioningStage
   $result=& $vb modifyvm $vmName --description $description --memory ([int]($GuestVm.ram_gb*1024)) --cpus ([int]$GuestVm.cpus) --ioapic on --boot1 dvd --boot2 disk --nic1 nat 2>&1
  if($LASTEXITCODE -ne 0){throw ('VirtualBox VM configuration failed: '+(($result|Out-String).Trim()))}
  $script:ProvisioningStage='Creating virtual disk'
  Write-RunnerLog ($script:ProvisioningStage+'; path='+$diskPath+'; size_gb='+[string]$GuestVm.disk_gb)
  # Reuse only a verifiable disk belonging to this job. Never overwrite or delete
  # an existing disk whose ownership or health cannot be confirmed.
  if([System.IO.File]::Exists([string]$diskPath)){
   Write-RunnerLog ('A disk file already exists; verifying it before reuse: '+$diskPath)
   $diskInfo=& $vb showmediuminfo disk $diskPath 2>&1
   $diskInfoExit=$LASTEXITCODE
   if($diskInfoExit -ne 0){
    throw ('A disk file already exists but VirtualBox could not verify it (exit '+$diskInfoExit+'). It has been preserved; no replacement was attempted. Details: '+(($diskInfo|Out-String).Trim()))
   }
   $diskLength=(New-Object System.IO.FileInfo([string]$diskPath)).Length
   if($diskLength -lt 1048576){throw ('The existing VDI is unexpectedly small ('+$diskLength+' bytes). It has been preserved for manual recovery; no replacement was attempted.')}
   Write-RunnerLog ('Existing VDI verified and reused; bytes='+$diskLength)
  } else {
   $diskStdout=Join-Path $vmDir 'vbox-create-disk.stdout.log'
   $diskStderr=Join-Path $vmDir 'vbox-create-disk.stderr.log'
   $diskPsi=New-Object System.Diagnostics.ProcessStartInfo
   $diskPsi.FileName=[string]$vb
   $diskArgs=@('createmedium','disk','--filename',[string]$diskPath,'--size',[string]([int]($GuestVm.disk_gb*1024)),'--format','VDI','--variant','Standard')
   $diskPsi.Arguments=(($diskArgs | ForEach-Object { ConvertTo-LocalLabProcessArgument ([string]$_) }) -join ' ')
   $diskPsi.UseShellExecute=$false
   $diskPsi.CreateNoWindow=$true
   $diskPsi.RedirectStandardOutput=$true
   $diskPsi.RedirectStandardError=$true
   $diskProcess=New-Object System.Diagnostics.Process
   $diskProcess.StartInfo=$diskPsi
   try {
    if(-not $diskProcess.Start()){throw 'Windows could not start VBoxManage to create the virtual disk.'}
    $stdoutTask=$diskProcess.StandardOutput.ReadToEndAsync()
    $stderrTask=$diskProcess.StandardError.ReadToEndAsync()
    $diskLastRenewal=[DateTime]::UtcNow
    while(-not $diskProcess.WaitForExit(1000)){
     if(([DateTime]::UtcNow-$diskLastRenewal).TotalSeconds -ge 45){
      $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$script:CurrentLeaseToken}
      $diskLastRenewal=[DateTime]::UtcNow
     }
    }
    $diskExitCode=$diskProcess.ExitCode
    $diskOut=$stdoutTask.Result
    $diskErr=$stderrTask.Result
   } finally { $diskProcess.Dispose() }
   [System.IO.File]::WriteAllText($diskStdout,[string]$diskOut,[System.Text.UTF8Encoding]::new($false))
   [System.IO.File]::WriteAllText($diskStderr,[string]$diskErr,[System.Text.UTF8Encoding]::new($false))
   Write-RunnerLog ('VBoxManage disk creation exit_code='+$diskExitCode+'; stdout_log='+$diskStdout+'; stderr_log='+$diskStderr)
   if($diskExitCode -ne 0){
    throw ('VirtualBox virtual disk creation failed (exit '+$diskExitCode+'). stdout: '+([string]$diskOut).Trim()+'; stderr: '+([string]$diskErr).Trim())
   }
   if(-not [System.IO.File]::Exists([string]$diskPath)){throw ('VBoxManage reported success but the expected VDI was not created: '+$diskPath)}
   $diskLength=(New-Object System.IO.FileInfo([string]$diskPath)).Length
   if($diskLength -lt 1048576){throw ('VBoxManage created an unexpectedly small VDI ('+$diskLength+' bytes). The file is preserved; details are in '+$diskStderr)}
   $diskInfo=& $vb showmediuminfo disk $diskPath 2>&1
   $diskInfoExit=$LASTEXITCODE
   if($diskInfoExit -ne 0){throw ('The new VDI was created but VirtualBox could not verify it (exit '+$diskInfoExit+'): '+(($diskInfo|Out-String).Trim())+'. The disk was preserved.')}
   Write-RunnerLog ('New VDI created and verified; bytes='+$diskLength)
  }
  $script:ProvisioningStage='Creating virtual disk controller';Write-RunnerLog $script:ProvisioningStage
   $result=& $vb storagectl $vmName --name 'SATA Controller' --add sata --controller IntelAhci 2>&1
  if($LASTEXITCODE -ne 0){throw ('VirtualBox storage controller creation failed: '+(($result|Out-String).Trim()))}
  $script:ProvisioningStage='Attaching virtual disk';Write-RunnerLog $script:ProvisioningStage
   $result=& $vb storageattach $vmName --storagectl 'SATA Controller' --port 0 --device 0 --type hdd --medium $diskPath 2>&1
  if($LASTEXITCODE -ne 0){throw ('Virtual disk attachment failed: '+(($result|Out-String).Trim()))}
  $diskAttachCheck=@(& $vb showvminfo $vmName --machinereadable 2>&1)
  $diskAttachExit=$LASTEXITCODE
  if($diskAttachExit -ne 0){throw ('Could not verify the Local Lab virtual disk attachment (VBoxManage exit '+$diskAttachExit+').')}
  $diskAttachLine=@($diskAttachCheck | Where-Object {([string]$_).Trim() -match '^"SATA Controller-0-0"='} | Select-Object -First 1)
  $attachedDiskPath=''
  if($diskAttachLine.Count -gt 0){
   # VBoxManage --machinereadable escapes Windows path separators.
   # Decode the value before comparing it with the expected filesystem path.
   $attachedDiskRaw=([string]$diskAttachLine[0] -replace '^\s*"SATA Controller-0-0"=','').Trim().Trim('"')
   $attachedDiskPath=($attachedDiskRaw -replace '\\\\','\')
   try{$attachedDiskPath=[System.IO.Path]::GetFullPath($attachedDiskPath).TrimEnd('\')}catch{}
  }
  $expectedDiskPath=[System.IO.Path]::GetFullPath([string]$diskPath).TrimEnd('\')
  if($diskAttachLine.Count -eq 0 -or
     -not [string]::Equals($attachedDiskPath,$expectedDiskPath,[System.StringComparison]::OrdinalIgnoreCase)){
   throw ('The dedicated Local Lab VDI is not verified at SATA Controller port 0. VM was not started. Expected: '+$expectedDiskPath+'; reported: '+$attachedDiskPath+'. No disk was replaced or deleted.')
  }
  Write-RunnerLog ('VERIFIED_GUEST_DISK_ATTACHMENT controller="SATA Controller" port=0 disk="'+$diskPath+'"')
  $null=Assert-LocalLabSingleInstallationDisk -VBoxManage $vb -VmName $vmName -ExpectedDiskPath $diskPath
  # VirtualBox's unattended engine creates the auxiliary boot media and injects
  # the Kickstart script into the Rocky installer boot flow. No external host is needed.
  $script:ProvisioningStage='Preparing VirtualBox unattended Rocky Linux installation';Write-RunnerLog $script:ProvisioningStage
  # VirtualBox 7.2 requires a non-empty unattended user password even when a
  # custom Kickstart template performs account creation and SSH-key bootstrap.
  # Generate a per-job high-entropy value; never write it to the runner log.
  $unattendedPasswordBytes=New-Object byte[] 32
  $unattendedRng=[System.Security.Cryptography.RandomNumberGenerator]::Create()
  try{$unattendedRng.GetBytes($unattendedPasswordBytes)}finally{$unattendedRng.Dispose()}
  $unattendedPassword=([BitConverter]::ToString($unattendedPasswordBytes)).Replace('-','')
  [Array]::Clear($unattendedPasswordBytes,0,$unattendedPasswordBytes.Length)
  $result=& $vb unattended install $vmName ('--iso='+$iso) ('--script-template='+$ksPath) ('--auxiliary-base-path='+$auxPath) '--user=nextgen' ('--password='+$unattendedPassword) '--full-user-name=NextGen Local Lab' '--locale=en_US' '--time-zone=UTC' ('--hostname='+$vmName.ToLowerInvariant()+'.local') 2>&1
  $unattendedExitCode=$LASTEXITCODE
  $unattendedPassword=$null
  if($unattendedExitCode -ne 0){throw ('VirtualBox unattended Kickstart preparation failed (exit '+$unattendedExitCode+'): '+(($result|Out-String).Trim()))}
  $ksHash=Restore-RockyAuxKickstart -VmDirectory $vmDir -SshPublicKey $pub
  $null=Set-RockyAuxGrubKickstart -VmDirectory $vmDir
  $script:ProvisioningStage='Verifying BIOS, graphics, DVD attachment and installer boot order';Write-RunnerLog $script:ProvisioningStage
  $installerInfo=Set-LocalLabInstallerBootConfig -VBoxManage $vb -VmName $vmName -IsoPath $iso
  $script:ProvisioningStage='Configuring guest SSH access';Write-RunnerLog $script:ProvisioningStage
   $result=& $vb modifyvm $vmName ('--natpf1=nextgen-ssh,tcp,127.0.0.1,'+$sshPort+',,22') 2>&1
  if($LASTEXITCODE -ne 0){throw ('Guest SSH NAT forwarding configuration failed: '+(($result|Out-String).Trim()))}
  $script:ProvisioningStage='Starting visible VirtualBox Local Lab VM';Write-RunnerLog ($script:ProvisioningStage+'; mode=gui; vm='+$vmName)
   $result=& $vb startvm $vmName --type gui 2>&1
  if($LASTEXITCODE -ne 0){throw ('Persistent VM could not be started in the visible VirtualBox console (exit '+$LASTEXITCODE+'): '+(($result|Out-String).Trim())+'. VM and disk remain registered and preserved; no headless fallback was attempted.')}
  $postStartInfo=& $vb showvminfo $vmName --machinereadable 2>&1
  if($LASTEXITCODE -ne 0){throw ('VirtualBox started the VM but could not verify its registered state: '+(($postStartInfo|Out-String).Trim()))}
  $postState=([string](@($postStartInfo|Where-Object {$_ -match '^VMState='}|Select-Object -First 1)[0]) -replace '^VMState=','').Trim('"')
  $postVms=& $vb list vms 2>&1
  if(($postVms -join [Environment]::NewLine) -notmatch [regex]::Escape('"'+$vmName+'"')){throw 'The VM started but is no longer visible in the active VirtualBox registration list. VM and disk are preserved.'}
  Write-RunnerLog ('Visible VirtualBox VM start verified; name='+$vmName+'; state='+$postState+'; manager_registration=present; vm_directory='+$vmDir)
  return @{vm_name=$vmName;state='kickstart_installing';vm_directory=$vmDir;disk_path=$diskPath;ssh_port=$sshPort;kickstart_sha256=$ksHash;ssh_key_path=$privateKey;vbox_manage_path=$vb;resource_decision=$resourceDecision;message='Rocky Linux unattended installation started in the visible VirtualBox console. The VM is registered in the current VirtualBox profile; guest SSH bootstrap and course health checks remain pending.'}
 } catch {
  # Never unregister or delete a VM automatically after an ambiguous failure.
  # Preserve partial artifacts for explicit admin recovery and diagnostics.
  throw ('Persistent VM provisioning stopped safely at stage ['+$script:ProvisioningStage+']. VM artifacts, if created, were preserved for recovery. '+$_.Exception.Message)
 }
}


function Wait-ForRockyGuestSsh($VmResult,[string]$JobId,[string]$LeaseToken,[int]$TimeoutMinutes=60) {
 $ssh=Get-Command ssh.exe -ErrorAction SilentlyContinue
 if(-not $ssh){$ssh=Get-Command ssh -ErrorAction SilentlyContinue}
 if(-not $ssh){throw 'Windows OpenSSH Client (ssh.exe) is required to verify the Rocky Linux guest. Install the Windows OpenSSH Client feature and retry.'}
 if(-not (Test-Path -LiteralPath $VmResult.ssh_key_path)){
  $keyPath=[string]$VmResult.ssh_key_path
  $vmDir=[string]$VmResult.vm_directory
  Write-RunnerLog ('Guest verification blocked because job SSH private key is missing; job_id='+$JobId+'; key_path='+$keyPath+'; vm_directory='+$vmDir+'; vm_name='+[string]$VmResult.vm_name) 'ERROR'
  throw ('The job-specific SSH private key is missing: '+$keyPath+'. The VM and disk are preserved; no replacement key will be generated.')
 }
 $port=[int]$VmResult.ssh_port
 $key=[string]$VmResult.ssh_key_path
 $startedAt=[DateTime]::UtcNow
 $deadline=$startedAt.AddMinutes($TimeoutMinutes)
 $lastRenewal=$startedAt
 $lastDiagnostic=$startedAt.AddSeconds(-60)
 $lastBackendProgress=$startedAt.AddSeconds(-180)
 $lastDetail='Guest SSH is not accepting connections yet.'
 $vbPath=[string]$VmResult.vbox_manage_path
 if([string]::IsNullOrWhiteSpace($vbPath)){$vbPath=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'}
 $vb=$null
 if(Test-Path -LiteralPath $vbPath){$vbPath=[System.IO.Path]::GetFullPath($vbPath)}else{$vbPath=$null}
 while([DateTime]::UtcNow -lt $deadline){
  try {
   $now=[DateTime]::UtcNow
   if(($now-$lastRenewal).TotalSeconds -ge 45){
    $null=Invoke-RunnerApi @{action='lease_update';mode='renew';job_id=$JobId;lease_token=$LeaseToken}
    $lastRenewal=$now
   }
   $args=@('-i',$key,'-p',[string]$port,'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL','-o','ConnectTimeout=8','-o','ServerAliveInterval=10','-o','ServerAliveCountMax=2','nextgen@127.0.0.1','cat /etc/rocky-release && test "$(systemctl is-active sshd)" = active && test -n "$(ip -4 route)" && sudo -n true')
   $output=& $ssh.Source @args 2>&1
   $exit=$LASTEXITCODE
   if($exit -eq 0){
    $release=($output|Out-String).Trim()
    if($release -notmatch '^Rocky Linux release 10(?:\.|\s)') { throw ('The guest responded over SSH but is not the expected Rocky Linux 10 release. Detected: '+$release) }
    Write-RunnerLog ('Guest SSH validation passed after '+[int]([DateTime]::UtcNow-$startedAt).TotalSeconds+' seconds; release='+$release)
    return @{verified=$true;release=$release;ssh_port=$port;verified_at=[DateTime]::UtcNow.ToString('o')}
   }
   $lastDetail=(($output|Out-String).Trim())
   if([string]::IsNullOrWhiteSpace($lastDetail)){$lastDetail='SSH connection is not ready; ssh.exe exit code '+$exit+'.'}
  } catch {
   if($_.Exception.Message -match 'not the expected Rocky Linux 10'){throw}
   $lastDetail=$_.Exception.Message
  }
  $now=[DateTime]::UtcNow
  if(($now-$lastDiagnostic).TotalSeconds -ge 60){
   $elapsed=[int]($now-$startedAt).TotalSeconds
   $vmState='unknown'
   if($vbPath){
    try{
     $vmInfo=& $vbPath showvminfo ([string]$VmResult.vm_name) --machinereadable 2>&1
     if($LASTEXITCODE -eq 0){
      $stateLine=@($vmInfo | Where-Object { [string]$_ -match '^VMState=' } | Select-Object -First 1)
      if($stateLine.Count -gt 0){$vmState=([string]$stateLine[0] -replace '^VMState=','').Trim('"')}
     }else{$vmState='showvminfo_failed'}
    }catch{$vmState='diagnostic_error'}
   }
   $diagnostic='Rocky guest install wait; elapsed_seconds='+$elapsed+'; vm_state='+$vmState+'; ssh_port='+$port+'; last_ssh='+$lastDetail
   Write-RunnerLog $diagnostic
   if($vbPath -and $elapsed -ge 300 -and ($elapsed % 300) -lt 25){
    try{
     $vmDir=[string]$VmResult.vm_directory
     if([string]::IsNullOrWhiteSpace($vmDir)){$vmDir=Split-Path -Parent ([string]$VmResult.disk_path)}
     $shot=Join-Path $vmDir ('guest-install-diagnostic-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'.png')
     $shotOut=& $vbPath controlvm ([string]$VmResult.vm_name) screenshotpng $shot 2>&1
     if($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $shot)){Write-RunnerLog ('Guest installer screenshot captured; path='+$shot)}else{Write-RunnerLog ('Guest installer screenshot capture failed: '+(($shotOut|Out-String).Trim())) 'WARN'}
     $detailPath=Join-Path $vmDir 'guest-install-showvminfo.txt'
     $detailOut=& $vbPath showvminfo ([string]$VmResult.vm_name) --machinereadable 2>&1
     [IO.File]::WriteAllLines($detailPath,[string[]]@($detailOut),[Text.UTF8Encoding]::new($false))
     $vboxLogPath=Join-Path $vmDir 'Logs\VBox.log'
     if(Test-Path -LiteralPath $vboxLogPath){
      $vboxLogCopy=Join-Path $vmDir 'guest-install-vbox-log-tail.txt'
      $vboxTail=Get-Content -LiteralPath $vboxLogPath -Tail 300 -ErrorAction Stop
      [IO.File]::WriteAllLines($vboxLogCopy,[string[]]@($vboxTail),[Text.UTF8Encoding]::new($false))
      Write-RunnerLog ('VirtualBox runtime log snapshot saved; path='+$vboxLogCopy)
     }
     Write-RunnerLog ('Guest installation VM configuration snapshot saved; path='+$detailPath)
    }catch{Write-RunnerLog ('Guest installation diagnostic snapshot failed: '+$_.Exception.Message) 'WARN'}
   }
   Write-Host ('Installation still running: {0} elapsed; VM={1}; SSH check pending. VirtualBox console should be visible.' -f ([TimeSpan]::FromSeconds($elapsed).ToString('hh\:mm\:ss')),$vmState) -ForegroundColor Cyan
   $lastDiagnostic=$now
  }
  if(($now-$lastBackendProgress).TotalSeconds -ge 180){
   $elapsedMinutes=[int][Math]::Floor(($now-$startedAt).TotalMinutes)
   $message=('Rocky Linux installation is still in progress. Elapsed: '+$elapsedMinutes+' minutes. VM: '+$VmResult.vm_name+'. Waiting for guest SSH and base OS checks; the VM and disk are preserved.')
   $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$JobId;lease_token=$LeaseToken;status='verification';progress=75;step='guest_installation_wait';message=$message}
   $lastBackendProgress=$now
  }
  Start-Sleep -Seconds 20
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

function Install-RockyGuestPackages($VmResult,[string[]]$GuestPackages,[string]$JobId,[string]$LeaseToken,[string]$StageName='course') {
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
 $sshArgs=@('-i',[string]$VmResult.ssh_key_path,'-p',[string]$VmResult.ssh_port,'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL','-o','ConnectTimeout=15','-o','ServerAliveInterval=15','-o','ServerAliveCountMax=3','nextgen@127.0.0.1',$remoteCommand)
 $argumentLine=(($sshArgs | ForEach-Object { ConvertTo-LocalLabProcessArgument ([string]$_) }) -join ' ')
 $safeStage=($StageName -replace '[^A-Za-z0-9_-]','_')
 $stdoutPath=Join-Path ([string]$VmResult.vm_directory) ('guest-package-'+$safeStage+'.stdout.log')
 $stderrPath=Join-Path ([string]$VmResult.vm_directory) ('guest-package-'+$safeStage+'.stderr.log')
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

function Install-RockyGuestPackageStages($VmResult,$PackageStages,[string]$JobId,[string]$LeaseToken) {
 if($null -eq $PackageStages){throw 'The signed manifest does not contain package stages.'}
 $stageDefinitions=@(
  @{name='Pre-packages';key='pre_packages';progress=90;step='guest_pre_packages'},
  @{name='Course packages';key='course_packages';progress=93;step='guest_course_packages'},
  @{name='Post-packages';key='post_packages';progress=96;step='guest_post_packages'}
 )
 $all=@();$stageResults=@()
 foreach($stage in $stageDefinitions){
  $items=@($PackageStages.($stage.key) | ForEach-Object {[string]$_})
  if($items.Count -gt 50){throw ("The signed manifest contains too many packages in "+$stage.name+".")}
  foreach($item in $items){
   if($item -notmatch '^[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}$'){throw ("Invalid package name in "+$stage.name+".")}
   if($all -contains $item){throw ("Duplicate package across signed installation stages: "+$item)}
   $all += $item
  }
  if($items.Count -eq 0){Write-RunnerLog ("Package stage skipped because it is empty: "+$stage.name);continue}
  Write-Host ("Installing "+$stage.name+" ("+$items.Count+" packages)...") -ForegroundColor Cyan
  $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$JobId;lease_token=$LeaseToken;status='verification';progress=$stage.progress;step=$stage.step;message=("Installing "+$stage.name+" inside Rocky Linux.")}
  $result=Install-RockyGuestPackages -VmResult $VmResult -GuestPackages $items -JobId $JobId -LeaseToken $LeaseToken -StageName $stage.key
  $stageResults += [pscustomobject]@{stage=$stage.name;installed_packages=@($result.installed_packages)}
  Write-Host ("Completed "+$stage.name+".") -ForegroundColor Green
 }
 if($all.Count -lt 1 -or $all.Count -gt 50){throw 'The signed manifest must resolve to between 1 and 50 total unique guest packages.'}
 return @{installed_packages=$all;stages=$stageResults;count=$all.Count}
}

function Test-RockyGuestHealth($VmResult,[string[]]$GuestPackages) {
 $ssh=Get-Command ssh.exe -ErrorAction SilentlyContinue
 if(-not $ssh){$ssh=Get-Command ssh -ErrorAction SilentlyContinue}
 if(-not $ssh){throw 'Windows OpenSSH Client is required for final Rocky Linux health checks.'}
 $packages=($GuestPackages -join ' ')
 $remoteCommand='grep -q "^Rocky Linux release 10" /etc/rocky-release && test "$(systemctl is-active sshd)" = active && test -n "$(ip -4 route)" && sudo -n true && df -Pk / >/dev/null && test -w /tmp && for p in '+$packages+'; do rpm -q "$p" >/dev/null 2>&1 || exit 32; done'
 $args=@('-i',[string]$VmResult.ssh_key_path,'-p',[string]$VmResult.ssh_port,'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL','-o','ConnectTimeout=15','nextgen@127.0.0.1',$remoteCommand)
 $output=& $ssh.Source @args 2>&1
 if($LASTEXITCODE -ne 0){throw ('Final Rocky Linux health checks failed. '+(($output|Out-String).Trim()))}
 $release=($output|Out-String).Trim()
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
 $https=$false
 try{$null=Invoke-WebRequest -Uri ($SupabaseUrl.TrimEnd('/')+'/auth/v1/health') -Method Get -Headers @{apikey=$ApiKey} -UseBasicParsing -TimeoutSec 10;$https=$true}catch{try{if($_.Exception.Response){$https=$true}}catch{}}
 $ramGb=[Math]::Round(([double]$cs.TotalPhysicalMemory/1GB),1)
 $availableRamGb=[Math]::Round((Get-AvailablePhysicalMemoryBytes)/1GB,1)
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
 $memoryOk=($availableRamGb -ge 6)
 $diskOk=($freeGb -ge 30)
 $checks=@(
  @{name='Windows';passed=$windowsOk;severity='blocker';detail=$os.Caption},
  @{name='64-bit architecture';passed=$archOk;severity='blocker';detail=$arch},
  @{name='Memory for recommended VM provisioning';passed=$memoryOk;severity='warning';detail=("$ramGb GB installed; $availableRamGb GB currently available; requires 6 GB currently available for the selected 6 GB guest; installed RAM is informational")},
  @{name='Free disk space for VM provisioning';passed=$diskOk;severity='warning';detail=("$freeGb GB free on C:; 30 GB recommended minimum")},
  @{name='VirtualBox installation';passed=$vbInstalled;severity='action';detail=$(if($vbInstalled){$vbVersion}else{'Not installed; install after student consent'})},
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
 $provisioningReady=($preflightPassed -and $vbInstalled -and $diskOk -and $vmCapability -and $vmCapability.passed)
 return @{
  schema_version=4;checked_at=[DateTime]::UtcNow.ToString('o');hostname=$env:COMPUTERNAME
  windows_caption=$os.Caption;windows_version=$os.Version;architecture=$arch;ram_gb=$ramGb;available_ram_gb=$availableRamGb;cpu_count=$cpuCount;free_disk_gb=$freeGb
  virtualization_enabled=$firmwareVirtualization;hypervisor_present=$hypervisorPresent
  virtualization_wmi_is_informational=$true
  virtualbox_installed=$vbInstalled;virtualbox_version=$vbVersion
  virtualbox_vm_engine_test=$(if($null -ne $vmCapability){[bool]$vmCapability.passed}else{$null});virtualbox_vm_engine_detail=$vmCapabilityDetail
  vm_provisioning_ready=$provisioningReady
  network_https=$https;passed=$preflightPassed
  provisioning_warnings=$provisioningWarnings;checks=$checks
 }
}

Write-Host 'NextGen Local Lab — Secure installer' -ForegroundColor Cyan
Write-Host ("Diagnostic log: $LogFile") -ForegroundColor DarkCyan
Write-RunnerLog ("Runner started. version=$RunnerVersion; device_id=$DeviceId")
$script:LastWaitingState = $null
$preflightReport=Get-LocalLabPreflight
$vmCapabilityLabel=if($null -eq $preflightReport.virtualbox_vm_engine_test){'not tested (VirtualBox not installed)'}elseif($preflightReport.virtualbox_vm_engine_test){'PASSED'}else{'FAILED'}
Write-Host ("Preflight {0}; VirtualBox VM capability: {1}; VirtualBox: {2}." -f $(if($preflightReport.passed){'passed'}else{'needs attention'}),$vmCapabilityLabel,$(if($preflightReport.virtualbox_installed){$preflightReport.virtualbox_version}else{'not installed'})) -ForegroundColor Cyan
if($preflightReport.virtualbox_vm_engine_detail){Write-Host ('VirtualBox test detail: '+$preflightReport.virtualbox_vm_engine_detail) -ForegroundColor DarkCyan}
while($true){
  # Per-cycle state must never leak from a previous job/claim attempt.
  # In particular, a failed claim must not report failure against an expired prior lease.
  $job=$null
  $progress=0
  $script:CurrentLeaseToken=$null
  $script:ProvisioningStage=$null
 try{
  Write-RunnerLog 'Runner polling cycle started.'
  $heartbeat=Invoke-RunnerHeartbeat @{action='heartbeat';hostname=$env:COMPUTERNAME;runner_version=$RunnerVersion;virtualbox_installed=$preflightReport.virtualbox_installed;virtualbox_version=$preflightReport.virtualbox_version;preflight_report=$preflightReport}
  Write-RunnerLog ("Heartbeat accepted; runner_id="+[string]$heartbeat.runner_id+"; status="+[string]$heartbeat.status+"; last_seen_at="+[string]$heartbeat.last_seen_at)
  $claim=Invoke-RunnerApi @{action='claim';device_id=$DeviceId;runner_version=$RunnerVersion;virtualbox_installed=(Test-Path (Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'))}
  if($claim.runner_heartbeat_refreshed){Write-RunnerLog ("Claim heartbeat refreshed; last_seen_at="+[string]$claim.runner_last_seen_at)}
  if(-not $claim.job){
   if($claim.reason_code -eq 'student_consent_required'){
    $waitingState='student_consent_required'
    $waitingMessage='Your approved Local Lab is ready. Select Start Lab Setup in the Student Portal to authorize installation on this computer.'
   } elseif($claim.reason_code -eq 'job_not_claimable'){
    $waitingState='job_not_claimable'
    if(-not [string]::IsNullOrWhiteSpace([string]$script:LastProvisioningFailure)){
     $waitingMessage='The previous Local Lab setup attempt stopped safely: '+[string]$script:LastProvisioningFailure+'. Check the Student Portal for the latest setup status.'
    } else {
     $waitingMessage='The assigned Local Lab setup is not ready to run yet. This window will retry automatically. Check the Student Portal if the setup status does not change.'
    }
   } elseif($claim.reason_code -eq 'no_job_assigned'){
    $waitingState='no_job_assigned'
    $waitingMessage='Computer connected. Waiting for the approved Local Lab setup job to be assigned. The runner will retry automatically.'
   } elseif($claim.reason_code -eq 'verification_in_progress' -or $claim.assigned_job_status -eq 'verification'){
    $waitingState='verification_in_progress'
    $waitingMessage=[string]$claim.message
    if([string]::IsNullOrWhiteSpace($waitingMessage)){
     $waitingMessage='The Local Lab verification lease is still active. The runner will recover the same job after lease expiry; the existing VM and disk are preserved.'
    }
   } elseif($claim.execution_enabled -eq $false -and $claim.queued_job){
    $waitingState='job_queued_validation'
    $waitingMessage='Approved Local Lab installation job is queued. Installation is paused until executor validation is complete. No software has been installed.'
   } elseif($claim.execution_enabled -eq $false){
    $waitingState='executor_validation'
    $waitingMessage='Device connected. Waiting for an approved Local Lab installation job. Installation remains safely paused.'
   } else {
    $waitingState='waiting_for_job'
    $serverMessage=[string]$claim.message
    $reason=[string]$claim.reason_code
    $assignedStatus=[string]$claim.assigned_job_status
    if(-not [string]::IsNullOrWhiteSpace($serverMessage)){
     $waitingMessage=$serverMessage+' The runner will check again in 5 seconds.'
    } else {
     $waitingMessage='Computer connected. No claimable setup job was returned'+
      $(if($reason){' (reason: '+$reason+')'}else{''})+
      $(if($assignedStatus){' (assigned job status: '+$assignedStatus+')'}else{''})+
      '. The runner will check again in 5 seconds.'
    }
    Write-RunnerLog ("Claim returned no job. reason_code=$reason; assigned_job_status=$assignedStatus; execution_enabled=$($claim.execution_enabled); queued_job=$([bool]$claim.queued_job)")
   }
   if($waitingState -eq 'verification_in_progress' -and $claim.verification_recovery){
    $recoveryInfo=$claim.verification_recovery
    Write-RunnerLog ("Verification recovery check: attempted=$($recoveryInfo.attempted); rebound=$($recoveryInfo.rebound); job_status=$($recoveryInfo.job_status); device_match=$($recoveryInfo.device_match); lease_expired=$($recoveryInfo.lease_expired)")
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
   Start-Sleep -Seconds 5
   continue
  }
  $script:LastWaitingState=$null
  $job=$claim.job
  $script:CurrentLeaseToken=$job.lease_token
  if([string]::IsNullOrWhiteSpace([string]$job.lease_token)){throw 'The claim response did not contain a lease token. No installation was started.'}
  Write-RunnerLog ("Claim received; beginning first lease update. job_id=$($job.id)")
  $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='running';progress=2;step='manifest';message='Your approved setup has started. Checking the signed installation instructions.'}
  Write-RunnerLog ("First lease update accepted; requesting signed manifest. job_id=$($job.id)")
  $envl=Invoke-RunnerApi @{action='manifest';job_id=$job.id;lease_token=$job.lease_token}
  if(-not $envl.success){throw ($envl.error -or 'The approved installer instructions could not be loaded.')}
  Test-ManifestSignature $envl
  $manifest=$envl.payload_json|ConvertFrom-Json
  if($manifest.schema_version -ne '1' -or $manifest.job_id -ne $job.id -or $manifest.student_id -ne $job.student_id -or $manifest.course_id -ne $job.course_id){throw 'The signed installer instructions do not match this student, course and setup job.'}
  if([DateTime]::UtcNow -ge [DateTime]::Parse($manifest.expires_at).ToUniversalTime()){throw 'The signed installer instructions have expired. Ask your trainer to retry the setup.'}
  # Validate course-specific host resources before installing prerequisites or VirtualBox.
  $profile=Get-LocalLabCourseProfile -CourseName ([string]$manifest.course_name)
  $resourceCheck=Assert-LocalLabResources -Profile $profile -GuestVm $manifest.guest_vm
  Write-Host ("Host resource check passed: {0} GB usable disk; {1} GB guest RAM; {2} vCPU." -f $resourceCheck.usable_disk_gb,$resourceCheck.required_guest_ram_gb,$manifest.guest_vm.cpus) -ForegroundColor Green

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
   $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='running';progress=$progress;step='windows_prerequisites';message=("Checking "+$pkg.name+".")}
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
  $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='running';progress=55;step='resource_validation';message='Validating course resource requirements and Windows host capacity.'}
  $vmResult=Invoke-PersistentRockyVmProvisioning -GuestVm $manifest.guest_vm -JobId $job.id -CourseName ([string]$manifest.course_name) -Profile $profile
  $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='verification';progress=75;step='kickstart_installation';message=('Persistent Rocky Linux VM '+$vmResult.vm_name+' has started. Waiting for guest installation, SSH and base OS checks; Lab is not Ready yet.')}
  Write-Host ('Persistent VM stage: '+$vmResult.vm_name+' ('+$vmResult.state+').') -ForegroundColor Green
  Write-Host 'Waiting for unattended Rocky Linux installation and guest SSH validation...' -ForegroundColor Cyan
  $guestCheck=Wait-ForRockyGuestSsh -VmResult $vmResult -JobId $job.id -LeaseToken $job.lease_token -TimeoutMinutes 60
  $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='verification';progress=88;step='guest_os_verification';message=('Guest OS verified over SSH: '+$guestCheck.release+'. Installing the approved course software.')}
  Write-Host ('Guest OS verification passed: '+$guestCheck.release) -ForegroundColor Green
  if($manifest.guest_package_stages){
   $packageStages=$manifest.guest_package_stages
  }else{
   # Backward compatibility with previously issued signed v1 manifests.
   $packageStages=[pscustomobject]@{pre_packages=@();course_packages=@($manifest.guest_packages);post_packages=@()}
  }
  $guestInstall=Install-RockyGuestPackageStages -VmResult $vmResult -PackageStages $packageStages -JobId $job.id -LeaseToken $job.lease_token
  $guestPackages=@($guestInstall.installed_packages)
  $null=Send-RunnerProgress @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='verification';progress=97;step='guest_health_checks';message='Course packages installed. Running final Rocky Linux, SSH, sudo, network, disk and RPM verification.'}
  $healthReport=Test-RockyGuestHealth -VmResult $vmResult -GuestPackages $guestPackages
  if(-not $healthReport.all_passed){throw 'Final guest health report did not pass every required check. Lab Ready was not reported.'}
  $completed=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='completed';progress=100;step='lab_ready';message=('Rocky Linux '+$guestCheck.release+' is ready. '+$guestPackages.Count+' approved course packages and all guest health checks passed.');health_report=$healthReport}
  if(-not $completed.success -or $completed.job.status -ne 'completed'){throw 'The backend did not confirm Local Lab completion. The VM and logs are preserved; Lab Ready was not confirmed.'}
  Write-Host ('LOCAL LAB READY: '+$vmResult.vm_name+'; '+$guestPackages.Count+' approved course packages verified.') -ForegroundColor Green
 }catch{
  $failure=$_.Exception.Message
  $exceptionDetail='type='+$_.Exception.GetType().FullName+
   '; error_id='+$_.FullyQualifiedErrorId+
   '; category='+$_.CategoryInfo.ToString()+
   '; position='+$_.InvocationInfo.PositionMessage+
   '; stack='+$_.ScriptStackTrace
  Write-RunnerLog ('PowerShell failure detail: '+$exceptionDetail) 'ERROR'
  $script:LastProvisioningFailure=$failure
  $failedAt=if($script:ProvisioningStage){$script:ProvisioningStage}else{'Before persistent VM provisioning'}
  Write-RunnerLog ("Setup cycle stopped safely at stage [$failedAt]: $failure") 'ERROR'
  $failure="[$failedAt] $failure"
  # If this runner still owns a live lease, report the failure through the
  # authenticated lease API. The backend records the failure event and closes
  # the lease; it never changes retry limits or creates another job.
  if($null -ne $job -and -not [string]::IsNullOrWhiteSpace([string]$job.id) -and
     -not [string]::IsNullOrWhiteSpace([string]$job.lease_token)){
   try{
    $safeFailure=($failure -replace '[\r\n\t]+',' ').Trim()
    if($safeFailure.Length -gt 350){$safeFailure=$safeFailure.Substring(0,350)}
    $null=Invoke-RunnerApi @{action='lease_update';mode='update';job_id=$job.id;lease_token=$job.lease_token;status='failed';progress=$progress;step='runner_exception';message=('Runner stopped safely: '+$safeFailure)}
    Write-RunnerLog ("Backend accepted failed status for job_id=$($job.id).") 'WARN'
   }catch{
    Write-RunnerLog ("Backend failure report was not accepted for job_id=$($job.id): "+$_.Exception.Message) 'ERROR'
   }
  }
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
 Start-Sleep -Seconds 5
}
