# Local Lab Windows Runner — v319

## Files
- `NextGen-LocalLabRunner-v319.ps1`: versioned Windows runner. The identical file is published under `student-portal/downloads/`.
- `manifest-template-v319.json`: legacy package-manifest template retained with its original schema; it is not a Rocky Linux guest provisioning manifest.
- `course-resource-profiles-v319.json`: approved planning targets. The current runner does not yet enforce these profiles for VirtualBox VM creation.

## Current implementation boundary
The runner performs Windows preflight, VirtualBox prerequisite detection/bootstrap, and a post-consent temporary VirtualBox VM startup smoke test when the backend issues an executable approved job. The smoke test creates a uniquely named VM without a disk or guest OS and removes only that test VM.

It does not yet create a persistent Rocky Linux 10.2 VM, configure guest networking/SSH, install course software inside a guest, enforce course-specific VM resources, or report a verified `Lab Ready` state. Keep `LOCAL_LAB_INSTALLER_ENABLED` and `LOCAL_LAB_EXECUTOR_V1_READY` disabled until those capabilities are implemented and tested.

Vagrant is optional. Existing user VMs and student data must not be modified or deleted.


## Persistent Rocky Linux VM provisioning (v319 source update)

The runner now enforces the signed course CPU/RAM/disk profile (using explicit `ram_min_gb`, not the non-binding RAM target) and can create a persistent, job-scoped VirtualBox VM from a checksum-verified unattended provisioning ISO. The ISO must be prepared and hosted by the operator; its HTTPS URL and SHA-256 must be supplied in `LOCAL_LAB_INSTALL_MANIFEST_JSON` under `guest_vm`. The Edge Function derives CPU, RAM and disk from the approved course profile. The ISO must boot unattended and perform the approved Rocky Linux installation. Do not use a generic interactive installer ISO.

Required `guest_vm` fields: `provisioning_iso_url` (HTTPS), `provisioning_iso_sha256` (64 hex characters), `cpus`, `ram_gb`, and `disk_gb`. The Edge Function validates these fields and includes them in the RSA-PSS-signed manifest. The runner verifies the ISO checksum before creating the VM. A job-scoped VM is named from the job UUID; existing VMs are never deleted or modified. If an ambiguous partial VM exists, the runner stops for administrator recovery.

This update does **not** mark the lab Ready. Guest installation completion detection, SSH bootstrap, course-tool installation, guest health checks and Admin lifecycle actions remain subsequent milestones. Keep `LOCAL_LAB_INSTALLER_ENABLED=false` and `LOCAL_LAB_EXECUTOR_V1_READY=false` until the operator has configured the real unattended ISO and completed Windows/Supabase acceptance tests.
