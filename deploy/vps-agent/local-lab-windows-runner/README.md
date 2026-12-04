# NextGen Local Lab Windows Runner — v381 foundation

This directory documents the supported execution host and the controlled install sequence.
The v381 release creates the Admin Portal job queue; it does **not** yet ship a production
agent enrollment/polling protocol. Do not run arbitrary scripts received from a browser.

## Target
- Windows 10/11 x64
- Hardware virtualization enabled in BIOS/UEFI
- Recommended: 4 CPU cores, 16 GB RAM, 80 GB free disk
- VirtualBox, Vagrant and Rocky Linux course image (versions must be pinned per course)

## Security requirements for the production runner
1. Signed installer and signed PowerShell scripts.
2. One-time enrollment code bound to a student and device.
3. Short-lived agent credentials; rotate/revoke from Admin Portal.
4. Poll only jobs assigned to the enrolled student/device.
5. Accept an allow-listed course manifest; never arbitrary shell commands.
6. Verify package signatures/checksums before installation.
7. Require explicit student consent before privileged installation.
8. Report step, exit code, sanitized log and verification results.
9. Support cancellation, bounded retries and idempotent re-runs.
10. Keep secrets out of logs and never expose the Supabase service-role key.

## v381 scope
The Admin Portal can queue and list jobs for approved individual Local Lab deployments.
A queued job remains waiting until a production runner is enrolled and connected. The job
must not be marked completed merely because it was queued.
