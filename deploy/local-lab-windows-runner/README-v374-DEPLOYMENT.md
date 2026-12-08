# NextGen Local Lab deployment files — v374 alignment

## Windows runner
- `NextGen-LocalLabRunner-v340.ps1` is the signed-manifest production runner. It performs host preflight, claims authorized jobs, provisions a job-scoped VM, installs approved guest packages, and reports verification.
- `course-resource-profiles-v321.json` is a runtime dependency used by the runner; keep it beside the runner.
- Production VM names remain job-scoped (`NextGen-LocalLab-<job-id-prefix>`) to prevent collisions between students or concurrent assignments. Do not replace this with a shared course-only production VM name.

## Unattended acceptance test
- `Test-NextGen-Rocky103-Unattended-v340.ps1` is the v374-confirmed acceptance test.
- Its default VM name is course-specific (`NextGen-<Course>`), without Rocky/release/test suffixes. It refuses to overwrite an existing VM. Supply `-VmName` to use a unique test name when a course VM already exists.
- The script retains the confirmed BIOS/MBR/LVM storage configuration and v374 serial diagnostics.

## Student downloads
The Student Portal links to versioned downloads under `student-portal/downloads/`. Keep the runner, course profile, cluster setup script, and package manifest together. The cluster setup script expects `manifest-template-v374.json` beside it.

## Safety
No existing VM, virtual disk, SSH key, runner registration, or student data should be deleted or overwritten. Validate on a dedicated test machine before production rollout.
