# NextGen Local Lab - Windows setup

Student download: `https://nextgendevsecops.in/deploy/local-lab-windows-runner/NextGen-LocalLab-Setup.ps1`

The Student Portal downloads this single PowerShell entry point. On Windows 10/11, the student right-clicks the downloaded file and selects **Run with PowerShell**, then enters the one-time connection code from the portal.

The setup script uses Windows PowerShell 5.1 and built-in BITS/Invoke-WebRequest to retrieve the current runner and course resource profile into `%LOCALAPPDATA%\NextGen\LocalLabRunner`. It then starts the existing signed-manifest provisioning workflow.

The runner verifies or installs Oracle VirtualBox, downloads and verifies the approved Rocky Linux ISO, provisions the assigned course VM, performs guest/SSH/health checks, and reports completion to the Student Portal. VirtualBox driver installation may show Windows UAC and may require a restart.

Existing VMs, virtual disks, SSH keys, and runner credentials are preserved. The setup does not automatically delete or reset existing lab resources.

## Deployment

Publish the repository contents with the complete `deploy/local-lab-windows-runner/` directory. Keep these files together:

- `NextGen-LocalLab-Setup.ps1`
- `NextGen-LocalLabRunner.ps1`
- `course-resource-profiles.json`
- Existing supporting deployment files

No C# installer, EXE, .NET runtime, Vagrant, `installer/`, `downloads/`, or `scripts/` folder is used by this workflow.

## Rocky Linux 10.3 Kickstart disk targeting correction (v392.44)

The runner attaches the dedicated per-job VDI to VirtualBox SATA controller port 0.
The generated Kickstart now explicitly limits Anaconda storage discovery to `sda`
using `ignoredisk --only-use=sda` before `autopart --type=lvm`. No `clearpart`
command is added, so this correction does not explicitly erase existing partitions
on a resumed VM. The existing VM/VDI must still be preserved during deployment.

This is a source-level correction. Validate on the target Windows host with Rocky
Linux 10.3; this build environment cannot execute VirtualBox, Anaconda, or Windows
PowerShell.
