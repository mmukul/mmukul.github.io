// NextGen VPS preflight agent gateway. Set LAB_HOST_AGENT_TOKEN as an Edge Function secret.
// This endpoint accepts only the dedicated host-agent token; it never accepts user credentials.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store"}});
Deno.serve(async(req)=>{
  if(req.method!=="POST") return reply({success:false,error:"POST required"},405);
  const expected=Deno.env.get("LAB_HOST_AGENT_TOKEN")||"";
  const supplied=req.headers.get("x-lab-agent-token")||"";
  if(expected.length<32||supplied.length!==expected.length||!crypto.subtle) return reply({success:false,error:"Agent authentication failed"},401);
  const a=new TextEncoder().encode(expected),b=new TextEncoder().encode(supplied);
  const digestA=await crypto.subtle.digest("SHA-256",a),digestB=await crypto.subtle.digest("SHA-256",b);
  const da=new Uint8Array(digestA),db=new Uint8Array(digestB); let diff=0; for(let i=0;i<da.length;i++) diff|=da[i]^db[i];
  if(diff!==0) return reply({success:false,error:"Agent authentication failed"},401);
  const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!url||!key) return reply({success:false,error:"Server configuration unavailable"},503);
  const dbClient=createClient(url,key,{auth:{persistSession:false}});
  try {
    const body=await req.json(); const action=String(body?.action||"");
    if(action==="poll") {
      const hostId=String(body.host_id||"internal-lab-vps").slice(0,120);
      const fingerprint=String(body.config_fingerprint||"").slice(0,128);
      await dbClient.from("infrastructure_preflight_jobs").update({status:"queued",started_at:null}).eq("host_id",hostId).eq("status","running").lt("started_at",new Date(Date.now()-10*60*1000).toISOString());
      let {data:job,error}=await dbClient.from("infrastructure_preflight_jobs").select("id,host_id,job_type,requested_at").eq("host_id",hostId).eq("status","queued").order("requested_at").limit(1).maybeSingle();
      if(error) throw error;
      if(!job) {
        const {data:latest,error:latestError}=await dbClient.from("infrastructure_preflight_runs").select("id,created_at,summary").eq("scope","host").contains("summary",{host_id:hostId}).order("created_at",{ascending:false}).limit(1).maybeSingle();
        if(latestError) throw latestError;
        const stale=!latest||Date.now()-new Date(latest.created_at).getTime()>15*60*1000;
        const changed=Boolean(fingerprint)&&String(latest?.summary?.configuration_fingerprint||"")!==fingerprint;
        if(stale||changed) {
          const {data:created,error:createError}=await dbClient.from("infrastructure_preflight_jobs").insert({host_id:hostId,job_type:"preflight",status:"queued",requested_at:new Date().toISOString()}).select("id,host_id,job_type,requested_at").single();
          if(createError) throw createError;
          job=created;
        }
      }
      if(!job) return reply({success:true,job:null});
      const {data:claimed,error:claimError}=await dbClient.from("infrastructure_preflight_jobs").update({status:"running",started_at:new Date().toISOString()}).eq("id",job.id).eq("status","queued").select("id,host_id,job_type").maybeSingle();
      if(claimError) throw claimError;
      return reply({success:true,job:claimed||null});
    }
    if(action==="report") {
      const jobId=String(body.job_id||""); const report=body.report;
      if(!/^[0-9a-f-]{36}$/i.test(jobId)||!report||report.read_only!==true||!Array.isArray(report.checks)||report.checks.length<5||report.checks.length>80) return reply({success:false,error:"Invalid agent report"},400);
      const checks=report.checks.map((x:any)=>({id:String(x.id||"unknown").slice(0,80),status:["passed","failed","warning","review"].includes(x.status)?x.status:"review",message:String(x.message||"").slice(0,500)}));
      const mandatory=["os","resources","ssh","docker","k3s","storage","firewall","dns","traefik","acme_resolver","certificate_storage","https_tls","https_response","educates_readiness"];
      const missing=mandatory.filter(id=>!checks.some((c:any)=>c.id===id));
      const blocked=missing.length>0||checks.some((c:any)=>c.status==="failed")||checks.some((c:any)=>mandatory.includes(c.id)&&c.status!=="passed");
      const status=blocked?"failed":checks.some((c:any)=>c.status==="warning"||c.status==="review")?"warning":"passed";
      const {data:job,error:jobError}=await dbClient.from("infrastructure_preflight_jobs").select("id,host_id,status").eq("id",jobId).single();
      if(jobError||!job||job.status!=="running"||String(report.host_id||"")!==String(job.host_id)) return reply({success:false,error:"Job not found or not running"},409);
      const {data:run,error:runError}=await dbClient.from("infrastructure_preflight_runs").insert({scope:"host",deployment_type:"shared",status,checks,summary:{host_id:job.host_id,hostname:String(report.hostname||"").slice(0,120),os:String(report.os||"").slice(0,200),public_ip:String(report.public_ip||"").slice(0,64),checker_version:String(report.checker_version||"unknown").slice(0,40),configuration_fingerprint:String(report.configuration_fingerprint||"").slice(0,128),automated:true,agent_reported_at:new Date().toISOString()}}).select("id,status,created_at").single();
      if(runError) throw runError;
      const {error:updateError}=await dbClient.from("infrastructure_preflight_jobs").update({status:"completed",completed_at:new Date().toISOString(),result:{run_id:run.id,status:run.status}}).eq("id",jobId);
      if(updateError) throw updateError;
      return reply({success:true,record:run,status});
    }
    return reply({success:false,error:"Unsupported agent action"},400);
  } catch(e) { return reply({success:false,error:e instanceof Error?e.message:"Agent request failed"},500); }
});
