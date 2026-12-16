# NextGen Local Lab — simple build and deployment

## Student workflow
Connect & Setup → download one `NextGen-LocalLab-Setup.exe` → double-click → sign in when the installer opens the Student Portal. No separate runner download, manual PowerShell, or VM creation.

## Folder layout

```text
installer/NextGen.LocalLab.Setup/
  Program.cs
  NextGen.LocalLab.Setup.csproj
  Resources/
    NextGen-LocalLabRunner.ps1
    course-resource-profiles.json
deploy/
  Build-LocalLab-Installer.ps1
  Publish-LocalLab-Installer.ps1
  downloads/                 # generated EXE goes here
downloads/                   # website-root published EXE goes here
```

The runner and its course profile catalog are installer build resources. They are embedded in the single EXE; students do not download them separately. There is no duplicate runner under `deploy/`.

## Build on Windows
Install the .NET 8 SDK. From the repository root run:

```powershell
.\deploy\Build-LocalLab-Installer.ps1
```

Output: `deploy/downloads/NextGen-LocalLab-Setup.exe`.

## Publish with the website
Run:

```powershell
.\deploy\Publish-LocalLab-Installer.ps1
```

This copies the executable to website-root `downloads/NextGen-LocalLab-Setup.exe`. Commit and deploy the website. Verify directly:

`https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

Confirm the URL downloads a Windows executable (not an HTML 404 page), and compare the SHA-256 with the build output.

**Build status:** this source archive does not contain a compiled EXE. Build on Windows with the .NET 8 SDK before publishing.
