# NextGen Local Lab v382 — simplification review

This is a source-only cleanup of the supplied v319/v381 website package. It is not deployed.

## Simplified user journey

### Student
1. Open **My Local Lab** in the Student Portal and request/see the assigned lab.
2. Once approved, select **Connect this computer** and download/run the signed Windows runner.
3. Review the install consent prompt and approve the Windows administrator prompt when required.
4. Leave the runner open. The portal shows one status: **Waiting for validation**, **Installing**, **Ready**, or **Action needed**.

Students should not need to understand runner tokens, manifests, leases, package stages, or backend feature flags. Those remain implementation details.

### Administrator
1. Open **Local Labs** and assign or approve the student's course lab.
2. Check the single **Readiness** summary: backend executor, signed manifest, and recent host preflight.
3. Enable execution only after all checks pass in the deployed environment.
4. Monitor the job and intervene only when the status is **Action needed**.

## Safe code cleanup in this package

- Removed two duplicate, unreachable `runner_enrollment_revoke` branches from `supabase/functions/lab-control/index.ts`. One canonical handler remains; request behavior is unchanged.
- Consolidated a repeated VirtualBox safety comment in the v381 PowerShell runner. Runtime behavior is unchanged.

No authentication, MFA, consent, signing, manifest validation, host preflight, lease/heartbeat, package verification, VM preservation, or failure handling was removed.

## Why the screenshot is queued

The current `local-lab-runner` claim path intentionally refuses to claim a job until all of these are true:

- `LOCAL_LAB_INSTALLER_ENABLED=true`
- `LOCAL_LAB_EXECUTOR_V1_READY=true`
- `LOCAL_LAB_MANIFEST_SIGNING_PRIVATE_KEY` is configured
- `LOCAL_LAB_INSTALL_MANIFEST_JSON` is valid and passes manifest checks
- the registered Windows runner has a fresh (15-minute) successful host preflight, including VirtualBox VM startup validation

The screenshot confirms the VirtualBox VM capability test passed, but does not prove the backend executor and signed manifest are ready. Do not flip flags just to clear the queued status.

## Before production

1. Apply the exact SQL migration referenced by `deploy/local-lab-windows-runner/README-v381.md` to the intended Supabase project.
2. Configure and validate the manifest and matching signing/public keys.
3. Deploy the matching `local-lab-runner` Edge Function and v381 runner together.
4. Run a Windows 10/11 end-to-end test with a test student and course, including consent, claim, VM creation, guest SSH, package checks, final health checks, cancellation/failure paths, and recovery.
5. Only then enable the two executor flags and verify a real job reaches `completed`.

## Scope and limitations

This archive is a conservative cleanup, not a full redesign. The Admin and Student Portal screens still contain legacy/compatibility UI and substantial unrelated LMS code. Removing those safely requires a separate screen-by-screen behavior and dependency review. No live website, Supabase project, database, VM, disk, or student record was changed.
