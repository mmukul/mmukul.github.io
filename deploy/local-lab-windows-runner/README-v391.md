# NextGen Local Lab Windows Runner — v391.3.2

This folder contains only the current runner and its active configuration assets.

## Active files
- `NextGen-LocalLabRunner-v391.3.ps1` — current Windows PowerShell runner (includes the PowerShell 5.1-compatible parameter block).
- `course-resource-profiles-v322.json` — authoritative course resource profile used by the runner.
- `manifest-template-v322.json` — package policy template linked from the Student Portal.

## Removed
Historical versioned runners, old deployment helpers, and superseded test scripts have been removed from this deployment folder. They are not required by the current direct VirtualBox runner workflow.

## Requirements
- Windows PowerShell 5.1 or later
- VirtualBox
- Windows OpenSSH Client (`ssh.exe`) for guest verification
- Network access to the configured Supabase project and Rocky Linux image source

## Safety
The runner uses the signed manifest and backend lease workflow. It does not delete or modify existing user VMs, disks, SSH keys, or student data. The course VM allocation remains 6 GB. The runner checks current available physical memory against the selected VM allocation and leaves the job queued when the host cannot satisfy it.

Do not manually bypass signature verification, enrollment, lease checks, or resource validation.


## v391.4 memory validation
The runner performs a temporary 6 GB VirtualBox startup test before job claim. Installed and available RAM are diagnostics, not separate fixed gates. The persistent VM uses the signed course allocation; VirtualBox start errors are reported through the existing job lease workflow.
