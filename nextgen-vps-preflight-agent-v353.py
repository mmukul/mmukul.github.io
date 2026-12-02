#!/usr/bin/env python3
"""NextGen VPS host preflight pull agent v353. Read-only checks; no provisioning or mutation."""
import json, os, platform, socket, subprocess, time, urllib.request, urllib.error
URL=os.environ.get("NEXTGEN_AGENT_URL","").rstrip("/")
TOKEN=os.environ.get("NEXTGEN_AGENT_TOKEN","")
AGENT_ID=os.environ.get("NEXTGEN_AGENT_ID",socket.gethostname())
INTERVAL=max(10,int(os.environ.get("NEXTGEN_AGENT_POLL_SECONDS","20")))
DOMAIN=os.environ.get("NEXTGEN_LAB_DOMAIN","labs.nextgendevsecops.in")
EXPECTED_IP=os.environ.get("NEXTGEN_AGENT_PUBLIC_IP",os.environ.get("NEXTGEN_EXPECTED_PUBLIC_IP","")).strip()

def api(payload):
 data=json.dumps(payload).encode();req=urllib.request.Request(URL+"/functions/v1/lab-host-agent",data=data,headers={"Content-Type":"application/json","x-nextgen-agent-token":TOKEN},method="POST")
 with urllib.request.urlopen(req,timeout=25) as r:return json.loads(r.read().decode())
def run(cmd,timeout=8):
 try:return subprocess.run(cmd,shell=True,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=timeout).stdout.strip()
 except Exception as e:return ""
def check(id,ok,msg):return {"id":id,"status":"passed" if ok else "failed","message":msg[:500]}
def build_report():
 osrel=run("cat /etc/os-release") or platform.platform();kernel=platform.release();mem=run("awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo");disk=run("df -Pm / | tail -1");cpu=run("getconf _NPROCESSORS_ONLN");
 osok=("rocky" in osrel.lower() or "rhel" in osrel.lower())
 sshd=run("systemctl is-active sshd 2>/dev/null");docker=run("docker info --format '{{.ServerVersion}}' 2>/dev/null");k3s=run("kubectl get --raw=/readyz 2>/dev/null") or run("KUBECONFIG=/etc/rancher/k3s/k3s.yaml kubectl get --raw=/readyz 2>/dev/null");storage=run("KUBECONFIG=/etc/rancher/k3s/k3s.yaml kubectl get storageclass 2>/dev/null");ports=run("ss -lnt 2>/dev/null | awk 'NR>1 {print $4}' | grep -E ':(80|443|6443)( |$)' | tr '\n' ' '");
 checks=[check("os",osok,osrel[:400]),check("resources",bool(cpu and mem and disk),f"CPU: {cpu or 'unknown'}; RAM: {mem or 'unknown'} MiB; root disk: {disk or 'unknown'}"),check("ssh",sshd=="active",f"sshd service: {sshd or 'unknown'}"),check("docker",bool(docker),f"Docker server version: {docker or 'unavailable'}"),check("k3s", "ok" in k3s.lower(),f"K3s API readiness: {k3s or 'unavailable'}"),check("storage",bool(storage and "local-path" in storage),storage or "No Kubernetes StorageClass could be read."),check("firewall",bool(ports),f"Observed listener ports: {ports or '80/443/6443 not detected'}")]
 dns=run(f"getent ahostsv4 {DOMAIN} | awk '{{print $1}}' | sort -u");dnsips=sorted(set(dns.split()));dnsok=bool(dnsips) and (not EXPECTED_IP or EXPECTED_IP in dnsips)
 https="";httpsok=False
 try:
  req=urllib.request.Request("https://"+DOMAIN,headers={"User-Agent":"NextGen-Preflight/353"});
  with urllib.request.urlopen(req,timeout=10) as r:https=str(r.status);httpsok=200<=r.status<500
 except Exception as e:https=str(e)[:250]
 traefik=run("KUBECONFIG=/etc/rancher/k3s/k3s.yaml kubectl -n kube-system get deploy traefik -o jsonpath='{.status.availableReplicas}' 2>/dev/null");ingress=run("KUBECONFIG=/etc/rancher/k3s/k3s.yaml kubectl get ingressclass traefik -o name 2>/dev/null");tlsok=bool(traefik and traefik.isdigit() and int(traefik)>0 and ingress)
 checks.append(check("traefik_tls",tlsok,f"Traefik available replicas: {traefik or 'unknown'}; IngressClass traefik: {'present' if ingress else 'missing'}. Certificate is additionally validated by HTTPS probe."))
 checks.append(check("dns_https",dnsok and httpsok,f"DNS {DOMAIN}: {', '.join(dnsips) or 'no A record'}; expected IP: {EXPECTED_IP or 'not configured'}; HTTPS: {https}"))
 return {"schema_version":1,"agent_version":"v353","hostname":socket.gethostname(),"os":osrel[:500],"kernel":kernel,"public_ip":EXPECTED_IP,"private_ip":"","read_only":True,"checks":checks}
def main():
 if not URL.startswith("https://") or len(TOKEN)<32:raise SystemExit("Configure HTTPS NEXTGEN_AGENT_URL and a 32+ character NEXTGEN_AGENT_TOKEN")
 if not EXPECTED_IP or len(EXPECTED_IP.split("."))!=4:raise SystemExit("Configure NEXTGEN_AGENT_PUBLIC_IP with this VPS public IPv4 address")
 identity={"agent_id":AGENT_ID,"public_ip":EXPECTED_IP,"hostname":socket.gethostname(),"agent_version":"v353"}
 while True:
  try:
   result=api({"action":"poll",**identity});job=result.get("job")
   if job:
    report=build_report();posted=api({"action":"report",**identity,"job_id":job["id"],"report":report});print(json.dumps(posted),flush=True)
  except Exception as e:print(f"agent error: {e}",flush=True)
  time.sleep(INTERVAL)
if __name__=="__main__":main()
