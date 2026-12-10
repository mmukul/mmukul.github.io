# NextGen Internal Local Lab Runner v322

## Minimal Rocky Linux course package policy

`manifest-template-v322.json` is the package policy template for `LOCAL_LAB_INSTALL_MANIFEST_JSON`. The minimal guest package lists are:

- `devops`: `git`, `java-17-openjdk-devel`
- `devsecops_practitioner`: `git`, `java-17-openjdk-devel`
- `advanced_devsecops`: `git`, `java-17-openjdk-devel`
- `genai_llm_practitioner`: `git`, `python3`, `python3-pip`
- `ai_powered_devsecops`: `git`, `python3`, `python3-pip`, `java-17-openjdk-devel`

Maven has been removed. Jenkins, Docker/Podman, Ansible, Terraform, SonarQube, Trivy, Ollama, LangChain and ChromaDB are not included as guessed base RPMs; add them only through a separately approved, version-pinned lab installer when the curriculum requires them.

## One consolidated two-node setup script

`NextGen-LocalLab-ClusterSetup-v322.sh` is the single Bash script for configuring a master/slave pair. Run it **on the master Rocky Linux 10 VM** as the normal `nextgen` user. It reads the adjacent manifest template, installs the selected course's minimal manifest packages on the master and on the slave, additionally installs `maven` and `java-17-openjdk` on the slave only, ensures SSH service readiness, establishes a dedicated master-to-slave Ed25519 key using `ssh-copy-id`, records node roles and course metadata, and verifies non-interactive SSH access. The master does not receive these two slave-only additions unless they are already part of its course manifest. It does not create VMs; both Rocky Linux 10 VMs must already exist and be reachable. The slave SSH account must have passwordless sudo after initial login. `ssh-copy-id` may prompt once for the slave account password; the script does not store it.

### Run from the Student Portal

From the master VM terminal, download both canonical files from the deployment folder and run the script:

```bash
curl -fsSLO https://nextgendevsecops.in/deploy/local-lab-windows-runner/NextGen-LocalLab-ClusterSetup-v322.sh
curl -fsSLO https://nextgendevsecops.in/deploy/local-lab-windows-runner/manifest-template-v322.json
chmod 700 NextGen-LocalLab-ClusterSetup-v322.sh
./NextGen-LocalLab-ClusterSetup-v322.sh
```

The script interactively asks for the course and slave VM address. For a non-interactive run:

```bash
./NextGen-LocalLab-ClusterSetup-v322.sh \
  --course devops \
  --slave-host 192.0.2.20 \
  --slave-user nextgen
```

Supported course keys: `devops`, `devsecops_practitioner`, `advanced_devsecops`, `genai_llm_practitioner`, `ai_powered_devsecops`.

### Validation-only mode

`Validate-Rocky10-CoursePackages-v322.sh` remains available to check package availability without installing packages:

```bash
sudo bash Validate-Rocky10-CoursePackages-v322.sh \
  --manifest ./manifest-template-v322.json --all \
  --report ./nextgen-rpm-availability-report.json
```

## Important architecture boundary

The existing Windows runner still provisions one persistent guest VM per Local Lab job. The new Bash script configures a pair of already-provisioned VMs; it does not silently create the second VM or change the backend job schema. Full two-VM provisioning from one Admin Portal approval requires a separate coordinated lifecycle change (two VM IDs, two disks/ports/SSH keys, combined resource preflight, cleanup/recovery and paired health/completion reporting). Do not claim a two-VM job is fully provisioned until that lifecycle is implemented and tested.

## Deployment safeguards

- Keep `LOCAL_LAB_INSTALLER_ENABLED=false` and `LOCAL_LAB_EXECUTOR_V1_READY=false` until end-to-end acceptance.
- Never share signing keys, service-role keys, enrollment tokens or private SSH keys.
- Existing VMs and disks are not deleted or modified by this script.
