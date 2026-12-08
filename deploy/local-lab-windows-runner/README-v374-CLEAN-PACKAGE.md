# NextGen Local Lab deployment package (v374 alignment)

This package preserves the v319 deploy/ and student-portal/ directory contents and applies the confirmed Local Lab runner correction.

## Runner file consistency

The production Student Portal download and deployment runner use the existing repository filename `NextGen-LocalLabRunner-v322.ps1`. The file is synchronized in:

- `deploy/local-lab-windows-runner/NextGen-LocalLabRunner-v322.ps1`
- `student-portal/downloads/NextGen-LocalLabRunner-v322.ps1`

The runner includes HTTP 500 diagnostic reference handling. It does not bypass backend readiness flags or start installation after a server error.

## Student Portal download references

The existing portal links point to the v322 runner, v322 cluster setup script, and v322 manifest. These filenames are retained because they exist in the supplied v319 source. No nonexistent v340 runner URL is introduced.

## v374 acceptance test

`Test-NextGen-Rocky103-Unattended-v340.ps1` is included as a separate test-only script. It is not the production student runner.

## Safety

- Keep `LOCAL_LAB_INSTALLER_ENABLED` and `LOCAL_LAB_EXECUTOR_V1_READY` false until backend schema, RPCs, manifest signature verification, job leasing and guest health checks have been validated.
- Production runner VM naming remains assignment/job-specific to avoid collisions between students. Course-only naming belongs to isolated acceptance-test VMs.
- No Student/Admin Portal application behavior outside Local Lab download references is changed.
- This package does not deploy Supabase migrations or Edge Functions.
