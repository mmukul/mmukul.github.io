# NextGen Local Lab Windows installer

## Student workflow

**Download → Install → Connect**

Students do not install the .NET SDK or run PowerShell commands. The Windows installer is self-contained and embeds the existing Local Lab runner.

## Maintainer build and staging

On the Windows build machine, install the .NET 8 SDK and run this single existing build script from the repository root:

```powershell
.\scripts\Build-LocalLabInstaller.ps1
```

The script:
- Publishes the existing `NextGen.LocalLab.Setup.csproj` as a self-contained Windows x64 single-file application.
- Verifies that the output exists, is a Windows executable, and is not unexpectedly small.
- Copies exactly one canonical installer to `downloads\NextGen-LocalLab-Setup.exe`.
- Prints its size and SHA-256 hash.

The SDK is required only on the maintainer's build machine, never on student computers.

## Publish and verify

Commit and publish the website repository, including:

`downloads/NextGen-LocalLab-Setup.exe`

The student portal download URL is:

`https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

After deployment, verify the URL returns HTTP 200, a non-HTML response, and a non-empty EXE. Then test the full Student Portal → Download → Run → Enter connection code → Device Connected flow.

## Compatibility and preservation

- Uses the existing embedded `deploy\local-lab-windows-runner\NextGen-LocalLabRunner.ps1`.
- Preserves the existing enrollment and runner authentication flow.
- Does not create, reset, or delete existing VMs, disks, SSH keys, or runner credentials.
- VirtualBox remains an underlying requirement for the existing VM architecture and is handled by the existing runner setup.
