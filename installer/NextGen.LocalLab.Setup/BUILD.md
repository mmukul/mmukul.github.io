# NextGen Local Lab installer

Students use one workflow: **Download -> Open -> Enter connection code -> Connect**. Students do not install .NET or run PowerShell commands.

## Maintainer build

On a Windows build machine with the .NET 8 SDK, run from the repository root:

```powershell
.\scripts\Build-LocalLabInstaller.ps1
```

The script builds the existing WinForms project as a self-contained Windows x64 single-file application, validates the Windows executable signature and file size, and stages exactly one canonical file:

`downloads\NextGen-LocalLab-Setup.exe`

The .NET SDK is a maintainer-only build prerequisite. It is not required on student devices.

## Publish

Publish the repository including the generated EXE. The Student Portal expects:

`https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

After the site deployment, verify the URL returns HTTP 200 and downloads a non-empty Windows EXE (not an HTML error page). Then test the complete student enrollment and device connection flow.

The existing runner is embedded from `deploy\local-lab-windows-runner\NextGen-LocalLabRunner.ps1`. Preserve existing VMs, disks, SSH keys, runner credentials, and the working v374 configuration.
