# Local Lab Windows Runner (deployment/operator files)

This folder is retained for existing deployment and operator workflows.

- `NextGen-LocalLabRunner.ps1` is synchronized from the canonical installer resource at `installer/NextGen.LocalLab.Setup/Resources/NextGen-LocalLabRunner.ps1`.
- `course-resource-profiles.json` contains course VM sizing profiles.
- `manifest-template.json` is the deployment manifest template.
- `NextGen-LocalLab-ClusterSetup.sh` contains the existing cluster setup helper.

Students do not download or run these files separately. The student receives only `NextGen-LocalLab-Setup.exe`, which embeds its runner and course profiles.

When changing the runner, update the canonical installer resource first, then synchronize this deployment copy before packaging.
