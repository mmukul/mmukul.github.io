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

Restore the known v374 BIOS/MBR firmware baseline (do not configure UEFI).
Kickstart explicitly targets the single verified VirtualBox SATA port 0 disk
(`/dev/sda`) using `ignoredisk --only-use=sda`,
`autopart --type=lvm --drives=sda`, and an MBR bootloader directive.
Do not add `clearpart --all` or other disk-wipe directives; existing VM disk
contents must be preserved.
Both primary and auxiliary Kickstart files are validated before VM boot.
The auxiliary GRUB patch supports BIOS `linux` and UEFI `linuxefi` syntax;
this release configures BIOS.

Acceptance checks on a newly provisioned job-owned VDI:
1. VirtualBox reports BIOS firmware.
2. Exactly one VDI is attached at SATA port 0 and matches the job-owned path.
3. The normal-install GRUB entry includes `inst.ks=cdrom:/ks.cfg` and
   `inst.cmdline`.
4. Both Kickstart files contain explicit `/dev/sda` selection, LVM autopart and MBR directives.
5. Anaconda Installation Destination (option 5) recognizes the disk and
   displays no warning before installation proceeds.
6. Never delete, clear, or replace an existing VM, VDI, SSH key, or user artifact.
