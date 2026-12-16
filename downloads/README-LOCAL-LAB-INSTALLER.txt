NextGen Local Lab Windows EXE

Students: Download -> Open -> Enter connection code -> Connect.
No .NET SDK, PowerShell commands, or manual environment configuration are required for students.

Developer build (Windows build machine with .NET 8 SDK):
  .\\scripts\\Build-LocalLabInstaller.ps1

The script builds the self-contained EXE and stages it at:
  downloads\\NextGen-LocalLab-Setup.exe

Publish that file with the website. Public URL:
  https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe

Windows may ask for administrator approval if an approved lab job needs VirtualBox. The SDK is required only on the developer build machine, not on student computers.
