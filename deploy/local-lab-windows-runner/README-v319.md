# Local Lab Windows Runner — v319

## Files
- `NextGen-LocalLabRunner-v319.ps1`: versioned Windows runner. The identical file is published under `student-portal/downloads/`.
- `manifest-template-v319.json`: legacy package-manifest template retained with its original schema; it is not a Rocky Linux guest provisioning manifest.
- `course-resource-profiles-v319.json`: approved planning targets. The current runner does not yet enforce these profiles for VirtualBox VM creation.

## Current implementation boundary
The runner performs Windows preflight, VirtualBox prerequisite detection/bootstrap, and a post-consent temporary VirtualBox VM startup smoke test when the backend issues an executable approved job. The smoke test creates a uniquely named VM without a disk or guest OS and removes only that test VM.

It does not yet create a persistent Rocky Linux 10.2 VM, configure guest networking/SSH, install course software inside a guest, enforce course-specific VM resources, or report a verified `Lab Ready` state. Keep `LOCAL_LAB_INSTALLER_ENABLED` and `LOCAL_LAB_EXECUTOR_V1_READY` disabled until those capabilities are implemented and tested.

Vagrant is optional. Existing user VMs and student data must not be modified or deleted.
