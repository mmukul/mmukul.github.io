#!/usr/bin/env python3
"""NextGen DevSecOps AI VPS preflight agent (read-only).
Configure NEXTGEN_AGENT_URL, NEXTGEN_AGENT_TOKEN and NEXTGEN_HOST_ID in /etc/nextgen-lab-agent.env.
The agent polls for admin-requested jobs, runs read-only readiness checks, and performs Educates installation only for an explicit admin job after mandatory checks pass.
"""
import json, os, platform, shutil, socket, ssl, subprocess, time, urllib.request, urllib.error, hashlib
from datetime import datetime, timezone

URL=os.environ.get('NEXTGEN_AGENT_URL','').rstrip('/')
TOKEN=os.environ.get('NEXTGEN_AGENT_TOKEN','')
HOST_ID=os.environ.get('NEXTGEN_HOST_ID','internal-lab-vps')
DOMAIN=os.environ.get('NEXTGEN_LAB_DOMAIN','labs.nextgendevsecops.in')
EXPECTED_IP=os.environ.get('NEXTGEN_EXPECTED_PUBLIC_IP','')
EDUCATES_CONFIG=os.environ.get('NEXTGEN_EDUCATES_CONFIG','/tmp/educates-k3s-traefik.yaml')
EDUCATES_VERSION=os.environ.get('NEXTGEN_EDUCATES_VERSION','3.8.0')
POLL_SECONDS=max(10,int(os.environ.get('NEXTGEN_AGENT_POLL_SECONDS','30')))


def run(args, timeout=12):
    try:
        p=subprocess.run(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout, check=False)
        return p.returncode, (p.stdout or '').strip()[:1200]
    except Exception as e: return 127, str(e)[:500]

def add(checks, ident, ok, message, warning=False):
    checks.append({'id':ident,'status':'passed' if ok else ('warning' if warning else 'failed'),'message':str(message)[:500]})

def config_fingerprint():
    material='|'.join([HOST_ID,DOMAIN,EXPECTED_IP,EDUCATES_CONFIG,EDUCATES_VERSION])
    try:
        with open(EDUCATES_CONFIG,'rb') as f: material+='|'+hashlib.sha256(f.read()).hexdigest()
    except Exception: material+='|missing-config'
    return hashlib.sha256(material.encode()).hexdigest()

def collect():
    checks=[]
    rc,osrel=run(['bash','-lc','cat /etc/os-release 2>/dev/null | grep -E \'^(PRETTY_NAME|VERSION_ID)=\' | tr "\\n" " "'])
    os_ok=rc==0 and ('Rocky' in osrel or 'Red Hat' in osrel or 'AlmaLinux' in osrel)
    add(checks,'os',os_ok,osrel or platform.platform())
    rc,mem=run(['bash','-lc','awk \'/MemTotal:/{t=$2}/MemAvailable:/{a=$2}END{printf "RAM total %.1f GiB; available %.1f GiB",t/1048576,a/1048576}\' /proc/meminfo'])
    rc2,cpu=run(['bash','-lc','nproc'])
    rc3,disk=run(['bash','-lc','df -hP / | tail -1'])
    try:
        cpu_count=int(cpu.splitlines()[0])
        import re
        ram_match=re.search(r'RAM total ([0-9.]+) GiB',mem)
        ram_gib=float(ram_match.group(1)) if ram_match else 0
        avail_rc,avail=run(['bash','-lc',"df -BG --output=avail / | tail -1 | tr -dc '0-9'"])
        available_gib=int(avail) if avail else 0
        resources_ok=rc==0 and rc2==0 and rc3==0 and cpu_count>=2 and ram_gib>=6 and available_gib>=20
    except Exception: resources_ok=False
    add(checks,'resources',resources_ok,f'{cpu} vCPU; {mem}; root disk: {disk}; target: at least 2 vCPU, 6 GiB RAM and 20 GB root volume')
    rc,sshd=run(['bash','-lc','systemctl is-active sshd || systemctl is-active ssh'])
    add(checks,'ssh',rc==0 and sshd.strip()=='active',f'SSH daemon: {sshd or "not active"}')
    rc,docker=run(['docker','info','--format','{{.ServerVersion}}'],10)
    add(checks,'docker',rc==0,f'Docker Engine: {docker or "unavailable"}')
    rc,k3s=run(['kubectl','get','--raw=/readyz'],10)
    rc2,node=run(['kubectl','get','nodes','--no-headers'],10)
    add(checks,'k3s',rc==0 and 'ok' in k3s.lower() and rc2==0 and bool(node),f'API: {k3s}; nodes: {node}')
    rc,storage=run(['kubectl','get','storageclass','-o','custom-columns=NAME:.metadata.name,DEFAULT:.metadata.annotations.storageclass\\.kubernetes\\.io/is-default-class,PROVISIONER:.provisioner','--no-headers'],10)
    add(checks,'storage',rc==0 and bool(storage),storage or 'No Kubernetes StorageClass found')
    rc,ssh_listen=run(['bash','-lc','ss -lnt 2>/dev/null | awk \'NR>1{print $4}\' | grep -E \'(:22)$\' | sort -u'])
    svc_rc,traefik_ports=run(['kubectl','get','svc','traefik','-n','kube-system','-o','jsonpath={.spec.ports[*].port}'],10)
    exposed={int(x) for x in traefik_ports.split() if x.isdigit()}
    firewall_ok=rc==0 and bool(ssh_listen) and svc_rc==0 and {80,443}.issubset(exposed)
    add(checks,'firewall',firewall_ok,f'SSH listener: {ssh_listen or "missing"}; Traefik service ports: {traefik_ports or "unavailable"}')
    try:
        infos=socket.getaddrinfo(DOMAIN,443,type=socket.SOCK_STREAM)
        ips=sorted({x[4][0] for x in infos})
        dns_ok=bool(ips) and (not EXPECTED_IP or EXPECTED_IP in ips)
        add(checks,'dns',dns_ok,f'{DOMAIN} resolves to {", ".join(ips)}'+(f'; expected {EXPECTED_IP}' if EXPECTED_IP else ''))
    except Exception as e: add(checks,'dns',False,f'{DOMAIN} DNS lookup failed: {e}')
    rc,traefik=run(['kubectl','get','pods','-n','kube-system','-l','app.kubernetes.io/name=traefik','--no-headers'],10)
    rc2,ic=run(['kubectl','get','ingressclass','-o','custom-columns=NAME:.metadata.name,CONTROLLER:.spec.controller','--no-headers'],10)
    traefik_ok=rc==0 and bool(traefik) and rc2==0 and any(line.split()[0]=='traefik' for line in ic.splitlines() if line.split())
    add(checks,'traefik',traefik_ok,f'Traefik pods: {traefik or "not found"}; IngressClass: {ic or "not found"}')
    arg_rc,traefik_args=run(['kubectl','get','deployment','traefik','-n','kube-system','-o','jsonpath={.spec.template.spec.containers[0].args}'],10)
    resolver_ok=arg_rc==0 and 'certificatesresolvers' in traefik_args.lower() and 'acme' in traefik_args.lower()
    add(checks,'acme_resolver',resolver_ok,traefik_args or 'Traefik ACME certificate resolver arguments not found')
    pvc_rc,pvc=run(['kubectl','get','deployment','traefik','-n','kube-system','-o','jsonpath={.spec.template.spec.volumes[*].persistentVolumeClaim.claimName}'],10)
    host_rc,hostpath=run(['kubectl','get','deployment','traefik','-n','kube-system','-o','jsonpath={.spec.template.spec.volumes[*].hostPath.path}'],10)
    storage_ok=resolver_ok and ((pvc_rc==0 and bool(pvc)) or (host_rc==0 and bool(hostpath)))
    add(checks,'certificate_storage',storage_ok,f'PersistentVolumeClaim: {pvc or "none"}; hostPath: {hostpath or "none"}; ACME resolver storage must persist across pod restarts')
    try:
        ctx=ssl.create_default_context()
        with socket.create_connection((DOMAIN,443),timeout=6) as sock:
            with ctx.wrap_socket(sock,server_hostname=DOMAIN) as tls:
                cert=tls.getpeercert(); expiry=cert.get('notAfter','unknown')
                seconds_left=ssl.cert_time_to_seconds(expiry)-time.time() if expiry!='unknown' else -1
                valid=seconds_left>7*24*60*60
                add(checks,'https_tls',valid,f'TLS handshake for {DOMAIN}; certificate expires {expiry}; days remaining: {max(0,int(seconds_left//86400)) if seconds_left>0 else 0}')
        req=urllib.request.Request('https://'+DOMAIN+'/',headers={'User-Agent':'NextGen-VPS-Preflight/1.0'})
        with urllib.request.urlopen(req,timeout=8) as response: add(checks,'https_response',200<=response.status<400,f'HTTPS endpoint returned HTTP {response.status}')
    except Exception as e:
        if not any(x['id']=='https_tls' for x in checks): add(checks,'https_tls',False,f'HTTPS/TLS validation failed for {DOMAIN}: {e}')
        add(checks,'https_response',False,f'HTTPS response check failed for {DOMAIN}: {e}')
    rc,version=run(['educates','version'],8) if shutil.which('educates') else (127,'educates CLI not installed')
    config_ok=os.path.isfile(EDUCATES_CONFIG)
    dry_rc,dry_out=run(['educates','admin','platform','deploy','--config',EDUCATES_CONFIG,'--version',EDUCATES_VERSION,'--dry-run'],120) if rc==0 and config_ok else (127,'CLI or Educates configuration file unavailable')
    ready=rc==0 and config_ok and dry_rc==0
    config_state='present' if config_ok else 'missing'
    dry_state=dry_out or 'not successful'
    add(checks,'educates_readiness',ready,f'CLI: {version}; config: {EDUCATES_CONFIG} ({config_state}); dry-run: {dry_state}')
    rc2,ns=run(['kubectl','get','namespace','educates','-o','name'],8)
    rc,pods=run(['kubectl','get','pods','-n','educates','--no-headers'],8)
    installed=rc2==0 and bool(ns) and rc==0 and bool(pods) and all('Running' in x for x in pods.splitlines())
    add(checks,'educates_install_verify',installed,pods or 'Educates is not installed or its pods are not all Running',warning=not installed)
    ing_rc,ing=run(['kubectl','get','ingress','-A','-o','custom-columns=CLASS:.spec.ingressClassName,HOSTS:.spec.rules[*].host','--no-headers'],10)
    gateway_routes=[line for line in ing.splitlines() if DOMAIN in line and 'traefik' in line.lower()]
    gateway_ok=ing_rc==0 and bool(gateway_routes) and installed
    add(checks,'educates_gateway',gateway_ok,'; '.join(gateway_routes) if gateway_routes else f'No ready Educates ingress route for {DOMAIN} using Traefik was found',warning=not installed)
    return {'schema_version':1,'checker_version':'v316-agent-1.0','hostname':socket.gethostname(),'host_id':HOST_ID,'os':osrel,'public_ip':EXPECTED_IP,'read_only':True,'generated_at':datetime.now(timezone.utc).isoformat(),'configuration_fingerprint':config_fingerprint(),'checks':checks}

def post(payload):
    data=json.dumps(payload).encode()
    req=urllib.request.Request(URL, data=data, headers={'Content-Type':'application/json','x-lab-agent-token':TOKEN}, method='POST')
    with urllib.request.urlopen(req,timeout=20) as response: return json.loads(response.read().decode())

def main():
    if not URL or not TOKEN or len(TOKEN)<32:
        raise SystemExit('Set NEXTGEN_AGENT_URL and a 32+ character NEXTGEN_AGENT_TOKEN in the protected environment file.')
    while True:
        try:
            result=post({'action':'poll','host_id':HOST_ID,'config_fingerprint':config_fingerprint()})
            job=result.get('job')
            if job:
                report=collect()
                if job.get('job_type')=='educates_install':
                    required={'os','resources','ssh','docker','k3s','storage','firewall','dns','traefik','acme_resolver','certificate_storage','https_tls','https_response','educates_readiness'}
                    by_id={x['id']:x for x in report['checks']}
                    blockers=[x for x in required if x not in by_id or by_id[x]['status']!='passed']
                    if blockers:
                        report['checks'].append({'id':'educates_install','status':'failed','message':'Installation blocked; mandatory checks did not pass: '+', '.join(blockers)})
                    else:
                        install_rc,install_out=run(['educates','admin','platform','deploy','--config',EDUCATES_CONFIG,'--version',EDUCATES_VERSION,'--verbose'],1800)
                        report=collect()
                        report['checks'].append({'id':'educates_install','status':'passed' if install_rc==0 else 'failed','message':install_out or ('Educates installation command completed.' if install_rc==0 else 'Educates installation command failed.')})
                        verify=next((x for x in report['checks'] if x['id']=='educates_install_verify'),None)
                        if install_rc==0 and verify and verify['status']!='passed': verify['status']='failed'; verify['message']='Installer completed, but Educates pods did not all reach Running: '+verify['message']
                posted=post({'action':'report','job_id':job['id'],'report':report})
                print(json.dumps({'job_id':job['id'],'reported':posted.get('success'),'status':posted.get('status')}),flush=True)
        except Exception as e: print(f'Agent cycle failed: {e}',flush=True)
        time.sleep(POLL_SECONDS)

if __name__=='__main__': main()
