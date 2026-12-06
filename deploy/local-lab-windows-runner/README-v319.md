# Local Lab Windows Runner — v319

## Current capability boundary
The runner supports Windows/VirtualBox preflight, runner enrollment/heartbeat, course-aware host resource checks, signed manifest validation, checksum-verified unattended ISO download, and persistent job-scoped VirtualBox VM creation/start with duplicate protection. This is a VM provisioning boundary, not a completed student lab.

Guest installation completion detection, first-boot bootstrap, guest IP/networking, SSH and secure credentials, course-specific Linux software installation, guest health checks, backend READY transition and complete Admin/Student Portal lifecycle integration remain pending acceptance.

## Required files
- `NextGen-LocalLabRunner-v319.ps1`: versioned Windows runner; distribution copy under `student-portal/downloads/` must remain byte-identical.
- `course-resource-profiles-v319.json`: course resource requirements used by the current provisioning path.
- `manifest-template-v319.json`: template only; placeholders are not deployable production values.

## Supabase secrets and deployment
Follow the single authoritative repository document `LOCAL-LAB-V319-MASTER-ROADMAP.md` for all milestones, required secrets, SQL/Edge Function deployment, validation, activation and rollback. Keep `LOCAL_LAB_INSTALLER_ENABLED=false` and `LOCAL_LAB_EXECUTOR_V1_READY=false` until every acceptance gate passes and explicit release approval is obtained.

Required server-side secrets: `LOCAL_LAB_MANIFEST_SIGNING_PRIVATE_KEY`, `LOCAL_LAB_INSTALL_MANIFEST_JSON`, `LOCAL_LAB_INSTALLER_ENABLED`, `LOCAL_LAB_EXECUTOR_V1_READY`. The manifest must contain a real HTTPS unattended Rocky Linux ISO URL and independently verified SHA-256. Never put private keys or secret manifests in frontend code, source control or student downloads.

Run `Deploy-LocalLab-v319.ps1` from the repository root for local checks. The helper does not apply SQL migrations, create secret values or enable executor flags. SQL migrations must be applied as SQL; deploy the Edge Function separately with the Supabase CLI. Do not paste TypeScript into the SQL Editor.

Existing user VirtualBox VMs and student data must never be modified or deleted. Vagrant remains optional.
