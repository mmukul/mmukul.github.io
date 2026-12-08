# NextGen DevSecOps AI - Rocky Linux 10.3 unattended installation acceptance test (v374)
# Creates a separate disposable test VM. Does not touch existing VMs.
# On failure, preserves the VM, disk, ISO, Kickstart, SSH key and logs for diagnosis.

[CmdletBinding()]
param(
    [string]$IsoPath = (Join-Path $env:USERPROFILE 'Downloads\Rocky-10.3-x86_64-minimal.iso'),
    [string]$VmName = '',
    [ValidateSet('DevOps','DevSecOps-Practitioner','DevSecOps-Specialist','GenAI-LLM-Practitioner','AI-Powered-DevSecOps')]
    [string]$CourseName = 'AI-Powered-DevSecOps',
    [string]$WorkRoot = (Join-Path $env:LOCALAPPDATA 'NextGen\LocalLab\v374-acceptance-test'),
    [ValidateRange(0,65536)] [int]$MemoryMB = 0,
    [ValidateRange(0,16)] [int]$CpuCount = 0,
    [int]$DiskGB = 30,
    [int]$SshPort = 22999,
    [int]$TimeoutMinutes = 60,
    [ValidatePattern('^[a-z_][a-z0-9_-]{0,30}$')]
    [string]$InstallUser = 'nextgen',
    [ValidatePattern('^[A-Za-z0-9_.@+-]+$')]
    [string]$InstallLanguage = 'en_US.UTF-8',
    [ValidatePattern('^[A-Za-z0-9_-]+$')]
    [string]$KeyboardLayout = 'us',
    [ValidatePattern('^[A-Za-z0-9_+/-]+$')]
    [string]$TimeZone = 'Asia/Kolkata'
)

$ErrorActionPreference = 'Stop'

# Course-based defaults. Explicit -CpuCount / -MemoryMB values override these defaults.
# 0 means "derive from CourseName"; 1 vCPU remains available as a low-resource override.
if ($CourseName -eq 'DevOps') {
    if ($CpuCount -eq 0) { $CpuCount = 2 }
    if ($MemoryMB -eq 0) { $MemoryMB = 6144 }
}
else {
    if ($CpuCount -eq 0) { $CpuCount = 2 }
    if ($MemoryMB -eq 0) { $MemoryMB = 8192 }
}
if ($CpuCount -lt 1 -or $MemoryMB -lt 2048) {
    throw 'Resolved VM resources are invalid. Use at least 1 vCPU and 2048 MB RAM.'
}
if ([string]::IsNullOrWhiteSpace($VmName)) {
    $courseVmSuffix = switch ($CourseName) {
        'DevOps' { 'DevOps' }
        'DevSecOps-Practitioner' { 'DevSecOps-Practitioner' }
        'DevSecOps-Specialist' { 'DevSecOps-Specialist' }
        'GenAI-LLM-Practitioner' { 'GenAI-LLM-Practitioner' }
        'AI-Powered-DevSecOps' { 'AI-Powered-DevSecOps' }
        default { throw "Unsupported course name for VM naming: $CourseName" }
    }
    $VmName = 'NextGen-' + $courseVmSuffix
}
if ($InstallUser -notmatch '^[a-z_][a-z0-9_-]{0,30}$') {
    throw 'InstallUser must be a valid Linux account name (lowercase letters, digits, underscore or hyphen).'
}
$ExpectedIsoSha256 = '878a3f92281d3eb91ca9d1a195794d47b5bce4e02a85f351c606709e98481cc4'

function New-TemporaryInstallPassword {
    # Cryptographically random, CLI-safe password. Never log or persist this value.
    $alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%+='
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $chars = New-Object char[] 32
    for ($i = 0; $i -lt $bytes.Length; $i++) { $chars[$i] = $alphabet[[int]$bytes[$i] % $alphabet.Length] }
    return (-join $chars)
}
$VBoxManage = Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
$LogPath = Join-Path $WorkRoot 'acceptance-test.log'

function Write-Log([string]$Message) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    Add-Content -LiteralPath $LogPath -Value $line
}

function ConvertTo-WindowsProcessArgument([string]$Value) {
    # Quote for the Windows CRT command-line parser; handles spaces, quotes and trailing slashes.
    if ($null -eq $Value) { return '""' }
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') {
            [void]$builder.Append(('\' * ($slashes * 2 + 1)))
            [void]$builder.Append('"')
            $slashes = 0
            continue
        }
        if ($slashes -gt 0) {
            [void]$builder.Append(('\' * $slashes))
            $slashes = 0
        }
        [void]$builder.Append($ch)
    }
    if ($slashes -gt 0) { [void]$builder.Append(('\' * ($slashes * 2))) }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Protect-VBoxOutput([string]$Text) {
    if ($null -eq $Text) { return '' }
    $safe = $Text
    # Redact complete VirtualBox key/value lines and command-line password arguments.
    $safe = [regex]::Replace($safe, '(?im)^(\s*(?:user-password|admin-password|password)\s*=\s*).*$','$1[REDACTED]')
    $safe = [regex]::Replace($safe, '(?i)(--password(?:=|\s+))("[^"]*"|''[^'']*''|[^\s,;]+)', '$1[REDACTED]')
    return $safe
}
function Invoke-OpenSshProcess([string]$SshPath,[string[]]$Arguments,[string]$Label) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $SshPath
    $psi.Arguments = (($Arguments | ForEach-Object { ConvertTo-WindowsProcessArgument ([string]$_) }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) { throw "$Label could not start ssh.exe." }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        return [pscustomobject]@{ ExitCode = [int]$process.ExitCode; StdOut = $stdout; StdErr = $stderr; Text = (($stdout + "`n" + $stderr).Trim()) }
    } finally { $process.Dispose() }
}

function Test-VBoxVmRegistered([string]$Name) {
    # Do not call `showvminfo <new-name>` as a negative existence test:
    # VBoxManage writes "Could not find..." to stderr and PowerShell 7 can
    # promote native stderr to a terminating NativeCommandError under
    # $ErrorActionPreference='Stop'. `list vms` is a successful query whether
    # or not this VM exists, and exact-name matching avoids false positives.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $VBoxManage
    $psi.Arguments = 'list vms'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) {
            throw 'Could not start VBoxManage to check registered VM names.'
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        if ($process.ExitCode -ne 0) {
            throw ('VBoxManage list vms failed (exit code ' + $process.ExitCode + '): ' + (Protect-VBoxOutput $stderr))
        }
        $escapedName = [regex]::Escape($Name)
        foreach ($line in ($stdout -split '\r?\n')) {
            if ($line -match '^\s*"(?<name>(?:[^"]|"")*)"\s+\{[0-9a-fA-F-]+\}\s*$') {
                $registeredName = $Matches['name'] -replace '""','"'
                if ([string]::Equals($registeredName,$Name,[StringComparison]::OrdinalIgnoreCase)) {
                    return $true
                }
            }
        }
        return $false
    } finally {
        $process.Dispose()
    }
}

function Invoke-VBox([string[]]$Arguments, [string]$Label) {
    Write-Log $Label
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $VBoxManage
    $psi.Arguments = (($Arguments | ForEach-Object { ConvertTo-WindowsProcessArgument ([string]$_) }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) { throw "$Label could not start VBoxManage." }
        # Drain both streams asynchronously to avoid deadlocks and to prevent
        # PowerShell 5.1 from treating VirtualBox's normal stderr progress as an error.
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        $outputText = Protect-VBoxOutput (($stdout + "`n" + $stderr).Trim())
        if ($outputText) {
            foreach ($line in ($outputText -split "`r?`n")) { Write-Log $line }
        }
        if ($process.ExitCode -ne 0) {
            throw "$Label failed (VBoxManage exit code $($process.ExitCode)). $outputText"
        }
        if (-not $outputText) { return @() }
        return @($outputText -split "`r?`n")
    }
    finally {
        $process.Dispose()
    }
}


function Set-VBoxUnattendedBootConfig([string]$VmDirectory,[string]$AuxiliaryBasePath,[string]$KickstartPath,[string]$Label) {
    # Do NOT patch generated GRUB files here: VirtualBox's auxiliary VISO
    # descriptor does not prove that those files are the live boot menu.
    # Validate the exact Kickstart payload and VISO mapping only. Kernel
    # arguments are added to the live GRUB entry immediately before boot.
    if (-not (Test-Path -LiteralPath $KickstartPath)) {
        throw ($Label + ' Kickstart source is missing.')
    }
    $ksText = [IO.File]::ReadAllText($KickstartPath)
    foreach ($required in @('(?m)^#version=RHEL10\s*$','(?m)^text\s*$','(?m)^cdrom\s*$','(?m)^lang\s+','(?m)^keyboard\s+','(?m)^timezone\s+','(?m)^user\s+--name=','(?m)^zerombr\s*$','(?m)^clearpart\s+--all\s+--initlabel\s+--disklabel=msdos\s*$','(?m)^autopart\s+--type=lvm\s*$','(?m)^bootloader\s+--location=mbr\s+--timeout=1\s*$','(?m)^rootpw\s+--lock','(?m)^reboot\s*$','authorized_keys','sshd -t')) {
        if ($ksText -notmatch $required) {
            throw ($Label + ' Kickstart validation failed: required directive/payload not found: ' + $required)
        }
    }

    $searchRoots = @($VmDirectory,(Split-Path -Parent $AuxiliaryBasePath)) | Select-Object -Unique
    $sidecars = @()
    foreach ($rootPath in $searchRoots) {
        if (Test-Path -LiteralPath $rootPath) {
            $sidecars += @(Get-ChildItem -LiteralPath $rootPath -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '(?i)auxks.*\.cfg$' })
        }
    }
    if ($sidecars.Count -eq 0) {
        throw ($Label + ' could not find the VirtualBox auxiliary Kickstart sidecar.')
    }

    $expected = ($ksText -replace '\r\n','\n').Trim()
    $sidecarMatch = $false
    foreach ($sidecar in $sidecars) {
        $actual = ([IO.File]::ReadAllText($sidecar.FullName) -replace '\r\n','\n').Trim()
        if ($actual -ceq $expected) { $sidecarMatch = $true; break }
    }
    if (-not $sidecarMatch) {
        throw ($Label + ' auxiliary Kickstart sidecar does not match ks.cfg.')
    }

    $visoFiles = @()
    foreach ($rootPath in $searchRoots) {
        if (Test-Path -LiteralPath $rootPath) {
            $visoFiles += @(Get-ChildItem -LiteralPath $rootPath -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -ieq '.viso' })
        }
    }
    $mapped = $false
    foreach ($viso in $visoFiles) {
        $descriptor = [IO.File]::ReadAllText($viso.FullName)
        foreach ($record in ($descriptor -split '\r?\n')) {
            $hasDestination = $record -match '(?i)(?:^|[\s=\"''])(?:/|\\)?ks\.cfg(?:=|[\"''\s])'
            $hasSidecar = $record -match '(?i)(?:/|\\|=|[\"''])[^\r\n\"'']*unattended-auxks[^\r\n\"'']*\.cfg'
            if ($hasDestination -and $hasSidecar) { $mapped = $true; break }
        }
        if ($mapped) { break }
    }
    if (-not $mapped) {
        throw ($Label + ' VISO descriptor does not prove that the auxiliary sidecar is mapped to /ks.cfg.')
    }

    Write-Log ($Label + ': Kickstart source, matching auxiliary sidecar, and VISO /ks.cfg mapping verified. Live GRUB will be edited at boot.')
    return @('Kickstart payload verified','Auxiliary sidecar verified','VISO /ks.cfg mapping verified')
}

function Get-IsoGrubKernelLineOffset([string]$IsoPath,[string]$Label) {
    # Inspect the actual checksum-verified Rocky ISO, not VirtualBox's generated
    # auxiliary files. The live GRUB menu is sourced from this installer media.
    $diskImage = Get-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue
    $mountedByScript = $false
    if (-not $diskImage -or -not $diskImage.Attached) {
        $diskImage = Mount-DiskImage -ImagePath $IsoPath -PassThru -ErrorAction Stop
        $mountedByScript = $true
    }
    try {
        $volumes = @(Get-Volume -DiskImage $diskImage -ErrorAction Stop | Where-Object { $_.DriveLetter })
        if ($volumes.Count -eq 0) {
            throw ($Label + ' could not obtain a drive letter for the mounted Rocky ISO.')
        }
        $isoRoot = ([string]$volumes[0].DriveLetter) + ':\'
        $configs = @(Get-ChildItem -LiteralPath $isoRoot -Filter 'grub.cfg' -File -Recurse -Force -ErrorAction SilentlyContinue)
        if ($configs.Count -eq 0) {
            throw ($Label + ' could not find grub.cfg inside the actual Rocky ISO. Refusing blind GRUB keyboard input.')
        }

        foreach ($config in $configs) {
            $cfgLines = [IO.File]::ReadAllLines($config.FullName)
            for ($i = 0; $i -lt $cfgLines.Length; $i++) {
                if ($cfgLines[$i] -match '^\s*menuentry\s+.*(Install|install)') {
                    for ($j = $i + 1; $j -lt [Math]::Min($cfgLines.Length,$i + 50); $j++) {
                        if ($cfgLines[$j] -match '^\s*menuentry\s+') { break }
                        if ($cfgLines[$j] -match '^\s*(?:linux|linuxefi)\s+') {
                            # Empirical live-editor mapping from the captured v354 screen:
                            # the current (j-i-1) count lands on the setparams line.
                            # The ISO source has one additional non-editor/header line
                            # relative to the interactive editor body. Add one Down so
                            # the cursor reaches the actual `linux`/`linuxefi` command.
                            # The post-edit screenshot is the required verification.
                            $offset = $j - $i + 1
                            if ($offset -lt 0) { continue }
                            Write-Log ($Label + ': actual ISO GRUB config=' + $config.FullName + '; menuentry source index=' + $i + '; Linux source index=' + $j + '; live editor mapping: v354 count landed on setparams; v355 adds one Down to target linux; required Down count=' + $offset)
                            return [int]$offset
                        }
                    }
                }
            }
        }
        throw ($Label + ' found GRUB files in the ISO but could not locate the Install menuentry Linux kernel line.')
    }
    finally {
        if ($mountedByScript) {
            Dismount-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue | Out-Null
        }
    }
}

function Send-VBoxKeySequence([string]$VmName,[string[]]$Codes,[string]$Label) {
    # VirtualBox accepts a complete make/break scan-code sequence in one call.
    # Sending the sequence atomically avoids losing the E0 prefix between processes.
    Invoke-VBox (@('controlvm',$VmName,'keyboardputscancode') + $Codes) ($Label + ' scan sequence') | Out-Null
}
function Invoke-RockyBootMenuAutomation([string]$VmName,[string]$VmRoot,[string]$Label,[int]$KernelLineOffset) {
    $before = Join-Path $VmRoot ($VmName + '-grub-before.png')
    $editor = Join-Path $VmRoot ($VmName + '-grub-editor-before-args.png')
    $afterArgs = Join-Path $VmRoot ($VmName + '-grub-editor-after-args.png')
    $after = Join-Path $VmRoot ($VmName + '-grub-after-kickstart-args.png')

    # The original ISO is read-only. Therefore add the Anaconda arguments to
    # the live GRUB Install entry, not to an auxiliary GRUB file that the VM
    # never boots. The VISO remains attached as the second optical medium.
    Start-Sleep -Seconds 8
    Invoke-VBox @('controlvm',$VmName,'screenshotpng',$before) ($Label + ' capture GRUB menu') | Out-Null
    Send-VBoxKeySequence -VmName $VmName -Codes @('E0','48','E0','C8') -Label ($Label + ' select normal Install entry')
    Start-Sleep -Milliseconds 900
    Send-VBoxKeySequence -VmName $VmName -Codes @('12','92') -Label ($Label + ' open live GRUB editor')
    Start-Sleep -Milliseconds 1200
    Invoke-VBox @('controlvm',$VmName,'screenshotpng',$editor) ($Label + ' capture live GRUB editor') | Out-Null

    for ($n = 0; $n -lt $KernelLineOffset; $n++) {
        Send-VBoxKeySequence -VmName $VmName -Codes @('E0','50','E0','D0') -Label ($Label + ' move to actual Install kernel line')
        Start-Sleep -Milliseconds 120
    }
    Send-VBoxKeySequence -VmName $VmName -Codes @('E0','4F','E0','CF') -Label ($Label + ' move to end of Linux kernel line')
    Invoke-VBox @('controlvm',$VmName,'keyboardputstring',' inst.ks=cdrom:/ks.cfg inst.text inst.debug console=ttyS0,115200n8 console=tty0') ($Label + ' append Kickstart and serial diagnostic parameters to live kernel line') | Out-Null
    Start-Sleep -Milliseconds 1200
    Invoke-VBox @('controlvm',$VmName,'screenshotpng',$afterArgs) ($Label + ' capture live kernel line with Kickstart args') | Out-Null

    # F10 boots the edited entry for this boot only; no ISO or existing VM is changed.
    Send-VBoxKeySequence -VmName $VmName -Codes @('44','C4') -Label ($Label + ' boot edited Install entry with F10')
    Start-Sleep -Seconds 12
    Invoke-VBox @('controlvm',$VmName,'screenshotpng',$after) ($Label + ' capture Anaconda startup') | Out-Null
    Write-Log ($Label + ': live GRUB editor moved ' + $KernelLineOffset + ' line(s) from setparams to the Linux kernel command; inspect ' + $afterArgs + ' and verify inst.ks=cdrom:/ks.cfg inst.text appear on the SAME linux/linuxefi line (not setparams) before accepting the run.')
}

function Set-VBoxUnattendedMediaOrder([string]$VmName,[string]$IsoPath,[string]$Label) {
    # Identify the controller from the attachment key before running any other regex:
    # PowerShell's automatic $Matches table is overwritten by subsequent -match operations.
    $info = Invoke-VBox @('showvminfo',$VmName,'--machinereadable') ($Label + ' inspect optical media')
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

    # Use the two devices on IDE port 0. This gives stable machine-readable keys:
    # "IDE-0-0" = Rocky installer ISO; "IDE-0-1" = unattended auxiliary VISO.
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
            Invoke-VBox @('storageattach',$VmName,'--storagectl',$controller,'--port','0','--device',[string]$device,'--type','dvddrive','--medium','none') ($Label + ' detach existing DVD media') | Out-Null
        }
    }
    Invoke-VBox @('storageattach',$VmName,'--storagectl',$controller,'--port','0','--device','0','--type','dvddrive','--medium',$IsoPath) ($Label + ' attach Rocky Linux installer ISO') | Out-Null
    Invoke-VBox @('storageattach',$VmName,'--storagectl',$controller,'--port','0','--device','1','--type','dvddrive','--medium',$visoPath) ($Label + ' attach unattended auxiliary VISO') | Out-Null

    $verify = Invoke-VBox @('showvminfo',$VmName,'--machinereadable') ($Label + ' verify installation media')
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
    # VirtualBox unattended install may override the initial boot order; set it only
    # after both media are attached and verified.
    Invoke-VBox @('modifyvm',$VmName,'--boot1','dvd','--boot2','disk','--boot3','none','--boot4','none') ($Label + ' set DVD-first installation boot order') | Out-Null
    return @{controller=$controller;iso=$isoActual;viso=$visoActual}
}


if (-not (Test-Path -LiteralPath $IsoPath)) { throw "Rocky Linux ISO not found: $IsoPath" }

New-Item -ItemType Directory -Force -Path $WorkRoot | Out-Null
if (-not (Test-Path -LiteralPath $LogPath)) { New-Item -ItemType File -Path $LogPath | Out-Null }

$isoHash = (Get-FileHash -LiteralPath $IsoPath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($isoHash -ne $ExpectedIsoSha256) {
    throw "Rocky Linux ISO SHA-256 mismatch. Expected $ExpectedIsoSha256; received $isoHash. No VM was created."
}
Write-Log "ISO checksum verified: $isoHash"

$existing = Invoke-VBox @('list','vms') 'Check for an existing test VM'
if (($existing -join "`n") -match [regex]::Escape('"' + $VmName + '"')) {
    throw "VM '$VmName' already exists. It was not modified. Choose another -VmName or inspect the existing test VM."
}
$requestedSshPort = $SshPort
$portSelected = $false
for ($attempt = 0; $attempt -lt 100; $attempt++) {
    $candidatePort = $requestedSshPort + $attempt
    if ($candidatePort -gt 65535) { $candidatePort = 22000 + ($candidatePort % 40000) }
    $listener = Get-NetTCPConnection -State Listen -LocalPort $candidatePort -ErrorAction SilentlyContinue
    if (-not $listener) {
        $SshPort = $candidatePort
        $portSelected = $true
        break
    }
}
if (-not $portSelected) {
    throw 'Could not find a free SSH test port in the next 100 ports. Specify -SshPort explicitly.'
}
if ($SshPort -ne $requestedSshPort) {
    Write-Log "Requested SSH port $requestedSshPort was occupied; selected available port $SshPort."
}

$sshKeygen = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
$ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
if (-not $sshKeygen -or -not $ssh) { throw 'Windows OpenSSH Client (ssh-keygen.exe and ssh.exe) is required.' }

$vmRoot = Join-Path $WorkRoot $VmName
New-Item -ItemType Directory -Force -Path $vmRoot | Out-Null
$diskPath = Join-Path $vmRoot ($VmName + '.vdi')
$ksPath = Join-Path $vmRoot 'ks.cfg'
$auxPath = Join-Path $vmRoot 'unattended-aux'
$keyPath = Join-Path $vmRoot 'guest-ssh-ed25519'
$serialLogPath = Join-Path $vmRoot 'installer-serial.log'
$pubPath = $keyPath + '.pub'
$isoCopy = Join-Path $vmRoot 'Rocky-10.3-x86_64-minimal.iso'
$bootIso = Join-Path $vmRoot 'Rocky-10.3-x86_64-minimal-v347-original.iso'



try {
    if (-not (Test-Path -LiteralPath $isoCopy)) {
        Copy-Item -LiteralPath $IsoPath -Destination $isoCopy
    }
    $copiedHash = (Get-FileHash -LiteralPath $isoCopy -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($copiedHash -ne $ExpectedIsoSha256) { throw 'Copied ISO checksum verification failed.' }
    # Keep the original, checksum-verified Rocky ISO. No ISO remastering utility
    # or third-party host dependency is required. VirtualBox receives the
    # Kickstart and text-mode kernel parameters directly; the normal Install
    # entry is selected through VirtualBox's VM keyboard interface below.
    $bootIso = $isoCopy
    Write-Log 'Using the original checksum-verified Rocky ISO; no remastering utility required.'
    $offsetOutput = @(Get-IsoGrubKernelLineOffset -IsoPath $bootIso -Label 'Acceptance test ISO preflight')
    $numericOffsets = @($offsetOutput | Where-Object { $_ -is [byte] -or $_ -is [int16] -or $_ -is [int32] -or $_ -is [int64] })
    if ($numericOffsets.Count -ne 1) {
        $types = ($offsetOutput | ForEach-Object { if ($null -eq $_) { 'null' } else { $_.GetType().FullName + ':' + [string]$_ } }) -join '; '
        throw ('ISO GRUB preflight must return exactly one integer kernel-line offset. Received: ' + $types)
    }
    $grubKernelLineOffset = [int]$numericOffsets[0]
    Write-Log ('Validated scalar GRUB kernel-line offset: ' + $grubKernelLineOffset)

    # Non-destructive SSH key handling:
    # Reuse an existing valid keypair. Never ask to overwrite user test artifacts.
    $privateKeyExists = Test-Path -LiteralPath $keyPath
    $publicKeyExists = Test-Path -LiteralPath $pubPath

    if ($privateKeyExists -and $publicKeyExists) {
        $publicKey = [IO.File]::ReadAllText($pubPath).Trim()
        if ($publicKey -notmatch '^ssh-ed25519\s+[A-Za-z0-9+/=]+') {
            throw "Existing SSH public key is invalid; preserving both files without overwrite: $pubPath"
        }

        # Derive the public key from the existing private key and compare key material.
        $derivedPublicKey = (& $sshKeygen.Source -y -P '""' -f $keyPath 2>$null | Select-Object -First 1)
        $deriveExitCode = $LASTEXITCODE
        if ($deriveExitCode -ne 0 -or [string]::IsNullOrWhiteSpace([string]$derivedPublicKey)) {
            throw "Existing SSH private key cannot be validated with an empty passphrase; files were preserved: $keyPath"
        }

        $providedFields = $publicKey -split '\s+'
        $derivedFields = ([string]$derivedPublicKey).Trim() -split '\s+'
        if ($providedFields.Count -lt 2 -or $derivedFields.Count -lt 2 -or
            $providedFields[0] -ne $derivedFields[0] -or $providedFields[1] -ne $derivedFields[1]) {
            throw "Existing SSH public/private keys do not match; files were preserved: $keyPath"
        }
        Write-Log 'Reusing existing validated Ed25519 SSH key pair; no overwrite performed.'
    }
    elseif ($privateKeyExists -or $publicKeyExists) {
        throw "Incomplete existing SSH key pair detected. No files were changed. Inspect and back up: $keyPath"
    }
    else {
        # Generate only when neither key file exists, so ssh-keygen cannot prompt to overwrite.
        & $sshKeygen.Source -q -t ed25519 -N '""' -C 'nextgen-rocky103-v340-acceptance' -f $keyPath
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $keyPath) -or -not (Test-Path -LiteralPath $pubPath)) {
            throw 'Could not create the temporary Ed25519 test key pair.'
        }
        $publicKey = [IO.File]::ReadAllText($pubPath).Trim()
        if ($publicKey -notmatch '^ssh-ed25519\s+[A-Za-z0-9+/=]+') { throw 'Generated SSH public key is invalid.' }
        Write-Log 'Generated a new Ed25519 SSH key pair because no prior key files existed.'
    }

    & icacls.exe $keyPath /inheritance:r /grant:r ($env:USERNAME + ':R') | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not restrict permissions on the temporary private key.' }

    $kickstart = @"
#version=RHEL10
text
cdrom
lang $InstallLanguage
keyboard $KeyboardLayout
timezone $TimeZone
rootpw --lock
user --name=$InstallUser --groups=wheel --lock --shell=/bin/bash --gecos="NextGen $CourseName Lab User"
firewall --enabled --service=ssh
selinux --enforcing
services --enabled=sshd --disabled=kdump
%addon com_redhat_kdump --disable
%end
network --bootproto=dhcp --device=link --activate --onboot=on
zerombr
# This test VM uses VirtualBox legacy BIOS firmware. Use an MBR disk label so
# Anaconda does not require a separate BIOS boot partition on a GPT disk.
clearpart --all --initlabel --disklabel=msdos
autopart --type=lvm
bootloader --location=mbr --timeout=1
firstboot --disable
reboot
# Install only the reusable Rocky base required to administer and provision a course lab.
# Course toolchains (Git, curl/wget, Python environments, Docker/Podman, Kubernetes,
# Terraform, Ansible, scanners, Ollama/LLM dependencies and IDEs) are installed later
# by the selected course provisioning manifest, not during Anaconda installation.
%packages --excludedocs --exclude-weakdeps
@core
openssh-server
sudo
%end
%post --log=/root/nextgen-kickstart.log
# Rocky Linux 10 Kickstart has no standalone `kdump --disable` command.
# Disable the service after package installation, if the unit exists.
if systemctl list-unit-files kdump.service --no-legend 2>/dev/null | grep -q '^kdump\.service'; then
    systemctl disable --now kdump.service >/dev/null 2>&1 || true
fi
# Keep only services needed for remote lab administration and network connectivity.
# Do not disable NetworkManager, sshd, systemd, or firewalld; firewall SSH access is configured above.
systemctl disable --now bluetooth.service 2>/dev/null || true
systemctl disable --now cups.service 2>/dev/null || true
systemctl disable --now avahi-daemon.service 2>/dev/null || true
id $InstallUser >/dev/null 2>&1 || useradd --create-home --groups wheel --shell /bin/bash $InstallUser
install -d -m 700 -o $InstallUser -g $InstallUser /home/$InstallUser/.ssh
cat > /home/$InstallUser/.ssh/authorized_keys <<'NEXTGEN_AUTHORIZED_KEY'
$publicKey
NEXTGEN_AUTHORIZED_KEY
chown $InstallUser`:$InstallUser /home/$InstallUser/.ssh/authorized_keys
chmod 600 /home/$InstallUser/.ssh/authorized_keys
restorecon -RF /home/$InstallUser/.ssh || true
printf '%s\n' '$InstallUser ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/$InstallUser
chmod 440 /etc/sudoers.d/$InstallUser
visudo -cf /etc/sudoers.d/$InstallUser
install -d -m 755 /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/00-nextgen-local-lab.conf <<'NEXTGEN_SSH_CONFIG'
PubkeyAuthentication yes
PasswordAuthentication no
PermitRootLogin no
NEXTGEN_SSH_CONFIG
sshd -t
systemctl enable --now sshd
%end
"@
    [IO.File]::WriteAllText($ksPath, $kickstart, [Text.UTF8Encoding]::new($false))
    Write-Log ("Course profile: " + $CourseName + "; VM name: " + $VmName + "; install profile: minimal base (openssh-server, sudo); installer DHCP activated; weak package dependencies excluded; legacy-BIOS MBR automatic LVM storage layout; CPU allocation: " + $CpuCount + "; RAM MB: " + $MemoryMB + "; kdump disabled; package docs excluded; VirtualBox default Linux paravirtualization + nested paging; default SATA host I/O cache")
    Write-Log ("Installer serial diagnostics will be written directly on Windows to: " + $serialLogPath)
    Write-Log "Kickstart generated: $((Get-FileHash -LiteralPath $ksPath -Algorithm SHA256).Hash)"

    if (Test-VBoxVmRegistered -Name $VmName) {
        throw ("VM name '" + $VmName + "' is already registered. Choose a new -VmName; existing VM and artifacts were left untouched.")
    }
    Write-Log ("VM name preflight passed: '" + $VmName + "' is not currently registered.")
    Invoke-VBox @('createvm','--name',$VmName,'--ostype','RedHat_64','--basefolder',$vmRoot,'--register') 'Create isolated test VM' | Out-Null
    Invoke-VBox @('modifyvm',$VmName,'--memory',[string]$MemoryMB,'--cpus',[string]$CpuCount,'--ioapic','on','--hwvirtex','on','--nestedpaging','on','--vtxvpid','on','--boot1','dvd','--boot2','disk','--boot3','none','--nic1','nat','--uart1','0x3F8','4','--uartmode1','file',$serialLogPath) 'Configure VM hardware, boot order and host-side serial diagnostics' | Out-Null
    Invoke-VBox @('createmedium','disk','--filename',$diskPath,'--size',[string]($DiskGB * 1024),'--format','VDI','--variant','Standard') 'Create dedicated virtual disk' | Out-Null
    Invoke-VBox @('storagectl',$VmName,'--name','SATA Controller','--add','sata','--controller','IntelAhci') 'Create SATA controller with VirtualBox default host I/O cache behavior (known-good v372 setting)' | Out-Null
    Invoke-VBox @('storageattach',$VmName,'--storagectl','SATA Controller','--port','0','--device','0','--type','hdd','--medium',$diskPath) 'Attach dedicated virtual disk' | Out-Null

    # VirtualBox requires non-empty unattended credentials even though the custom Kickstart
    # provisions the final SSH-key-only account. The Kickstart locks nextgen's password.
    $temporaryInstallPassword = New-TemporaryInstallPassword
    try {
        Invoke-VBox @('unattended','install',$VmName,('--iso=' + $bootIso),('--script-template=' + $ksPath),('--auxiliary-base-path=' + $auxPath),(('--locale=' + (($InstallLanguage -split '\.')[0])) ),('--time-zone=' + $TimeZone),('--hostname=' + (($VmName.ToLowerInvariant() -replace '[^a-z0-9-]','-') + '.local')),('--user=' + $InstallUser),('--password=' + $temporaryInstallPassword),'--extra-install-kernel-parameters=inst.ks=cdrom:/ks.cfg inst.text') 'Prepare VirtualBox unattended Rocky Linux installation' | Out-Null
    } finally {
        $temporaryInstallPassword = $null
    }
    $bootConfigs = Set-VBoxUnattendedBootConfig -VmDirectory $vmRoot -AuxiliaryBasePath $auxPath -KickstartPath $ksPath -Label 'Acceptance test'
    Write-Log ('Verified generated boot configuration: ' + ($bootConfigs -join '; '))
    $media = Set-VBoxUnattendedMediaOrder -VmName $VmName -IsoPath $bootIso -Label 'Acceptance test'
    Write-Log ("Verified installation media order: DVD0=" + $media.iso + "; DVD1=" + $media.viso)
    Invoke-VBox @('modifyvm',$VmName,('--natpf1=nextgen-ssh,tcp,127.0.0.1,' + $SshPort + ',,22')) 'Configure loopback-only SSH forwarding' | Out-Null

    $info = Invoke-VBox @('showvminfo',$VmName,'--machinereadable') 'Verify VM storage configuration'
    $machineInfo = $info -join "`n"
    if ($machineInfo -notmatch '(?i)storagecontrollername\d+="SATA Controller"') {
        throw 'Post-configuration inspection did not find the SATA controller. VM artifacts are preserved.'
    }

    # VirtualBox machine-readable output quotes and escapes storage paths.
    # Parse the SATA port-0/device-0 medium value and compare normalized paths
    # rather than searching the raw output for the unescaped path string.
    $attachedDisk = $null
    foreach ($line in $info) {
        if ($line -match '^"SATA Controller-0-0"="(.*)"$') {
            $attachedDisk = $Matches[1] -replace '\\\\','\' -replace '\\"','"'
            break
        }
    }
    if (-not $attachedDisk) {
        throw 'Post-configuration inspection did not report a disk at SATA Controller port 0/device 0. VM artifacts are preserved.'
    }
    try {
        $expectedDiskFull = [System.IO.Path]::GetFullPath($diskPath)
        $attachedDiskFull = [System.IO.Path]::GetFullPath($attachedDisk)
    } catch {
        throw 'Post-configuration inspection returned an invalid VDI path. VM artifacts are preserved.'
    }
    if (-not [string]::Equals($expectedDiskFull,$attachedDiskFull,[System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Post-configuration VDI mismatch. Expected '$expectedDiskFull'; attached '$attachedDiskFull'. VM artifacts are preserved."
    }

    Invoke-VBox @('startvm',$VmName,'--type','headless') 'Start unattended Rocky Linux installation' | Out-Null
    # The generated VISO GRUB config has default=0, a finite timeout, and the
    # verified inst.ks + inst.text arguments. Do not inject late keyboard events:
    # they can race the GRUB countdown/Anaconda startup and corrupt the handoff.
    # IMPORTANT: the auxiliary GRUB file may not be the menu actually used by
    # the imported Rocky ISO on this VirtualBox firmware path. Explicitly edit
    # the live GRUB Install entry and append the Anaconda arguments at boot.
    # This restores the active-menu handoff that was removed in the v342 test.
    Invoke-RockyBootMenuAutomation -VmName $VmName -VmRoot $vmRoot -Label 'Acceptance test live Kickstart handoff' -KernelLineOffset $grubKernelLineOffset

    $bootScreenshot = Join-Path $vmRoot ($VmName + '-boot-after-active-grub-handoff.png')
    try { Invoke-VBox @('controlvm',$VmName,'screenshotpng',$bootScreenshot) 'Capture installer after active GRUB handoff' | Out-Null } catch {}
    Write-Log ('Captured installer screen after active GRUB handoff: ' + $bootScreenshot)
    Write-Log "Installation booted. Waiting up to $TimeoutMinutes minutes for SSH on 127.0.0.1:$SshPort; periodic console checkpoints will be captured."

    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $checkpointSeconds = @(30,60,120,240,360)
    $capturedCheckpoints = @{}
    $bootStartedAt = Get-Date
    $sshArgs = @('-o','BatchMode=yes','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL','-o','ConnectTimeout=3','-p',[string]$SshPort,'-i',$keyPath,($InstallUser + '@127.0.0.1'),'cat /etc/rocky-release && test "$(systemctl is-active sshd)" = active && test -n "$(ip -4 route)" && sudo -n true')
    $guestVerified = $false
    $lastSshDetail = $null
    while ((Get-Date) -lt $deadline) {
        $elapsedSeconds = [int]((Get-Date) - $bootStartedAt).TotalSeconds
        foreach ($checkpoint in $checkpointSeconds) {
            if ($elapsedSeconds -ge $checkpoint -and -not $capturedCheckpoints.ContainsKey([string]$checkpoint)) {
                $checkpointPath = Join-Path $vmRoot ($VmName + "-boot-checkpoint-$checkpoint-sec.png")
                try {
                    Invoke-VBox @('controlvm',$VmName,'screenshotpng',$checkpointPath) "Capture $checkpoint-second boot checkpoint" | Out-Null
                    $capturedCheckpoints[[string]$checkpoint] = $true
                    Write-Log "Boot checkpoint captured at approximately $checkpoint seconds: $checkpointPath"
                } catch {
                    Write-Log "Could not capture $checkpoint-second checkpoint: $($_.Exception.Message)"
                }
            }
        }
        $sshResult = Invoke-OpenSshProcess -SshPath $ssh.Source -Arguments $sshArgs -Label 'Guest SSH readiness probe'
        if ($sshResult.ExitCode -eq 0 -and $sshResult.Text -match 'Rocky Linux release 10') {
            if ($sshResult.StdOut.Trim()) { Write-Log ($sshResult.StdOut.Trim()) }
            $guestVerified = $true
            break
        }
        # SSH startup is asynchronous during Anaconda installation and first boot.
        # A banner timeout/refusal is a retryable probe result, never a terminating
        # PowerShell native-command error. Keep waiting until the configured deadline.
        $lastSshDetail = $sshResult.Text
        if ($lastSshDetail -match '(?i)password|passphrase') { $lastSshDetail = '[SSH diagnostic output redacted]' }
        if ($sshResult.ExitCode -ne 0 -and $sshResult.ExitCode -ne 255) {
            Write-Log "SSH probe returned exit code $($sshResult.ExitCode); retrying until deadline."
        }
        $vmState = (Invoke-VBox @('showvminfo',$VmName,'--machinereadable') 'Check VM state' | Select-String '^VMState=')
        if ($vmState -notmatch '="running"') {
            Write-Log "VM is not currently running while waiting for SSH. It may be rebooting; continuing until timeout."
        }
        Start-Sleep -Seconds 2
    }
    if (-not $guestVerified) {
        $consolePath = Join-Path $vmRoot ($VmName + '-console-timeout.png')
        try { Invoke-VBox @('controlvm',$VmName,'screenshotpng',$consolePath) 'Capture VM console at SSH timeout' | Out-Null } catch {}
        $finalInfo = Invoke-VBox @('showvminfo',$VmName,'--machinereadable') 'Capture final VM state at SSH timeout'
        $finalState = ($finalInfo | Select-String '^VMState=' | Select-Object -First 1)
        Write-Log ("Final VM state: " + [string]$finalState)
        Write-Log ("Console screenshot, if supported: " + $consolePath)
        if ($lastSshDetail) { Write-Log ("Last SSH probe detail: " + $lastSshDetail) }
        throw "Rocky Linux guest SSH/health verification did not succeed within $TimeoutMinutes minutes. VM, disk, Kickstart, ISO, key, console screenshot and logs were preserved."
    }

    Write-Log 'PASS: Rocky Linux 10 release, SSH service, network route and passwordless sudo verified.'
    Write-Log "PASS: Test VM '$VmName' is ready for the next course-package/master-slave tests."
    Write-Host "`nACCEPTANCE RESULT: PASS"
    Write-Host "VM: $VmName"
    Write-Host "SSH: 127.0.0.1:$SshPort"
    Write-Host "Private key: $keyPath"
    Write-Host "Log: $LogPath"
}
catch {
    try { Write-Log ("FAIL: " + $_.Exception.Message) } catch {}
    Write-Host "`nACCEPTANCE RESULT: FAIL"
    Write-Host "Artifacts were not automatically deleted."
    Write-Host "Inspect VM: $VmName"
    Write-Host "Log: $LogPath"
    throw
}
