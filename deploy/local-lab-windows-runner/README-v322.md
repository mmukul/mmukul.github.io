# NextGen Internal Local Lab Runner v322

The v322 signed manifest uses `guest_packages_by_course` to select the approved Rocky Linux packages for the assigned course. The backend signs only the package list selected for that course; the runner does not accept arbitrary package commands.

Required course keys:
- `devops`
- `devsecops_practitioner`
- `advanced_devsecops`
- `genai_llm_practitioner`
- `ai_powered_devsecops`

Each of the five course keys must have 1–50 unique package identifiers matching `^[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}$`. Choose packages based on the actual course curriculum and validate availability in the configured Rocky Linux repositories. Do not use guessed package lists as production defaults.

The runner installs the selected packages through DNF over the job-scoped SSH key, renews the lease during installation, verifies every RPM, and checks Rocky Linux 10, SSH, sudo, networking and filesystem availability.

## Deployment order
1. Apply `supabase/migrations/202612070001_local_lab_v322_completion_health_gate.sql`.
2. Deploy `supabase/functions/local-lab-runner/index.ts`.
3. Add `guest_packages_by_course` to `LOCAL_LAB_INSTALL_MANIFEST_JSON` with all five course keys and reviewed package arrays.
4. Distribute `NextGen-LocalLabRunner-v322.ps1`.
5. Keep both installer flags false until a full isolated installation is accepted.

Never put signing keys, enrollment tokens or private SSH keys in the manifest.
