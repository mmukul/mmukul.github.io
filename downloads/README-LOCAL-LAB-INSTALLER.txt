NextGen Local Lab Windows EXE

Students: Download -> Open -> Enter connection code -> Connect.
Students do not need the .NET SDK or PowerShell commands.

Maintainer build (Windows machine with .NET 8 SDK):
  .\scripts\Build-LocalLabInstaller.ps1

The script builds and validates the self-contained Windows x64 EXE, then stages the single canonical file at:
  downloads\NextGen-LocalLab-Setup.exe

Publish the website repository. Public URL:
  https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe

The SDK is a maintainer build prerequisite only. Windows may request administrator approval when approved lab setup needs VirtualBox.
