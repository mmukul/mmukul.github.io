# Local Lab Windows runner

The production runner remains the existing `NextGen-LocalLabRunner.ps1`, with course profiles in `course-resource-profiles.json`. These are embedded into the single student download `downloads/NextGen-LocalLab-Setup.ps1`; students do not download these files separately.

The setup script opens the Student Portal, receives a short-lived enrollment credential over localhost, and launches this runner. Existing Supabase enrollment, repair, job, and provisioning behavior remains authoritative.

For diagnostics, see `%LOCALAPPDATA%\NextGen\LocalLabRunner\runner-execution.log`.
