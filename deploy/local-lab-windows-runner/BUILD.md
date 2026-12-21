# NextGen Local Lab Windows installer build

This self-contained Windows x64 GUI installer embeds `NextGen-LocalLabRunner.ps1`. Students only download, install and connect; they do not need the .NET SDK or PowerShell commands.

## Maintainer build (Windows with .NET 8 SDK)

Run from this directory:

```powershell
dotnet publish .\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o .
```

The output is `NextGen-LocalLab-Setup.exe` in this same existing tracked directory. Review and test the executable on Windows before publishing. Never embed a Supabase service-role key.


## Registration regression check

The GUI installer must pass `-ResetRegistration` to the embedded runner after the
student enters a new one-time connection code. This bypasses an older cached runner
token while retaining the existing device ID, VM, disks, and SSH keys. The runner
saves a replacement token only after successful backend redemption.

Before publishing a rebuilt EXE, test both:
1. First-time connection on a clean Windows profile.
2. Reconnection on a profile that already has `runner-token.dpapi` and
   `device-id.txt`; enter a newly generated portal code and verify the backend
   accepts redemption and the device reconnects without creating a duplicate.


## Rocky Linux 10.3 storage destination regression fix

Restore the uploaded backup's UEFI firmware setting; do not switch this VM to BIOS/MBR.
Kickstart explicitly targets the single verified VirtualBox SATA port 0 disk
(`/dev/sda`) using `ignoredisk --only-use=sda`,
`autopart --type=lvm --drives=sda`, and the default UEFI-compatible bootloader directive (`bootloader --timeout=1`).
Do not add `clearpart --all` or other disk-wipe directives; existing VM disk
contents must be preserved.
Both primary and auxiliary Kickstart files are validated before VM boot.
The auxiliary GRUB patch supports BIOS `linux` and UEFI `linuxefi` syntax;
this release configures UEFI.

Acceptance checks on a newly provisioned job-owned VDI:
1. VirtualBox reports EFI/UEFI firmware.
2. Exactly one VDI is attached at SATA port 0 and matches the job-owned path.
3. The normal-install GRUB entry includes `inst.ks=cdrom:/ks.cfg` and
   `inst.cmdline`.
4. Both Kickstart files contain explicit `/dev/sda` selection, LVM autopart and UEFI-compatible bootloader directive.
5. Anaconda Installation Destination (option 5) recognizes the disk and
   displays no warning before installation proceeds.
6. Never delete, clear, or replace an existing VM, VDI, SSH key, or user artifact.


## Black VirtualBox console / optical boot ordering fix

VirtualBox unattended can attach its auxiliary `.viso` before the bootable
Rocky ISO. With `boot1=dvd`, this can select the non-bootable auxiliary
media and leave a black console. Before starting the VM, the runner checks the
attached optical media and, when both are on the same SATA controller, moves
the bootable Rocky ISO to the lower optical port while preserving the VISO in
the next port. A temporary free port is required for the safe three-step move.
The runner refuses to start if the bootable ISO cannot be verified. The
job-owned VDI at SATA port 0 is never moved or modified.

Validate on VirtualBox 7.2:
1. Runner log records `OPTICAL_BOOT_ORDER_VERIFIED` when an auxiliary VISO
   is attached on a higher optical port.
2. `showvminfo --machinereadable` confirms the Rocky ISO precedes the VISO.
3. UEFI boots the Rocky ISO and Anaconda becomes visible.
4. Guest SSH health checks pass before the portal reports Lab Ready.


## Enrollment regression rollback

The experimental custom HttpClient enrollment transport has been removed.
Enrollment redemption is restored to the previously supplied working
Invoke-RestMethod implementation from `website-v319-backup.zip`, preserving
the existing request URL, `apikey` header, JSON body, 45-second timeout,
backend response contract, and credential-save sequence. Do not change the
redemption transport or backend RPC contract without reproducing the failure
against the known-good baseline first.


## End-to-end release validation

Static source checks cover the launcher download path, setup hand-off, runner
parameters, enrollment request/response contract, token persistence, heartbeat
and claim calls, VM provisioning, guest SSH verification, and portal status
updates. Runtime acceptance must still be completed on Windows 10/11 with
VirtualBox 7.2 and the deployed Supabase Edge Function. Do not mark a device
ready based only on VirtualBox VMState=running; require guest SSH and the
runner's provisioning health checks to pass.


## Student Portal download artifact contract

The Student Portal downloads `NextGen-LocalLab-Setup.exe` directly from this
folder. The legacy CMD/PowerShell bootstrap must not be used as the portal
student download. Build and publish the self-contained EXE from this project
before deploying the portal update. The portal checks the downloaded file's
MZ/PE executable signatures and reports a clear missing-artifact error.


## Rocky Linux 10.3 Kickstart compatibility regression fix

The `autopart --type=lvm --drives=sda` directive is not accepted by the
Rocky Linux 10.3 Anaconda Kickstart parser. This caused the installer error
`unrecognized arguments: --drives=sda` before Installation Destination.
Restore the known-working v319 storage syntax: `autopart --type=lvm` only.
The runner's host-side `Assert-LocalLabSingleInstallationDisk` check remains
mandatory and verifies exactly one job-owned VDI is attached before the guest
boots. This preserves safe single-disk selection without unsupported
Kickstart arguments. `ignoredisk`, `clearpart`, and `%include` remain absent.
Both primary and VirtualBox auxiliary Kickstart files are still generated,
validated, and SHA-256 compared before VM boot.


## Rocky Linux 10.3 Installation Destination (Option 5) disk-selection fix

The runner verifies the single job-owned VDI at VirtualBox SATA Controller
port 0 before and after unattended Kickstart preparation. In the Rocky Linux
guest this controller/port is expected to be `/dev/sda`. The generated Kickstart
explicitly selects it with `ignoredisk --only-use=sda`, followed by the
Rocky/Anaconda-supported `autopart --type=lvm`. Do not use
`autopart --drives=sda`: Rocky Linux 10.3 rejects that argument. Do not add
`clearpart`; existing VM/disk preservation remains in force. Both primary and
auxiliary Kickstart files are validated for the exact storage directives and
SHA-256 equality before boot. The runner logs
`KICKSTART_TARGET_DISK_VERIFIED` only after confirming the VDI is still
attached after VirtualBox unattended preparation.
