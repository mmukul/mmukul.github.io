# NextGen Local Lab v382 — one-click consent and automatic job binding

## Changes from the v319 website backup / v381 runner
- Student no longer sees a separate **Review & Agree to Lab Setup** action.
- First-time **Connect & Setup** sends an explicit consent flag. The Edge Function records consent against the exact approved request and setup job before creating the one-time enrollment handoff.
- For a device already registered and online but missing consent, the single **Start Lab Setup** action records the consent directly. It does not create a second runner registration or a second enrollment code.
- The runner claim path repairs a missing `local_lab_runners.job_id` association by binding the existing same-student runner to the latest approved active Local Lab job, but only when matching consent exists.
- A stale terminal job pointer is cleared before attempting that safe binding.
- Claim responses now distinguish `student_consent_required`, `no_job_assigned`, and `job_not_claimable`. The Windows runner displays actionable messages instead of the generic “No setup task is ready yet”.
- The existing 30-second polling interval, signed manifest validation, host preflight, lease controls, course profiles, and Rocky Linux v374 guest installation behavior are retained.

## Student experience
1. Admin approves the Local Lab request once.
2. Student clicks **Connect & Setup** once. The action itself records consent and creates the one-time device handoff.
3. Student runs the generated command once on Windows.
4. Existing registered devices use the existing identity and reconnect flow; no duplicate registration is created.
5. The runner automatically discovers the approved job and starts only after all executor and host validations pass.

For a device already connected before this update, if no consent record exists, the Student Portal presents **Start Lab Setup**. This is a single authorization action, not a review/approval screen.

## Files updated
- `student-portal/index.html`
- `supabase/functions/local-lab-runner/index.ts`
- `deploy/local-lab-windows-runner/NextGen-LocalLabRunner-v382.ps1`

The v381 runner is retained as a rollback reference. The student portal now downloads v382.

## Deployment requirements
Deploy the updated Edge Function and website files together. Confirm the existing Local Lab database RPCs and tables are present in the target Supabase project. The uploaded v319 archive does not include SQL definitions for `ensure_local_lab_setup_job_v451`, `claim_local_lab_setup_job_v436`, `create_local_lab_runner_enrollment_v1`, or `redeem_local_lab_runner_enrollment_v1`; this source update does not invent or replace those database functions.

Do not change the confirmed v374 Rocky Linux installer baseline, existing VMs, disks, SSH keys, or production runner state during deployment.

## Validation boundary
Static source validation only. Student Portal inline JavaScript syntax was checked with Node.js. This environment did not execute PowerShell on Windows, deploy Supabase Edge Functions, execute the live database RPCs, or run an end-to-end Rocky Linux installation. Treat v382 as a prepared release candidate until those acceptance tests pass.
