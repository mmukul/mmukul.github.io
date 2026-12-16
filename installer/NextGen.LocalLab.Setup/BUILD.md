# NextGen Local Lab single-file Windows installer source

This project builds a self-contained Windows x64 GUI executable. The PowerShell runner is embedded as an assembly resource and is extracted internally to `%LOCALAPPDATA%\NextGen\LocalLabRunner`; students do not download or launch a `.ps1` file or type PowerShell commands.

## Build on Windows

Install the .NET 8 SDK, open PowerShell in this directory, then run:

```powershell
dotnet publish .\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true
```

Output: `bin\Release\net8.0-windows\win-x64\publish\NextGen-LocalLab-Setup.exe`

The installer passes the one-time enrollment code and the user's explicit VirtualBox-install consent through child-process environment variables rather than command-line arguments. If VirtualBox is missing and consent was not granted, the runner stops before VM provisioning. The project uses only the public Supabase URL and publishable key copied from `student-portal/js/supabase-config.js`. Never embed a service-role/secret key. Review the runner and confirm backend enrollment/redeem compatibility before publishing. Sign the EXE before distributing it.

## Portal download location

Publish the signed executable as `downloads/NextGen-LocalLab-Setup.exe` at the website root. The Student Portal checks this same-origin HTTPS path with a HEAD request before starting the download. A missing file or HTML error page is reported inline rather than pretending the download started.

## Validation limits

This source project was prepared in a non-Windows environment without the .NET SDK, PowerShell, or VirtualBox. It has not been compiled or runtime-tested here. Build and test on a Windows 10/11 x64 machine before release.
