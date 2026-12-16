# NextGen Local Lab deployment — v392.43

## Student experience
Students use one Windows executable only: `NextGen-LocalLab-Setup.exe`. The Student Portal must not instruct students to open PowerShell/CMD, run a `.ps1`, create a VM manually, or install course tools through a separate shell command.

## Installer publication
- Build and test the genuine Windows executable from the internal runner source and its bundled dependencies.
- Publish it at a stable HTTPS URL ending in `.exe`.
- Configure `window.NEXTGEN_LOCAL_LAB_INSTALLER_URL` in the Student Portal deployment to that exact URL.
- Keep the download button disabled until the artifact exists and is verified. Never point it to a script or placeholder.
- The executable must redeem the one-time enrollment/repair authorization through `local-lab-runner`, preserve the existing device identity during repair, and claim only the approved setup job.

## Internal implementation files
- `local-lab-windows-runner/NextGen-LocalLabRunner.ps1` is internal build/source material only. It is not a student deliverable and must be bundled into the executable.
- `course-resource-profiles.json` contains course VM resource profiles.
- `manifest-template.json` contains the install manifest template.
- `NextGen-LocalLab-ClusterSetup.sh` is an internal guest provisioning helper bundled/used by the installer as appropriate.

## Backend lifecycle
The Admin Portal creates/reuses an approved Local Lab request and its setup job automatically. The setup job remains an internal queue record; administrators do not manually create jobs. Apply `database/20261215_local_lab_workflow_v392_42.sql` before deploying Edge Functions that use `ensure_local_lab_setup_job_v452`.

## Release acceptance
Do not call the release production-ready until the signed executable is built, its hash/signature is verified, and a Windows acceptance test confirms registration/repair, VirtualBox SATA/ISO attachment, BIOS boot, unattended Rocky Linux installation, and final portal status. Preserve the confirmed v374 BIOS/MBR plus automatic LVM installation baseline and existing VM disks/SSH keys.
