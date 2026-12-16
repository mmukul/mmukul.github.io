# Local Lab deployment

## Student setup (PowerShell-only)

The student workflow uses one self-contained PowerShell file. No .NET SDK, C# compilation, EXE, or GitHub Actions build workflow is required.

- Source/deployment file: `downloads/NextGen-LocalLab-Setup.ps1`
- Staging copy: `deploy/downloads/NextGen-LocalLab-Setup.ps1`
- Public URL: `https://nextgendevsecops.in/downloads/NextGen-LocalLab-Setup.ps1`

Publish the repository-root `downloads/` folder with the website. The student downloads the PS1, right-clicks it, and selects **Run with PowerShell**. It opens the Student Portal for sign-in, sends the short-lived authorization to the local setup process, and starts the existing runner.

## Existing components retained

- `deploy/local-lab-windows-runner/NextGen-LocalLabRunner.ps1` – existing provisioning and device runner.
- `deploy/local-lab-windows-runner/course-resource-profiles.json` – existing course sizing profiles.
- `deploy/vps-agent/` – retained VPS agent deployment assets.
- `deploy/database/` – retained database migration.
- `supabase/functions/local-lab-runner/` – existing enrollment, repair, and runner API.

The student setup embeds the runner and course profiles into the single PS1 file, then extracts them into `%LOCALAPPDATA%\NextGen\LocalLabRunner`. The Supabase lifecycle and provisioning logic are not replaced.

## Diagnostics

Runner log: `%LOCALAPPDATA%\NextGen\LocalLabRunner\runner-execution.log`

Windows execution policy may prevent direct script execution. The student should use the file context menu **Run with PowerShell**. Do not ask students to copy enrollment codes or run manual VM commands.

## Legacy installer source

`installer/NextGen.LocalLab.Setup/` is retained for historical reference only. It is not used by the student setup. The former EXE build and publish scripts are deprecated.
