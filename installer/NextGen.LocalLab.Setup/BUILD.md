# NextGen Local Lab single-file Windows installer

The installer is a self-contained Windows x64 executable. The v392.34 PowerShell runner and course resource profile catalog are embedded from `Resources/`; the installer extracts them internally into its protected per-user working directory. Students download and run only `NextGen-LocalLab-Setup.exe`.

## Build

Install the .NET 8 SDK on Windows. From the repository root run:

```powershell
.\deploy\Build-LocalLab-Installer.ps1
```

The EXE is generated at `deploy/downloads/NextGen-LocalLab-Setup.exe`.

## Publish

Run ` .\deploy\Publish-LocalLab-Installer.ps1` from the repository root. It copies the EXE to website-root `downloads/NextGen-LocalLab-Setup.exe`. Deploy the website root and verify the public URL.

Never embed a Supabase service-role key. Sign the executable before distributing it.

## Validation boundary

A source ZIP is not a compiled installer. Compile and test on Windows 10/11 x64, including authenticated browser handoff, enrollment/repair, runner startup, and VirtualBox provisioning before release.
