# Local Lab Windows Runner — v320

## Current capability boundary
The runner supports Windows/VirtualBox preflight, runner enrollment/heartbeat, course-aware host resource checks, signed manifest validation, checksum-verified Rocky Linux ISO download, per-job local Kickstart generation, VirtualBox unattended-install preparation, and persistent job-scoped VM creation/start with duplicate protection. Kickstart is generated on the student Windows host and passed to VirtualBox; no `labs.nextgendevsecops.in` host or manually uploaded `ks.cfg` is required.

Guest installation completion detection, SSH connectivity/credential acceptance, course-specific Linux software installation, guest health checks, backend READY transition and complete Admin/Student Portal lifecycle integration remain pending acceptance. The current runner generates an Ed25519 key pair for the guest bootstrap and inserts the public key into the Kickstart file; full post-install SSH validation is not yet implemented.

## Required files
- `NextGen-LocalLabRunner-v320.ps1`: versioned Windows runner; distribution copy under `student-portal/downloads/` must remain byte-identical.
- `course-resource-profiles-v319.json`: course resource requirements used by the current provisioning path.
- `manifest-template-v319.json`: Rocky Linux 10.3 Minimal URL and checksum supplied in this conversation; verify the downloaded ISO against the checksum on the Windows host before enabling execution.

## Supabase secrets and deployment
Follow the single authoritative repository document `LOCAL-LAB-V319-MASTER-ROADMAP.md` for all milestones, required secrets, SQL/Edge Function deployment, validation, activation and rollback. Keep `LOCAL_LAB_INSTALLER_ENABLED=false` and `LOCAL_LAB_EXECUTOR_V1_READY=false` until every acceptance gate passes and explicit release approval is obtained.

Required server-side secrets: `LOCAL_LAB_MANIFEST_SIGNING_PRIVATE_KEY`, `LOCAL_LAB_INSTALL_MANIFEST_JSON`, `LOCAL_LAB_INSTALLER_ENABLED`, `LOCAL_LAB_EXECUTOR_V1_READY`. The manifest must contain a HTTPS Rocky Linux Minimal ISO URL and independently verified SHA-256. Never put private keys or secret manifests in frontend code, source control or student downloads.

Run `Deploy-LocalLab-v319.ps1` from the repository root for local checks. The helper does not apply SQL migrations, create secret values or enable executor flags. SQL migrations must be applied as SQL; deploy the Edge Function separately with the Supabase CLI. Do not paste TypeScript into the SQL Editor.

Existing user VirtualBox VMs and student data must never be modified or deleted. Vagrant remains optional.


## v320 implementation boundary
- The runner creates a job-specific Kickstart file locally in the VM working directory.
- It creates an Ed25519 key pair and configures the guest `nextgen` account for key-based SSH.
- It invokes `VBoxManage unattended install` with the generated Kickstart script template and a job-specific auxiliary directory.
- It configures a loopback-only host NAT forward for guest SSH.
- The runner intentionally leaves the job in `verification`; it does not report Lab Ready. Guest SSH verification, course package installation and readiness transition require separate acceptance work.
- Keep both executor flags false until the complete controlled Windows/Supabase acceptance test passes.
