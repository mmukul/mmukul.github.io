#!/usr/bin/env python3
"""NextGen Infrastructure Host Preflight v319 — read-only Rocky/RHEL Linux checker.
Run as root: python3 nextgen-host-preflight-v319.py --output host-preflight.json
It does not install packages, change firewall rules, restart services, or modify K3s.
"""
import argparse, datetime, json, os, platform, re, shutil, socket, subprocess
from pathlib import Path

def run(cmd, timeout=8):
    try:
        p=subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=timeout,check=False)
        return p.returncode,p.stdout.strip()
    except Exception as e: return 127,str(e)

def check(cid, status, message): return {"id":cid,"status":status,"message":message[:500]}
def command_exists(x): return shutil.which(x) is not None

def main():
    ap=argparse.ArgumentParser(); ap.add_argument('--output',default='nextgen-host-preflight-v319.json'); args=ap.parse_args()
    checks=[]
    rc,osrel=run(['bash','-lc','cat /etc/os-release | grep -E \'^(PRETTY_NAME|ID|VERSION_ID)=\''])
    os_ok=rc==0 and ('rocky' in osrel.lower() or 'rhel' in osrel.lower() or 'almalinux' in osrel.lower())
    checks.append(check('os','passed' if os_ok else 'failed',osrel or 'Unable to identify supported RHEL-family OS.'))
    rc,mem=run(['bash','-lc',"awk '/MemTotal/ {print $2}' /proc/meminfo"]); ram=int(mem or 0)//1024
    rc2,disk=run(['bash','-lc',"df -Pk / | awk 'NR==2 {print $4}'"]); free_kb=int(disk or 0); free_gb=free_kb//1024//1024
    cpu=os.cpu_count() or 0
    resource_ok=cpu>=2 and ram>=4 and free_gb>=20
    checks.append(check('resources','passed' if resource_ok else 'failed',f'CPU={cpu}; RAM={ram} MiB; root free={free_gb} GiB; pilot minimum is 2 vCPU, 4 GiB RAM, 20 GiB free.'))
    rc,sshd=run(['bash','-lc',"sshd -T 2>/dev/null | grep -E '^(permitrootlogin|pubkeyauthentication|passwordauthentication) '"])
    ssh_ok=rc==0 and 'pubkeyauthentication yes' in sshd.lower() and 'passwordauthentication no' in sshd.lower() and 'permitrootlogin no' in sshd.lower()
    checks.append(check('ssh','passed' if ssh_ok else 'failed',sshd or 'Unable to validate effective SSH configuration; require public-key auth, password auth disabled, and root login disabled.'))
    rc,ip=run(['bash','-lc','ip -br addr']); rc2,routes=run(['bash','-lc','ip route'])
    priv=bool(re.search(r'\b10\.\d+\.\d+\.\d+/',ip)); pub=bool(re.search(r'\b(?:\d{1,3}\.){3}\d{1,3}/',ip))
    checks.append(check('network','passed' if rc==0 and rc2==0 and priv and pub else 'failed',f'Interfaces:\n{ip}\nRoutes:\n{routes}'))
    rc,kver=run(['k3s','--version']) if command_exists('k3s') else (127,'K3s not installed')
    if rc==0:
        rcn,node=run(['kubectl','get','nodes','--no-headers']); k_ok=rcn==0 and ' Ready ' in f' {node} '
        checks.append(check('k3s','passed' if k_ok else 'failed',f'{kver}; nodes: {node}'))
    else: checks.append(check('k3s','passed','K3s is not installed; host is eligible for an approved K3s bootstrap after the remaining checks pass.'))
    rc,docker=run(['docker','info','--format','{{.ServerVersion}}']) if command_exists('docker') else (127,'Docker not installed')
    docker_ok=rc==0
    checks.append(check('docker','passed',f'Docker Engine: {docker if docker_ok else "not installed; host is eligible for an approved Docker bootstrap"}'))
    rc,fw=run(['bash','-lc','if command -v firewall-cmd >/dev/null 2>&1; then firewall-cmd --state; firewall-cmd --list-all; elif command -v nft >/dev/null 2>&1; then nft list ruleset; else echo NO_HOST_FIREWALL; fi'])
    fw_ok=rc==0 and 'NO_HOST_FIREWALL' not in fw and not re.search(r'chain input\s*\{[^}]*policy accept',fw,re.I|re.S)
    checks.append(check('firewall','passed' if fw_ok else 'failed',fw[:450] or 'Host firewall could not be verified; default-accept INPUT is not acceptable.'))
    rc,listeners=run(['bash','-lc','ss -lntup'])
    # Preserve R1Soft and report Cockpit / unknown services for review; never stop services.
    services=[]
    if 'r1soft' in listeners.lower() or ':1167' in listeners: services.append('R1Soft CDP detected: preserve provider backup agent.')
    if ':9090' in listeners: services.append('Cockpit listener detected: verify provider dependency and restrict/disable only with approval.')
    checks.append(check('services','warning' if services else 'passed',('; '.join(services) if services else 'No known provider-managed listener requiring review detected.')+'\n'+listeners[:300]))
    rc,selinux=run(['getenforce']) if command_exists('getenforce') else (127,'getenforce unavailable')
    checks.append(check('selinux','warning' if selinux.lower()=='disabled' else ('passed' if rc==0 else 'warning'),f'SELinux: {selinux}. Do not change enforcement mode automatically.'))
    rc,updates=run(['bash','-lc','dnf -q check-update 2>/dev/null | head -20'],timeout=20)
    checks.append(check('updates','warning' if updates else 'passed',f'Pending package updates (review and schedule maintenance): {updates[:350]}' if updates else 'No pending updates reported.'))
    hostname=socket.gethostname(); _,osname=run(['bash','-lc','grep PRETTY_NAME /etc/os-release | cut -d= -f2- | tr -d \'"\'']); _,kernel=run(['uname','-r']); _,pubip=run(['bash','-lc',"ip -4 -o addr show scope global | awk '$2 !~ /lo/ {print $4}' | tail -1 | cut -d/ -f1"]); _,privip=run(['bash','-lc',"ip -4 -o addr show | awk '$4 ~ /^10\\./ {print $4}' | head -1 | cut -d/ -f1"])
    report={"schema_version":1,"checker_version":"v319.1","generated_at":datetime.datetime.now(datetime.timezone.utc).isoformat(),"hostname":hostname,"os":osname,"kernel":kernel,"public_ip":pubip,"private_ip":privip,"read_only":True,"checks":checks}
    Path(args.output).write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps({"output":args.output,"checks":len(checks),"passed":sum(x['status']=='passed' for x in checks),"failed":sum(x['status']=='failed' for x in checks),"review":sum(x['status']=='review' for x in checks)},indent=2))
    return 0
if __name__=='__main__': raise SystemExit(main())
