# NextGen Local Lab single-file Windows installer source

This project builds a self-contained Windows x64 GUI executable. The PowerShell runner is embedded as an assembly resource and is extracted internally to `%LOCALAPPDATA%\NextGen\LocalLabRunner`; students do not download or launch a `.ps1` file or type PowerShell commands.

## Build on Windows

Install the .NET 8 SDK, open PowerShell in this directory, then run:

```powershell
dotnet publish .\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true
```

Output: `bin\Release\net8.0-windows\win-x64\publish\NextGen-LocalLab-Setup.exe`

The installer passes the one-time enrollment code through a child-process environment variable rather than a command-line argument. The project uses only the public Supabase URL and publishable key copied from `student-portal/js/supabase-config.js`. Never embed a service-role/secret key. Review the runner and confirm backend enrollment/redeem compatibility before publishing. Sign the EXE before distributing it.

## Portal download location

Publish the signed executable as `downloads/NextGen-LocalLab-Setup.exe` at the website root. The Student Portal checks this same-origin HTTPS path with a HEAD request before starting the download. A missing file or HTML error page is reported inline rather than pretending the download started.

## Validation limits

This source project was prepared in a non-Windows environment without the .NET SDK, PowerShell, or VirtualBox. It has not been compiled or runtime-tested here. Build and test on a Windows 10/11 x64 machine before release.


## Source correction v392.34

The installer passes the VirtualBox installation approval from the initial prompt into `RunRunner` as an explicit Boolean parameter. The child process receives it through `NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED`; the prompt object is not referenced from the asynchronous runner method. The embedded runner is the canonical `deploy/local-lab-windows-runner/NextGen-LocalLabRunner.ps1` file and must report `v392.34`.

No Student Portal or Admin Portal layout changes are included in this correction. The existing portal design and workflow are intentionally frozen.


## Automatic browser authorization
The installer starts a loopback-only listener bound to 127.0.0.1 and opens the authenticated Student Portal with a random 256-bit nonce. The portal obtains the existing short-lived enrollment credential through the authenticated Edge Function and posts it to the loopback listener. The credential is never displayed or copied by the student. Publish the compiled EXE at `/downloads/NextGen-LocalLab-Setup.exe` on `https://nextgendevsecops.in` before enabling student downloads.
