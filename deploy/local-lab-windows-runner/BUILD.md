# NextGen Local Lab Windows installer build

The self-contained Windows x64 GUI installer embeds `NextGen-LocalLabRunner.ps1`.
Student workflow remains Download -> Install -> Connect. Students do not need
the .NET SDK or PowerShell commands.

## Build

Build on Windows with .NET 8 SDK:

```powershell
dotnet publish .\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o .
```

Output: `NextGen-LocalLab-Setup.exe`. Test on Windows before publishing. Never
embed a Supabase service-role key.

## Rocky Linux 10.3 Installation Destination (Option 5)

The generated Kickstart uses the known-supported storage directive:

```kickstart
autopart --type=lvm
```

Do not use `autopart --drives=sda` or a hard-coded `ignoredisk --only-use=sda`.
The host runner verifies the one job-owned VDI is attached at SATA Controller
port 0 and matches the expected VDI path. The guest `%pre` loads standard
VirtualBox AHCI/SATA and SCSI disk drivers (`libata`, `scsi_mod`, `sd_mod`,
`ahci`), waits for udev, inventories `/proc/partitions`, `lsblk`, and
`/sys/block`, then requires exactly one non-removable fixed disk before
Anaconda configures storage. It records the actual detected device in
`/tmp/nextgen-storage-pre.log`. `autopart` then selects the single visible
installation disk. No `clearpart` or disk-wipe directive is used.

Before each unattended preparation, the runner removes only stale VirtualBox-generated auxiliary media artifacts (`unattended-aux` and its `.viso`, `.iso`, and `.nvram` companions). This prevents a VISO from an earlier attempt from booting an obsolete Kickstart that still contains unsupported options. The job VDI, VM registration, SSH keys, enrollment identity, and primary Rocky ISO are not removed.

The runner validates the primary and auxiliary Kickstart files and their
SHA-256 equality before VM boot. It also checks the VDI attachment before
and after VirtualBox unattended preparation. Existing VM, VDI, SSH keys,
and user artifacts must be preserved.

## Optical media

The runner independently reads the bootable Rocky ISO and auxiliary VISO
attachment entries and verifies that the Rocky ISO precedes the VISO.

## Enrollment

Keep the previous working `Invoke-RestMethod` enrollment contract, request
headers, JSON payload, timeout, and credential-save sequence. The GUI passes
`-ResetRegistration` for a fresh one-time code while preserving device ID.

## Runtime acceptance required

Static checks do not replace Windows/VirtualBox/Anaconda runtime tests.
Verify download, enrollment, single VDI detection, successful Option 5,
Rocky install/reboot, guest SSH, and portal Lab Ready status. A VM running
state alone is not sufficient.


### Option 5 / Kickstart storage argument guard

The runner normalizes generated Kickstart files before VirtualBox unattended
installation to exactly `autopart --type=lvm`. It rejects `ignoredisk`,
`clearpart`, and any `autopart --drives=...` directive. Rebuild the self-contained
Windows EXE after updating the runner; an already-built EXE still contains its
previous embedded PowerShell source. Check the runner log for
`ROCKY_KICKSTART_STORAGE_DIRECTIVE_NORMALIZED` during the next attempt.
