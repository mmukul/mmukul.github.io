# Local Lab Installation Executor v1 — Automated Workflow Contract

## Purpose
Deliver automatic installation after an administrator assigns/approves a Local Lab and the student's enrolled Windows runner is online. This workflow is independent of Cloud Lab and E2E VPS provisioning.

## Current verified baseline (v429)
- `lab-control` creates an independent `local_lab_requests` record and a `local_lab_setup_jobs` row when an administrator directly assigns a Local Lab.
- The request-approval path also creates a queued setup job.
- The runner registers a device, sends heartbeats, and reports VirtualBox detection.
- `local-lab-runner` action `claim` deliberately returns `job: null` while `LOCAL_LAB_INSTALLER_ENABLED` is not `true`. If set, the current code still returns 503 because this runner build has no executor.
- The PowerShell runner polls heartbeat/claim, but does not install VirtualBox, Vagrant, Rocky Linux, Ansible, or course tools.
- Therefore connection is working, but installation is not implemented. Do not display progress or claim installation has started.

## Required end-to-end implementation sequence

The implementation and acceptance tests must follow this exact sequence:

1. **Admin assigns and approves a Local Lab** for a student who is actively enrolled in the selected course.
2. **Student connects their Windows computer** using the NextGen Local Lab Runner.
3. **Backend automatically detects** the approved assignment and the student's securely registered, online runner.
4. **Backend creates or activates exactly one installation job** for that approved request. Repeated heartbeats, retries, or page refreshes must not create duplicate active jobs.
5. **Runner automatically claims the job** and executes only the verified, signed installation manifest that matches the student, course, request, job, and registered device.
6. **Runner reports installation progress and logs** to the backend, with secrets and sensitive values redacted.
7. **Automated health checks confirm the lab is ready**, including VM boot, connectivity, SSH readiness, Ansible execution, and course-specific tool checks.
8. **Student Portal displays `Lab Ready`** only after the backend records successful verification. Until then it must show the truthful connection, queued, installing, verifying, or failed state.

There is no separate Admin "Start Installation" action. Approval plus an eligible online runner is the automatic trigger. The Admin Portal is for assignment, approval, monitoring, cancellation, retry, and diagnostics.

## Required automatic state machine
`approved_assignment -> queued -> runner_online -> claimed -> preflight -> installing -> verifying -> completed`

The Student Portal may display **Lab Ready** only for the `completed` state after all required health checks have passed; a connected runner or 100% download progress alone is not sufficient.
Terminal/exception states: `blocked`, `failed`, `cancelled`, `expired`.

No admin Start Installation action is part of this state machine. Assignment approval plus an eligible online runner is the trigger.

## Trigger and idempotency
1. On runner heartbeat, resolve the runner's `job_id`, `student_id`, and `local_lab_request_id`.
2. Confirm the request is approved and still belongs to that student/course.
3. Confirm the student remains actively enrolled in the course.
4. Confirm the runner is not revoked and has a fresh heartbeat.
5. Atomically claim exactly one queued job using a database RPC/transaction with a lease and compare-and-set status transition.
6. If another runner already owns the lease, return no job. Do not create duplicate jobs on heartbeat retries.
7. Expired leases may be reclaimed only after checking the prior attempt and preserving completed stage records.

## Signed manifest and trust boundary
- Manifest must be generated server-side from an allow-listed course package definition.
- Sign canonical manifest bytes with an asymmetric signing key held only in server secrets.
- Runner verifies signature using a pinned public verification key embedded in the signed runner release.
- Manifest binds job ID, request ID, student ID, course ID, runner/device ID, manifest version, expiry, package hashes, allowed commands, and stage sequence.
- Reject expired manifests, mismatched identities, unknown stages, unapproved URLs, hash mismatches, and replayed job IDs.
- Never execute arbitrary shell/PowerShell commands supplied by database rows.
- Use only HTTPS package locations and verify SHA-256 before execution.

## Installation stages
1. Preflight: OS/architecture, RAM, free disk, virtualization, network, supported runner version, and user consent.
2. VirtualBox: detect and skip if valid; install only from a pinned, hash-verified package when missing and user has approved elevation.
3. Vagrant: pinned version, hash verification, install/verify.
4. Rocky Linux guest: pinned image/box version and checksum; create isolated per-student VM.
5. Ansible: pinned version and controlled playbook bundle.
6. Course package: allow-listed DevOps, DevSecOps, or GenAI package selected by course mapping.
7. Verification: VM boot, SSH readiness, Ansible success, service/tool checks, and runner-to-job status reconciliation.

Each stage must be idempotent and persist `started`, `completed`, `failed`, package hash, timestamps, and safe log excerpts. A retry resumes at the first incomplete stage and does not blindly repeat destructive operations.

## Safety and recovery
- Obtain explicit learner consent before privileged installs or VM creation.
- Do not disable security controls, alter host firewall/network settings, or remove existing software without explicit approval.
- Do not execute from an untrusted or unsigned database payload.
- Enforce job lease/heartbeat expiry, cancellation, bounded retries, and exponential backoff.
- Redact tokens, enrollment codes, secrets, and sensitive paths from logs.
- Keep DPAPI-protected runner token storage; never expose service-role credentials to the runner.
- Installation failures must leave the runner connected where possible and show a human-readable failed stage plus a retry path.

## Portal behavior
- Admin Portal: assign/approve, monitor, cancel/retry, inspect sanitized logs. No manual Start Installation button.
- Student Portal: show `Computer Connected`, then `Installation queued`, `Installing <stage>`, `Verifying`, `Lab Ready`, or actionable failure. Do not show fabricated percentages.
- Connection status remains distinct from installation status.
- Local Lab code must not invoke `lab_deployments`, E2E APIs, or Cloud Lab provisioning.

## Release gates before enabling execution
1. Database RPC and migration tests for atomic claim, leases, uniqueness, and RLS.
2. Signature verification tests including tampered, expired, replayed, and identity-mismatched manifests.
3. Package hash and allow-list tests.
4. Windows 10/11 clean VM tests and existing-VirtualBox tests.
5. Retry, interruption, cancellation, and partial-stage recovery tests.
6. End-to-end test using a non-production student and disposable Windows VM.
7. Only then set `LOCAL_LAB_INSTALLER_ENABLED=true`.

## Explicit non-claim
This plan is an implementation contract, not an enabled installer. The current runner remains fail-closed until the signed manifest verifier and installation executor are implemented and tested.


## v436 backend lease foundation

The v436 migration adds a service-role-only atomic job claim function and lease metadata:
`claim_local_lab_setup_job_v436`. It validates runner/device identity, active runner status,
approved request ownership, matching student/course, retry budget, and expired-lease recovery.
The function returns a one-time lease token while storing only its SHA-256 hash.

**Execution remains disabled in v436.** The current Windows runner does not yet verify signed
installation manifests or implement the installation executor. Do not set
`LOCAL_LAB_INSTALLER_ENABLED=true` until the next runner release implements lease renewal,
lease-token-authenticated progress updates, manifest signature and package hash verification,
idempotent installation stages, cancellation handling, and end-to-end tests.


## v438 runner claim API integration

The `local-lab-runner` `claim` action now calls the v436 atomic lease RPC only when
**both** `LOCAL_LAB_INSTALLER_ENABLED=true` and `LOCAL_LAB_EXECUTOR_V1_READY=true`.
The endpoint returns the one-time lease token and lease expiry to the authenticated
runner only after the database confirms the claim. If either gate is absent, it leaves
the job queued and returns readiness diagnostics. This prevents accidentally enabling
the legacy installer flag from claiming jobs before a lease-aware executor is deployed.

The current PowerShell v425 runner still does not consume leases or execute manifests.
Keep both flags unset. Do not enable them until a later release adds lease renewal,
lease-token-authenticated progress/failure/cancel updates, signature/hash verification,
idempotent install stages and Windows end-to-end tests.


## v439 source update
The runner API now supports lease-token-authenticated progress updates and renewals through `report_local_lab_job_v439`. The v439 Windows runner persists its device token with DPAPI and reports heartbeats. The installation executor is still not present; both feature flags must remain false. This release must not be represented as complete Local Lab automation.
