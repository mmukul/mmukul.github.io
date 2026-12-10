# NextGen Local Lab deployment package — repair workflow v325

## Canonical files

The `deploy/local-lab-windows-runner/` directory is the single source of truth for Local Lab runner and supporting deployment assets. The Student Portal downloads these files directly from the same directory; duplicate copies under `student-portal/downloads/` are intentionally not maintained.

- `NextGen-LocalLabRunner-v325.ps1` — current Windows runner for the repair workflow.
- `NextGen-LocalLab-ClusterSetup-v322.sh` — two-node setup script.
- `manifest-template-v322.json` — course package policy consumed by the cluster setup script.
- `Validate-Rocky10-CoursePackages-v322.sh` — validation-only package availability check.
- `Test-NextGen-Rocky103-Unattended-v340.ps1` — separate test-only OS installation acceptance script.
- `Deploy-LocalLab-v321.ps1` — deployment helper.
- `course-resource-profiles-v322.json` — course resource profiles.

## Student Portal download paths

The portal uses `/deploy/local-lab-windows-runner/` URLs for the runner, cluster setup script and manifest template. Keep these assets in that directory when publishing the site.

## Version policy

Do not keep an obsolete `NextGen-LocalLabRunner-v322.ps1` beside v325. The current runner is v325. The v322 suffix on the cluster setup script, manifest, validator and resource profiles is retained because those are separate supporting assets and their contents have not been superseded by the runner repair patch.

## Safety

- Keep `LOCAL_LAB_INSTALLER_ENABLED` and `LOCAL_LAB_EXECUTOR_V1_READY` false until full backend and Windows acceptance testing passes.
- Preserve existing VMs, disks, SSH keys, and runner identity.
- Do not bypass consent, authentication, lease, or manifest-signature validation.
- This source package does not deploy Supabase changes automatically.
