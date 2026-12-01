// NextGen authenticated VPS pull agent API v353. Configure LAB_HOST_AGENT_TOKEN server-side.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"content-type,x-nextgen-agent-token","Access-Control-Allow-Methods":"POST,OPTIONS"};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
function constantTimeEqual(a:string,b:string){if(a.length!==b.length)return false;let out=0;for(let i=0;i<a.length;i++)out|=a.charCodeAt(i)^b.charCodeAt(i);return out===0;}
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({success:false,error:"Method not allowed"},405);
 const expected=Deno.env.get("LAB_HOST_AGENT_TOKEN")||"",supplied=req.headers.get("x-nextgen-agent-token")||"";
 if(expected.length<32||!constantTimeEqual(expected,supplied))return json({success:false,error:"Agent authentication failed"},401);
 const url=Deno.env.get("SUPABASE_URL")||"",key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";if(!url||!key)return json({success:false,error:"Server configuration incomplete"},503);
 const db=createClient(url,key,{auth:{persistSession:false}});
 try{
  const body=await req.json(),action=String(body.action||""),agentId=String(body.agent_id||"").slice(0,120),publicIp=String(body.public_ip||"").trim(),hostname=String(body.hostname||"").slice(0,120),version=String(body.agent_version||"v353").slice(0,40);
  if(!agentId||!/^[A-Za-z0-9._:-]{1,120}$/.test(agentId))return json({success:false,error:"A valid agent_id is required"},400);
  if(!publicIp||!/^\d{1,3}(\.\d{1,3}){3}$/.test(publicIp))return json({success:false,error:"Agent must be configured with its target public IPv4 address"},400);
  const heartbeat={agent_id:agentId,hostname,public_ip:publicIp,agent_version:version,last_seen_at:new Date().toISOString(),status:"online",last_error:null};
  if(action==="heartbeat"){
   const {error}=await db.from("infrastructure_host_preflight_agents").upsert(heartbeat,{onConflict:"agent_id"});if(error)throw error;
   return json({success:true,status:"online",heartbeat_at:heartbeat.last_seen_at});
  }
  if(action==="poll"){
   const {error:hbError}=await db.from("infrastructure_host_preflight_agents").upsert(heartbeat,{onConflict:"agent_id"});if(hbError)throw hbError;
   const {data:jobs,error}=await db.from("infrastructure_host_preflight_jobs").select("id,target,created_at").eq("status","queued").order("created_at",{ascending:true}).limit(20);
   if(error)throw error;
   const job=(jobs||[]).find((j:any)=>String(j.target?.public_ip||"")===publicIp);
   if(!job)return json({success:true,job:null,status:"online",message:"Agent connected; no queued job targets this VPS."});
   const {data:claimed,error:claimError}=await db.from("infrastructure_host_preflight_jobs").update({status:"leased",agent_id:agentId,leased_at:new Date().toISOString(),updated_at:new Date().toISOString(),message:"Matching VPS agent is running read-only checks."}).eq("id",job.id).eq("status","queued").select("id,target,created_at").maybeSingle();
   if(claimError)throw claimError;
   return json({success:true,job:claimed||null,status:"online"});
  }
  if(action==="report"){
   const jobId=String(body.job_id||""),report=body.report;
   if(!jobId||!report||report.read_only!==true||report.schema_version!==1||!Array.isArray(report.checks)||report.checks.length<7||report.checks.length>100)return json({success:false,error:"Invalid host report"},400);
   const {data:job,error:jobError}=await db.from("infrastructure_host_preflight_jobs").select("id,status,agent_id,target").eq("id",jobId).single();
   if(jobError||!job||job.status!=="leased"||job.agent_id!==agentId)return json({success:false,error:"Job is not leased to this agent"},409);
   if(String(job.target?.public_ip||"")!==publicIp||String(report.public_ip||"")!==publicIp)return json({success:false,error:"Reported VPS identity does not match the requested target public IP"},409);
   const checks=report.checks.map((x:any)=>({id:String(x.id||"unknown").slice(0,80),status:["passed","failed","warning","review"].includes(x.status)?x.status:"review",message:String(x.message||"").slice(0,500)}));
   const required=["os","resources","ssh","docker","k3s","storage","firewall","traefik_tls","dns_https"],byId=new Map(checks.map((x:any)=>[x.id,x]));
   const missing=required.filter(id=>!byId.has(id)),failed=missing.length>0||required.some(id=>byId.get(id)?.status!=="passed"),status=failed?"failed":"passed";
   const summary={hostname:String(report.hostname||"").slice(0,120),os:String(report.os||"").slice(0,200),kernel:String(report.kernel||"").slice(0,120),public_ip:publicIp,private_ip:String(report.private_ip||"").slice(0,64),agent_id:agentId,agent_version:version,read_only:true};
   const {data:run,error:runError}=await db.from("infrastructure_preflight_runs").insert({scope:"host",deployment_type:"shared",status,checks,summary,executed_by:null}).select("id,status,created_at").single();if(runError)throw runError;
   const message=status==="passed"?"Automatic host preflight passed for the matched VPS.":`Automatic host preflight failed: ${missing.length?`missing checks ${missing.join(", ")}; `:""}review failed checks.`;
   const {error:updateError}=await db.from("infrastructure_host_preflight_jobs").update({status:failed?"failed":"completed",message,report_summary:summary,updated_at:new Date().toISOString(),completed_at:new Date().toISOString(),last_error:failed?message:null}).eq("id",jobId);if(updateError)throw updateError;
   await db.from("infrastructure_host_preflight_agents").upsert({...heartbeat,last_error:failed?message:null},{onConflict:"agent_id"});
   return json({success:true,status,run,message});
  }
  return json({success:false,error:"Unsupported agent action"},400);
 }catch(error){return json({success:false,error:error instanceof Error?error.message:"Agent request failed"},500);}
});
