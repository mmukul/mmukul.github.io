# NextGen Local Lab Windows installer

## Student experience

1. Download `NextGen-LocalLab-Setup.exe` from the Student Portal.
2. Open the EXE.
3. Enter the one-time connection code and click **Connect**.

Students do not install .NET, run PowerShell commands, or configure the environment. The EXE is self-contained and includes the Local Lab runner. Windows may display its standard administrator approval prompt if an approved lab requires VirtualBox installation.

## Developer build and publish

A developer builds the EXE once on a Windows build machine with the .NET 8 SDK installed. From the repository root, run:

```powershell
.\\scripts\\Build-LocalLabInstaller.ps1
```

The script builds the self-contained x64 EXE and copies it automatically to:

```text
downloads\\NextGen-LocalLab-Setup.exe
```

Commit and publish that EXE with the website. The public URL is:

`https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

The SDK is a developer/build-machine requirement only, never a student requirement.

## Security and compatibility

- The installer embeds the existing runner source as a resource.
- The enrollment code is passed to the runner through an environment variable, not a command-line argument.
- The installer uses only the public Supabase URL and publishable key. Never embed a service-role key.
- VirtualBox is installed only when an approved, signed lab job requires it. Windows retains its normal elevation/administrator approval prompt.
- Preserve the existing runner, v374 VM baseline, and student VM artifacts.
- Sign the EXE before public distribution.

## Validation status

Source changes are prepared. This environment cannot compile or execute a Windows EXE; perform the developer build and Windows acceptance test before release.
