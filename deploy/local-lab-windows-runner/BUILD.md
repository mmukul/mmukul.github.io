# NextGen Local Lab Windows installer build

The self-contained Windows x64 GUI installer embeds `NextGen-LocalLabRunner.ps1`.
The student workflow remains Download -> Install -> Connect; students do not
need the .NET SDK or PowerShell commands.

## Maintainer build

Build on Windows with the .NET 8 SDK from this directory:

```powershell
dotnet publish .\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o .
```

The output is `NextGen-LocalLab-Setup.exe` in this directory. Test the EXE on
Windows before publishing it. Never embed a Supabase service-role key.

## Enrollment compatibility

The GUI passes `-ResetRegistration` when the student enters a new one-time
connection code. The runner retains the device ID and only saves a replacement
runner token after successful backend redemption. Preserve the existing
`Invoke-RestMethod` enrollment request contract, URL, headers, JSON payload,
45-second timeout and response handling unless a reproduced backend regression
requires a change.

Before publishing a rebuilt EXE, test first-time enrollment and reconnection
on a Windows profile that already contains `runner-token.dpapi` and
`device-id.txt`.

## Rocky Linux 10.3 storage / Installation Destination (Option 5)

The current Kickstart intentionally uses the previously working and supported
Anaconda storage directive:

```kickstart
autopart --type=lvm
```

Do not add `autopart --drives=sda` (Rocky Linux 10.3 rejects it), a hard-coded
`ignoredisk --only-use=sda` filter (the installer reported no usable disks
with that filter), or destructive `clearpart` directives.

Disk targeting is enforced on the Windows host instead:
- Exactly one attached VDI is required.
- The VDI path must match the job-owned disk path.
- The VDI must be attached at `SATA Controller` port 0.
- The same checks run before and after VirtualBox unattended preparation.
- Existing VM, VDI, SSH key and user artifacts are preserved.

A Kickstart `%pre` check waits for udev, logs `lsblk` output to
`/tmp/nextgen-storage-pre.log`, and requires exactly one visible guest disk.
It records the actual guest device name and stops with a clear diagnostic if
the disk is missing or more than one disk is visible. Since the VM exposes
only the one verified job-owned VDI as a writable disk, `autopart` selects it
without guessing the Linux device name.

The primary and VirtualBox auxiliary Kickstart files must match by SHA-256
before the VM starts. The generated Kickstart must not contain `ignoredisk`,
`--drives`, `%include`, or `clearpart`.

## VirtualBox optical boot order

VirtualBox unattended can attach an auxiliary `.viso` before the bootable
Rocky ISO. The runner independently reads the Rocky ISO and VISO attachment
entries, reorders them safely when needed, and verifies that the bootable ISO
precedes the auxiliary VISO. The SATA port 0 VDI is not moved or modified.

## Runtime acceptance required

Static source checks do not replace Windows/VirtualBox/Anaconda runtime tests.
Before release, verify:
1. The self-contained EXE downloads and launches.
2. One-time enrollment succeeds and reconnect works.
3. Exactly one job-owned VDI is attached at SATA port 0.
4. The Rocky ISO boots and Kickstart `%pre` logs exactly one guest disk.
5. Anaconda Installation Destination (option 5) is complete without a warning.
6. Rocky Linux finishes installation and reboots from the VDI.
7. Guest SSH and course health checks pass before the portal reports Lab Ready.

Do not report a VM as ready solely because VirtualBox says `VMState=running`.
