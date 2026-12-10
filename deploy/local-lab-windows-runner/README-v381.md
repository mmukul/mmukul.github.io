# NextGen Local Lab v381 — staged package installation

## Student workflow
The Student Portal downloads `NextGen-LocalLabRunner-v381.ps1` and generates the existing one-time enrollment command. The existing device identity, DPAPI credential handling, student approval, explicit consent, signed manifest, host preflight, VirtualBox provisioning and v374 Rocky Linux Kickstart baseline are retained.

## Signed package stages
The signed runtime manifest now includes `guest_package_stages` with three arrays:
- `pre_packages`: common guest prerequisites installed first.
- `course_packages`: the selected course's packages.
- `post_packages`: common guest utilities installed after course packages.

The source template adds `guest_package_stages_by_course` while retaining `guest_packages_by_course` for compatibility. The Edge Function validates package names, duplicate names and a maximum of 50 total packages, then signs the staged arrays. The runner installs each non-empty stage with DNF and verifies each package with RPM. Older signed v1 manifests containing only `guest_packages` remain supported.

## Reporting and security
Ordinary progress updates are best-effort and logged as deferred if the progress update endpoint fails. Claim, heartbeat/authentication, signed manifest validation, lease renewals and final completion confirmation remain strict. A progress update failure does not authorize a runner to continue after a failed lease renewal.

## Files changed
- `student-portal/index.html` — runner download and command now reference v381.
- `deploy/local-lab-windows-runner/NextGen-LocalLabRunner-v381.ps1` — staged package execution and progress reporting.
- `deploy/local-lab-windows-runner/manifest-template-v322.json` — signed pre/course/post package configuration.
- `supabase/functions/local-lab-runner/index.ts` — validation and signing of package stages.
- `deploy/local-lab-windows-runner/README-v381.md` — this document.

## Deployment notes
Apply `supabase/migrations/20261210_local_lab_report_v440_progress_ambiguity_fix_v380.sql` to the intended Supabase project first. Then update the `LOCAL_LAB_INSTALL_MANIFEST_JSON` Edge Function secret with the revised `manifest-template-v322.json` content, deploy the matching `local-lab-runner` Edge Function, and publish the website files. The manifest signing private key and matching runner public key must remain paired. Do not enable installer/executor readiness flags until the deployed function, manifest and runner have been validated together.

## Validation boundary
This is a source package update. It does not deploy to Supabase or the website and does not change live feature flags, database rows, VMs, disks or SSH keys. Windows PowerShell 5.1 execution and end-to-end Rocky Linux provisioning must be tested on a Windows host before production use.
