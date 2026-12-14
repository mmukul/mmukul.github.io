# Local Lab v392.25 — Guest installation progress diagnostics

- Preserves v392.24 VirtualBox unattended password fix and existing provisioning workflow.
- Adds once-per-minute diagnostic entries while waiting for guest SSH: elapsed time, VirtualBox VM state, SSH port and last SSH result.
- Prints elapsed-time status to the setup console.
- Sends an informative backend verification update every three minutes while retaining progress at 75%.
- Continues lease renewal every 45 seconds and preserves the existing 60-minute guest SSH timeout.
- Uses the exact VBoxManage path from the provisioned VM record for VM-state diagnostics.
- Does not delete, unregister, recreate or overwrite VMs, disks, ISO files or SSH keys.

Runner SHA-256: `c7047256b35f52243bbaa5c77478bbbdd3ce94de0272aa9847058476c6cff40c`

Validation: embedded payload exact match, SHA-256, source consistency and ZIP integrity. Windows/VirtualBox runtime installation was not executed in this environment.
