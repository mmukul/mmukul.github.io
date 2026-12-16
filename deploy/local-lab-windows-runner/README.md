# NextGen Local Lab Windows runner — v392.42

This PowerShell runner is internal build/source material only. It must be bundled inside the single student-facing `NextGen-LocalLab-Setup.exe`. Never ask students to run this `.ps1` directly or use CMD/PowerShell instructions.

## v392.39 SATA correction retained
- Correctly reads captured SATA port counts from `$Matches['count']`.
- Accepts quoted and unquoted VirtualBox port-count values.
- Recognizes `none`, `<none>`, and `emptydrive` as available media slots.
- Logs controller/port scan and verifies ISO attachment without replacing the existing VDI.

## v392.42 workflow requirements
- The runner must redeem the one-time enrollment/repair code through the `local-lab-runner` Edge Function.
- Repair must retain the same device ID and rotate the stored runner credential.
- The SQL migration v392.42 must be applied before deploying Edge Functions that call `ensure_local_lab_setup_job_v452`.
- Windows/VirtualBox execution and end-to-end install acceptance must be completed on a Windows test host before production release.
