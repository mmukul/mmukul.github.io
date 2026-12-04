# Local Lab Windows Runner — v1 implementation boundary

This is the implementation contract for the next runner milestone. It is not an executable runner and must not be presented as one.

## Required components

1. Signed Windows x64 installer and signed PowerShell modules.
2. Device enrollment using a one-time, short-lived code issued by an authenticated administrator for one approved student deployment.
3. Server-side storage of a hash of the runner credential; raw credentials are displayed only once and never written to logs.
4. Runner polling restricted to jobs assigned to its enrolled device and student.
5. Lease-based job claiming to prevent two runners executing the same job.
6. A fixed, versioned course manifest with allow-listed package identifiers, checksums and installation steps. No arbitrary command strings from the browser or database.
7. Explicit learner consent before any elevated installation action.
8. Preflight checks for Windows version, architecture, virtualization, memory, disk and network access.
9. Idempotent installation, bounded retries, cancellation and safe rollback where supported.
10. Progress and sanitized logs sent to the control plane; final verification must include VM state, SSH reachability and lab health checks.

## Required server actions

- `runner_enrollment_create` — admin-only, creates a one-time enrollment challenge.
- `runner_enrollment_redeem` — runner-only, redeems challenge and registers device.
- `runner_heartbeat` — runner-only, reports online state and version.
- `runner_job_claim` — runner-only, atomically claims one eligible job.
- `runner_job_update` — runner-only, updates an owned job with bounded progress and sanitized output.
- `runner_revoke` — admin-only, revokes a device and invalidates its credential.

## Security and release gates

- Never embed Supabase service-role credentials in the runner.
- Never accept arbitrary PowerShell, shell commands, URLs or package paths from job payloads.
- Store only credential hashes server-side; support revocation and rotation.
- Use TLS, signed manifests, package checksums and a strict manifest schema.
- Enforce per-device ownership and job leases server-side.
- Do not enable production enrollment until the schema, Edge Function authorization tests, signing certificate, installer signature verification and Windows 10/11 test matrix pass.

## Current v389 status

The v388 job queue and v389 Admin UI are available. The production Windows runner, enrollment protocol, device registry and runner-only Edge Function actions are not yet implemented. Queued jobs therefore remain queued until that separate runner milestone is completed.
