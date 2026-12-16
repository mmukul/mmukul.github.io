# NextGen Local Lab — build and publish the installer

## Student workflow
Connect & Setup → download one `NextGen-LocalLab-Setup.exe` → double-click → sign in when the installer opens the Student Portal. Students do not download or run the PowerShell runner separately.

## Build and stage for the website (one command)
From the repository root on Windows with the .NET 8 SDK installed:

```powershell
.\deploy\Build-LocalLab-Installer.ps1
```

This builds the self-contained Windows x64 EXE into `deploy/downloads/`, validates its Windows executable signature, copies it into the website root `downloads/`, and verifies the SHA-256 hashes match.

Expected paths after a successful build:

```text
deploy/downloads/NextGen-LocalLab-Setup.exe   # build artifact
 downloads/NextGen-LocalLab-Setup.exe          # website-published repository file
```

## Publish to the live site
The script stages the file in the website repository. You must still commit and push the root `downloads/NextGen-LocalLab-Setup.exe` file (or let your normal deployment pipeline deploy it). GitHub Pages cannot serve a file that has not been committed/deployed.

Public URL:

`https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

After deployment, open that URL directly. Confirm it downloads an executable, not a 404/HTML page. The source archive does not include a prebuilt EXE.

## Retained operator folders
`deploy/local-lab-windows-runner/` and `deploy/vps-agent/` are retained for existing operator workflows. The student installer embeds its runner resources; students should not download the operator runner folder.
