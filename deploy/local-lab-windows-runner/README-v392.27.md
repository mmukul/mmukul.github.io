# NextGen Local Lab Runner v392.27 — Durable SSH Key Recovery

## Change
- New per-job Ed25519 SSH key pairs are stored inside the job-specific VM directory beside the VDI, so runner-root cleanup or launcher working-directory changes cannot orphan the key.
- The runner verifies the private key is readable and that its derived public key exactly matches the stored public key before configuring Kickstart or starting the VM.
- Existing VMs first reuse a durable key in their VM directory. If an intact legacy key pair exists in the runner root, it is copied into the VM directory without changing the key material.
- If neither location contains the original pair, the runner stops safely and preserves the VM/disk. It never silently creates a replacement key for an existing guest.
- Student Portal embedded runner payload and SHA-256 are synchronized with the standalone runner.

## Important recovery note
The supplied diagnostic log reports that the original key file was unavailable for job `84a4c38a-873b-40da-bf01-de713edcf821`. This source update prevents the same storage-location failure for newly provisioned jobs and resumes jobs where the original key can be recovered. It cannot reconstruct a lost private key or prove that the existing Rocky guest finished installation. Preserve the existing VM and disk while diagnosing that job.

## Validation
- Runner SHA-256: `c676fa752a37d4f11a66fc8e53bbfb7e8256356ca561adb8b733a5405b166766`
- Embedded portal payload decodes byte-for-byte to the standalone runner.
- Windows PowerShell/VirtualBox runtime validation must be completed on the target Windows host.
