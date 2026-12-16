# NextGen Local Lab installer build and publishing

## One-command workflow (Windows x64)

From the repository root, run:

```powershell
.\deploy\Build-LocalLab-Installer.ps1
```

The script:
1. Checks the installer project and embedded runner/profile resources.
2. Restores and publishes the self-contained .NET 8 Windows x64 application.
3. Validates that `deploy/downloads/NextGen-LocalLab-Setup.exe` exists and has a Windows executable signature.
4. Copies the same executable to the website-root `downloads/NextGen-LocalLab-Setup.exe`.
5. Verifies both copies have identical SHA-256 hashes.

## Required paths

- Build artifact: `deploy/downloads/NextGen-LocalLab-Setup.exe`
- Website artifact: `downloads/NextGen-LocalLab-Setup.exe`
- Public URL: `https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.exe`

Keep these two `downloads/` locations. The first is the requested deployment-package artifact; the second is the static website path used by the Student Portal.

## Existing deployment folders

Do not remove or rename:
- `deploy/local-lab-windows-runner/`
- `deploy/vps-agent/`

The runner source in `deploy/local-lab-windows-runner/` remains available for maintenance/deployment. The installer embeds its own runner and course profile resources from:
`installer/NextGen.LocalLab.Setup/Resources/`

## Publish the website

The script prepares the website-root file locally. It does not authenticate to GitHub or deploy the website remotely. Commit and push the repository-root `downloads/NextGen-LocalLab-Setup.exe` along with the website changes using your normal deployment process.

After deployment, verify:
- The URL above returns HTTP 200.
- The response downloads a non-empty `.exe`.
- The downloaded file's SHA-256 matches the locally built artifact.

No placeholder EXE is generated. If the .NET 8 SDK is missing or compilation fails, the build script stops with an error.


## Automatic Windows build (recommended)

A GitHub Actions workflow is included at `.github/workflows/build-local-lab-installer.yml`. Push changes to the installer source, or open **Actions → Build and publish Local Lab installer → Run workflow**. It builds the Windows x64 EXE on a Windows runner, validates the PE signature and SHA-256, then commits both copies to `deploy/downloads/` and website-root `downloads/`. Ensure the repository default branch is the branch selected when running the workflow and that Actions is permitted to write repository contents.


## Important: workflow file validity

The GitHub Actions workflow must begin with `name:` as its first non-empty line. Do not add a leading backslash or Markdown code fence. The build script must begin with its PowerShell comment (`# Build...`), not a standalone backslash. The workflow is stored at `.github/workflows/build-local-lab-installer.yml` relative to the Git repository root.

After a successful run, download the `NextGen-LocalLab-Setup-win-x64` artifact from the Actions run if needed. The workflow also commits the generated EXE copies to `deploy/downloads/` and repository-root `downloads/`. Confirm the Pages deployment publishes repository-root `downloads/` before testing the public URL.
