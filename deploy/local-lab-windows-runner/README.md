# NextGen Local Lab deployment assets — v392.39

This directory contains the current deployment inputs. Keep the runner, course profile, manifest template, and cluster setup script together.

## Files
- `NextGen-LocalLabRunner.ps1` — Windows Local Lab runner, version v392.39.
- `NextGen-LocalLab-ClusterSetup.sh` — cluster setup helper.
- `course-resource-profiles.json` — course-specific resource profiles.
- `manifest-template.json` — signed install manifest template.

## v392.39 corrections
- Corrected PowerShell `$Matches` access for SATA port-count capture in both controller discovery paths.
- Supports quoted and unquoted VirtualBox SATA port counts.
- Logs discovered SATA controller and scans attachment slots, recognizing `none`, `<none>`, and `emptydrive` as free.
- Preserves occupied media and verifies Rocky ISO attachment.
- Student Portal preflight diagnostics now format object/array warning values without displaying `[object Object]`; see `student-portal/index.html` at the repository root.

## Validation status
Source-level review only. This environment has no Windows PowerShell or VirtualBox runtime, so actual Windows execution and VM boot/install acceptance remain pending.

## Student installer status
No standalone Windows `.exe` is included in this source release. The previously generated CMD bootstrap was not retained because its nested payload handoff did not pass structural validation. Do not distribute it as the student installer. A genuine single-file `.exe` must be built and tested on Windows before release.
