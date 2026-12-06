# NextGen Local Lab Windows Runner — v321

## v321 capability boundary
- Retains v320 local Kickstart generation, checksum-verified Rocky Linux ISO download, per-job Ed25519 SSH key, job-scoped VirtualBox VM/disk creation, and loopback-only SSH NAT forwarding.
- Adds a bounded wait (up to 60 minutes) for guest SSH after unattended installation starts.
- Renews the job lease while waiting and verifies Rocky Linux 10 release, active sshd, IPv4 route, and passwordless sudo (via a dedicated, syntax-validated sudoers drop-in).
- Keeps the job in `verification`; it does not mark the lab Ready. Course-specific guest software installation and final health checks remain unimplemented and must be completed before production activation.
- Does not require `labs.nextgendevsecops.in` or an externally hosted `ks.cfg`.

## Required files
- `NextGen-LocalLabRunner-v321.ps1` is the only active runner. The copy in `student-portal/downloads/` must be byte-identical.
- `manifest-template-v321.json` is the release-aligned manifest template.
- `course-resource-profiles-v321.json` is the release-aligned course resource profile catalog.
- Older runner and deployment scripts are excluded from active deployment/download folders; retain rollback copies in a separate archive if needed.

## Deployment references
- `Deploy-LocalLab-v321.ps1` validates the v321 runner and v321 manifest template.
- The SQL migration retains its historical `v319` filename intentionally; migration filenames are immutable deployment history and are not runner-version labels.

## Safety
Keep `LOCAL_LAB_INSTALLER_ENABLED=false` and `LOCAL_LAB_EXECUTOR_V1_READY=false` until controlled Windows acceptance testing, course tooling installation, final health checks, and Admin/Student Portal lifecycle acceptance are complete. The runner preserves partial job artifacts on failure and does not delete or modify unrelated VirtualBox VMs.
