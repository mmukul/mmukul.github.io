# NextGen Local Lab Windows installer

## Student workflow

Download → Install → Connect. Students do not install .NET, use PowerShell, or configure developer tools.

## Build the installer (maintainer only)

The installer is a self-contained Windows x64 executable with the existing runner embedded.

1. Push this source to the GitHub repository.
2. Open **Actions**.
3. Run **Build NextGen Local Lab Windows Installer** using **Run workflow**.
4. Download the `NextGen-LocalLab-Setup-win-x64` artifact.
5. Put the generated `NextGen-LocalLab-Setup.exe` in the website repository's `downloads/` folder and publish the website.

Public URL:
`https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

The build runs on a hosted Windows machine. No SDK installation is needed on the maintainer's PC or any student's PC.

## Preserved behaviour

- Existing embedded PowerShell runner is used.
- Existing enrollment code and runner authentication flow are retained.
- Installer is self-contained; no .NET runtime download is needed on student computers.
- VirtualBox remains an underlying VM prerequisite and is handled by the existing runner workflow.
- Do not replace or reset existing VMs, disks, SSH keys, or runner credentials.
