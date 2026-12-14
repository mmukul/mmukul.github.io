# NextGen Local Lab v392.33 — Deploy folder update

Updated deploy artifact:
- `NextGen-LocalLabRunner.ps1`: v392.33; dynamic SATA optical attachment, startup identity/hash logging, and per-cycle stale lease/job reset.

Synchronized website artifact:
- `student-portal/index.html`: embedded runner payload and SHA-256 updated to exactly match the standalone runner.

Unchanged supporting deploy artifacts:
- `NextGen-LocalLab-ClusterSetup.sh`
- `course-resource-profiles.json`
- `manifest-template.json`
- VPS preflight agent files
- Historical v392.25–v392.31 release notes

No course sizing, package manifest, cluster setup, VPS agent, v374 guest installer configuration, existing VM, disk, SSH key, or artifact was modified.

Validation: ZIP integrity, runner version, removal of the hardcoded `IDE Controller` fallback, embedded payload byte equality, embedded SHA-256 equality, and JSON parsing. Runtime acceptance on Windows/VirtualBox and live Supabase deployment are not performed by this packaging step.
