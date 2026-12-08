#!/usr/bin/env bash
# NextGen v374: configure a two-node Rocky Linux 10 master/slave course lab.
# Run this script ON THE MASTER node as the normal lab user (for example: nextgen).
# It installs only the selected course's minimal RPMs on both nodes, establishes
# master -> slave SSH key access, records node roles, and verifies connectivity.
set -Eeuo pipefail

SCRIPT_VERSION="v374"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="${SCRIPT_DIR}/manifest-template-v374.json"
COURSE=""
SLAVE_HOST=""
SLAVE_USER="nextgen"
SLAVE_NAME="nextgen-slave"
MASTER_NAME="nextgen-master"
SSH_PORT="22"
# Additional build/runtime tooling installed on SLAVE nodes only.
# The master keeps the course-minimal package set from the signed manifest.
SLAVE_EXTRA_PACKAGES=("maven" "java-17-openjdk")

usage() {
 cat <<'USAGE'
NextGen two-node Local Lab setup (run on the MASTER Rocky Linux VM)

Usage:
  ./NextGen-LocalLab-ClusterSetup-v374.sh [options]

Options:
  --course KEY       devops | devsecops_practitioner | advanced_devsecops |
                     genai_llm_practitioner | ai_powered_devsecops
  --slave-host HOST  Slave VM IP address or DNS name
  --slave-user USER  SSH account on slave (default: nextgen)
  --slave-name NAME  Slave hostname alias (default: nextgen-slave)
  --master-name NAME Master hostname alias (default: nextgen-master)
  --ssh-port PORT    Slave SSH port (default: 22)
  --manifest PATH    Package policy JSON (default: sibling manifest-template-v374.json)
  -h, --help         Show help

If --course or --slave-host is omitted, the script prompts for it.
The script uses ssh-copy-id interactively for first-time master-to-slave trust;
it never accepts or stores an SSH password in an argument or file.
USAGE
}

while (($#)); do
 case "$1" in
  --course) COURSE="${2:?Missing course key}"; shift 2 ;;
  --slave-host) SLAVE_HOST="${2:?Missing slave host}"; shift 2 ;;
  --slave-user) SLAVE_USER="${2:?Missing slave user}"; shift 2 ;;
  --slave-name) SLAVE_NAME="${2:?Missing slave name}"; shift 2 ;;
  --master-name) MASTER_NAME="${2:?Missing master name}"; shift 2 ;;
  --ssh-port) SSH_PORT="${2:?Missing SSH port}"; shift 2 ;;
  --manifest) MANIFEST="${2:?Missing manifest path}"; shift 2 ;;
  -h|--help) usage; exit 0 ;;
  *) echo "ERROR: Unknown argument: $1" >&2; usage >&2; exit 2 ;;
 esac
done

if [[ -z "$COURSE" ]]; then
 echo "Select course:"
 select choice in devops devsecops_practitioner advanced_devsecops genai_llm_practitioner ai_powered_devsecops; do
  case "$choice" in devops|devsecops_practitioner|advanced_devsecops|genai_llm_practitioner|ai_powered_devsecops) COURSE="$choice"; break;; *) echo "Choose a listed course.";; esac
 done
fi
if [[ -z "$SLAVE_HOST" ]]; then read -r -p "Enter the SLAVE VM IP address or DNS name: " SLAVE_HOST; fi
[[ -n "$SLAVE_HOST" ]] || { echo "ERROR: Slave host is required." >&2; exit 2; }
[[ "$SLAVE_USER" =~ ^[a-z_][a-z0-9_-]*\$?$ ]] || { echo "ERROR: Invalid slave SSH username." >&2; exit 2; }
[[ "$SLAVE_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9.-]{0,62}$ && "$MASTER_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9.-]{0,62}$ ]] || { echo "ERROR: Invalid node hostname alias." >&2; exit 2; }
[[ "$SLAVE_HOST" =~ ^[A-Za-z0-9][A-Za-z0-9.:-]*$ ]] || { echo "ERROR: Slave host must be an IP address or DNS hostname." >&2; exit 2; }
[[ "$SLAVE_HOST" != "localhost" && "$SLAVE_HOST" != "127.0.0.1" && "$SLAVE_HOST" != "::1" ]] || { echo "ERROR: Slave host must identify a separate VM." >&2; exit 2; }
[[ "$SSH_PORT" =~ ^[0-9]{1,5}$ ]] && ((SSH_PORT>=1 && SSH_PORT<=65535)) || { echo "ERROR: Invalid SSH port." >&2; exit 2; }
[[ -r "$MANIFEST" ]] || { echo "ERROR: Package policy JSON not found: $MANIFEST" >&2; echo "Download manifest-template-v374.json beside this script or use --manifest." >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 is required to read the manifest safely." >&2; exit 3; }
command -v ssh >/dev/null 2>&1 || { echo "ERROR: OpenSSH client is required on the master." >&2; exit 3; }
command -v ssh-keygen >/dev/null 2>&1 || { echo "ERROR: ssh-keygen is required on the master." >&2; exit 3; }
command -v ssh-copy-id >/dev/null 2>&1 || { echo "ERROR: ssh-copy-id is required; install openssh-clients." >&2; exit 3; }
command -v sudo >/dev/null 2>&1 || { echo "ERROR: sudo is required." >&2; exit 3; }
[[ -r /etc/rocky-release ]] && grep -Eq '^Rocky Linux release 10(\.|[[:space:]])' /etc/rocky-release || { echo "ERROR: Run this script on the MASTER Rocky Linux 10 VM." >&2; exit 3; }

# Extract only strict RPM identifiers from JSON; never eval JSON as shell.
mapfile -t PACKAGES < <(python3 - "$MANIFEST" "$COURSE" <<'PYJSON'
import json,re,sys
path,key=sys.argv[1:]
with open(path,encoding='utf-8') as f: data=json.load(f)
items=data.get('guest_packages_by_course',{}).get(key)
if not isinstance(items,list) or not items or len(items)>20: raise SystemExit('Missing/invalid package list for '+key)
seen=set()
for p in items:
 if not isinstance(p,str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}',p): raise SystemExit('Invalid RPM identifier')
 if p in seen: raise SystemExit('Duplicate RPM identifier: '+p)
 seen.add(p); print(p)
PYJSON
)
((${#PACKAGES[@]} > 0)) || { echo "ERROR: No valid packages found for $COURSE." >&2; exit 4; }

SSH_OPTS=(-p "$SSH_PORT" -o ConnectTimeout=12 -o ServerAliveInterval=15 -o ServerAliveCountMax=3)
REMOTE="${SLAVE_USER}@${SLAVE_HOST}"

install_local() {
 echo "[MASTER] Installing minimal packages: ${PACKAGES[*]}"
 sudo dnf -y --setopt=install_weak_deps=False install "${PACKAGES[@]}" openssh-clients
 sudo systemctl enable --now sshd
 for p in "${PACKAGES[@]}"; do rpm -q "$p" >/dev/null || { echo "[MASTER] Missing RPM after install: $p" >&2; return 1; }; done
}

install_remote() {
 local quoted="" p
 local -a slave_packages=("${PACKAGES[@]}" "${SLAVE_EXTRA_PACKAGES[@]}")
 for p in "${slave_packages[@]}"; do quoted+=" $(printf '%q' "$p")"; done
 echo "[SLAVE] Installing course packages: ${PACKAGES[*]}"
 echo "[SLAVE] Installing additional build/runtime packages: ${SLAVE_EXTRA_PACKAGES[*]}"
 ssh -p "$SSH_PORT" -o ConnectTimeout=12 "${REMOTE}" \
  "sudo -n dnf -y --setopt=install_weak_deps=False install${quoted} && sudo -n systemctl enable --now sshd && for p in${quoted}; do rpm -q \"\$p\" >/dev/null || exit 41; done"
}

write_node_metadata_local() {
 local master_ip
 master_ip="$(hostname -I | awk '{print $1}')"
 [[ -n "$master_ip" ]] || { echo "ERROR: Could not determine master IP." >&2; return 1; }
 if ! grep -Eq "[[:space:]]${MASTER_NAME}([[:space:]]|$)" /etc/hosts; then printf '%s %s %s\n' "$master_ip" "$MASTER_NAME" "${MASTER_NAME}.local" | sudo tee -a /etc/hosts >/dev/null; fi
 printf '%s\n' 'role=master' "course=$COURSE" "peer=$SLAVE_NAME" "peer_host=$SLAVE_HOST" | sudo tee /etc/nextgen-local-lab-node.conf >/dev/null
 sudo chmod 0644 /etc/nextgen-local-lab-node.conf
}

write_node_metadata_remote() {
 local master_ip
 master_ip="$(hostname -I | awk '{print $1}')"
 [[ -n "$master_ip" ]] || { echo "ERROR: Could not determine master IP." >&2; return 1; }
 ssh -p "$SSH_PORT" "${REMOTE}" \
  "printf '%s %s %s\\n' '$master_ip' '$MASTER_NAME' '${MASTER_NAME}.local' | sudo tee -a /etc/hosts >/dev/null; printf '%s\\n' 'role=slave' 'course=$COURSE' 'peer=$MASTER_NAME' 'peer_host=$master_ip' | sudo tee /etc/nextgen-local-lab-node.conf >/dev/null; sudo chmod 0644 /etc/nextgen-local-lab-node.conf"
}

install_local
# Verify that the slave is reachable before changing its configuration.
ssh "${SSH_OPTS[@]}" "${REMOTE}" 'test -r /etc/rocky-release && grep -Eq "^Rocky Linux release 10(\\.|[[:space:]])" /etc/rocky-release && sudo -n true' || {
 echo "ERROR: Slave preflight failed. Ensure it is Rocky Linux 10, sshd is active, and the selected SSH user has passwordless sudo. No slave packages were installed." >&2; exit 5;
}
install_remote

# Establish a dedicated master->slave key. Existing keys are preserved.
mkdir -p "$HOME/.ssh"; chmod 0700 "$HOME/.ssh"
MASTER_KEY="$HOME/.ssh/nextgen_local_lab_master_ed25519"
if [[ ! -s "$MASTER_KEY" || ! -s "$MASTER_KEY.pub" ]]; then
 ssh-keygen -q -t ed25519 -N '' -C "nextgen-${COURSE}-master" -f "$MASTER_KEY"
fi
# Initial password prompt is handled by ssh-copy-id; no password is stored.
ssh-copy-id -i "${MASTER_KEY}.pub" -p "$SSH_PORT" "${REMOTE}"

MASTER_IP="$(hostname -I | awk '{print $1}')"
[[ -n "$MASTER_IP" ]] || { echo "ERROR: Could not determine master IP." >&2; exit 6; }
write_node_metadata_local
ssh -p "$SSH_PORT" "${REMOTE}" \
 "printf '%s %s %s\\n' '$MASTER_IP' '$MASTER_NAME' '${MASTER_NAME}.local' | sudo tee -a /etc/hosts >/dev/null; printf '%s\\n' 'role=slave' 'course=$COURSE' 'peer=$MASTER_NAME' 'peer_host=$MASTER_IP' | sudo tee /etc/nextgen-local-lab-node.conf >/dev/null; sudo chmod 0644 /etc/nextgen-local-lab-node.conf"
SLAVE_IP="$(getent ahostsv4 "$SLAVE_HOST" | awk 'NR==1{print $1}')"
[[ -n "$SLAVE_IP" ]] || { echo "ERROR: Could not resolve slave host to IPv4." >&2; exit 6; }
if ! grep -Eq "[[:space:]]${SLAVE_NAME}([[:space:]]|$)" /etc/hosts; then printf '%s %s %s\n' "$SLAVE_IP" "$SLAVE_NAME" "${SLAVE_NAME}.local" | sudo tee -a /etc/hosts >/dev/null; fi

# Persist an SSH alias without changing the user's existing SSH config.
SSH_CONFIG="$HOME/.ssh/config"
touch "$SSH_CONFIG"; chmod 0600 "$SSH_CONFIG"
if ! grep -q "^Host ${SLAVE_NAME}$" "$SSH_CONFIG"; then
 cat >> "$SSH_CONFIG" <<EOF

Host ${SLAVE_NAME}
  HostName ${SLAVE_HOST}
  User ${SLAVE_USER}
  Port ${SSH_PORT}
  IdentityFile ${MASTER_KEY}
  IdentitiesOnly yes
EOF
fi

# Confirm the master can now reach the slave non-interactively.
ssh -i "$MASTER_KEY" -p "$SSH_PORT" -o BatchMode=yes -o StrictHostKeyChecking=accept-new "${REMOTE}" \
 'grep -q "^Rocky Linux release 10" /etc/rocky-release && sudo -n true && test -r /etc/nextgen-local-lab-node.conf' 

printf '\nNEXTGEN TWO-NODE SETUP COMPLETE\n'
printf 'Course: %s\nMaster: %s (%s)\nSlave:  %s (%s)\nPackages: %s\n' "$COURSE" "$MASTER_NAME" "$MASTER_IP" "$SLAVE_NAME" "$SLAVE_HOST" "${PACKAGES[*]}"
printf 'Master SSH alias: ssh %s\n' "$SLAVE_NAME"
printf 'Node metadata: /etc/nextgen-local-lab-node.conf on both VMs\n'
