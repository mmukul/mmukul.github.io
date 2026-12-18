NextGen Local Lab Windows installer publishing

The Student Portal downloads the installer directly from:
  /deploy/local-lab-windows-runner/NextGen-LocalLab-Setup.exe

The installer source and runner remain together in this existing tracked folder. Do not create or depend on separate downloads/, scripts/, or installer/ folders; those are excluded from this repository workflow.

Maintainer-only build (Windows machine with .NET 8 SDK), run from this folder:

  dotnet publish .\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o .

The resulting executable must be tested on Windows, then committed and published at:
  deploy/local-lab-windows-runner/NextGen-LocalLab-Setup.exe

Students only download, install, and connect using the one-time code. They do not need the .NET SDK, PowerShell commands, or manual environment setup.


Release alignment: This corrected v393 package includes the compact connection modal, direct installer URL, and installer source relocated into this existing deploy folder. The previously supplied v393 archive was superseded; use this UPDATED archive instead.


Student download contract (v393.3): publish NextGen-LocalLab-Start.cmd and NextGen-LocalLab-Setup.ps1 in this same deploy/local-lab-windows-runner/ folder. The portal downloads the CMD bootstrap; it downloads the setup PowerShell file and maintained runner into %LOCALAPPDATA% and starts the existing enrollment workflow. Do not use repository folders named downloads/, scripts/, or installer/.
