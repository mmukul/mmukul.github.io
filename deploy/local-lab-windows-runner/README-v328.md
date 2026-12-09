# NextGen Local Lab v328 – failure diagnostics patch

## Files
- `NextGen-LocalLabRunner-v328-failure-reporting.ps1`: based on the supplied v327 source. Keeps the RSACng/SPKI RSA-PSS-SHA256 verification and v327 `$hostSnapshot` correction. When a runner exception occurs while it still holds a live lease, it reports the job as failed through the existing authenticated `lease_update` action. It does not reset attempts, create jobs, reset registration, or bypass signature verification.
- `20261209_report_local_lab_job_v440_failure_diagnostics_v328.sql`: updates the existing `report_local_lab_job_v440` function so failed/running/verification/completed transitions append structured records to `execution_log`, and failed transitions populate `last_error`.

## Important deployment order
1. Back up the currently deployed SQL function and Edge Function.
2. Review and apply the SQL migration in Supabase SQL Editor. It replaces the existing `report_local_lab_job_v440` function; it does not change the function signature or grants.
3. Deploy the Edge Function source that already calls this RPC (the current v440-compatible `local-lab-runner` Edge Function).
4. Install the v328 runner only after the independent Windows RSA test succeeds.

## Safety
- The failed job `7cd1b369-c832-4b51-907c-bb505bd15e98` is already failed and has 3/3 attempts. This runner cannot report against that job because its lease is no longer active. Do not run it expecting that job to resume.
- No retry counter is reset and no new request/job is created by this patch. Any recovery requires a separate, reviewed admin operation after checking VM/artifact state and confirming the failure point.
- The v374 Rocky Linux BIOS/MBR + LVM installation baseline is unchanged.

## Validation limits
Static source checks passed for version, RSA-PSS path, hexadecimal decoding, `$Host` collision removal, and lease-bound failure reporting. This environment does not have Windows PowerShell 5.1 or a Windows CNG provider, so the RSA test and full runner execution have NOT been run here. SQL has not been executed against your Supabase project.


## Integrated repository release

This repository package pins the Student Portal download link to `NextGen-LocalLabRunner-v328.ps1` and keeps one canonical Windows runner under `deploy/local-lab-windows-runner/`. The matching Supabase SQL migration is stored under `supabase/migrations/`.

Before production deployment, back up the currently deployed `report_local_lab_job_v440` function and compare it with the migration. Apply the migration only after confirming the existing function signature and security/health checks. Then deploy the matching `supabase/functions/local-lab-runner/index.ts` from this repository.

The runner and migration are source-prepared only. Windows PowerShell 5.1 execution, live RSA-PSS verification, Supabase deployment, and end-to-end provisioning remain to be tested. Do not reset failed-job attempts or create a replacement job as part of this release.
