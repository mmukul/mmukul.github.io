# NextGen Local Lab Windows Runner v329

This is the current Student Portal runner. The previous v328 file is retained for rollback only.

## Connect / repair
- New device: generate **Connect Device** in Student Portal and run the generated command.
- Existing registered device with rejected credential: generate **Repair Device Connection** in Student Portal and run its generated command on the same Windows account and computer. The command includes `-ResetRegistration`; this skips loading the old token but retains `device-id.txt`.
- Do not manually delete `device-id.txt`, `runner-token.dpapi`, existing VirtualBox VMs, disks, or SSH artifacts.
- A one-time code expires and can be redeemed once. If redemption fails, read the runner log for the HTTP status and safe server error before generating another code.

## Security and execution
The runner stores its credential using Windows DPAPI, never logs raw credentials, and does not begin installation until authenticated heartbeat, preflight, signed manifest, executor readiness, explicit job consent, and secure lease claim all pass.

## Deployment
Deploy the matching `supabase/functions/local-lab-runner/index.ts`, apply the v329/v332 enrollment migrations in order, and publish the updated Student Portal. The v332 migration supplies atomic redemption. Verify the target Supabase project before asking a student to redeem a new code.
