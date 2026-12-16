# NextGen Local Lab Windows installer

## Student workflow

**Download → Install → Connect**

Students do not install the .NET SDK, run PowerShell commands, or configure developer tools.

## Maintainer build

Use the existing Windows installer project:

`installer/NextGen.LocalLab.Setup/NextGen.LocalLab.Setup.csproj`

Build a self-contained Windows x64 executable on the maintainer's Windows build machine with the .NET 8 SDK:

`dotnet publish .\installer\NextGen.LocalLab.Setup\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true`

Copy the generated `NextGen-LocalLab-Setup.exe` into the existing website folder:

`downloads/NextGen-LocalLab-Setup.exe`

Publish the website repository. Students download the EXE from:

`https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

The SDK is a maintainer/build-machine requirement only, never a student requirement.

## Compatibility

- Uses the existing embedded Local Lab runner.
- Preserves the existing enrollment and runner authentication flow.
- Does not create or reset existing VMs, disks, SSH keys, or runner credentials.
- VirtualBox remains an underlying requirement for the existing VM architecture and is handled by the existing runner setup.
