// NextGen authenticated VPS pull agent API v352. Configure LAB_HOST_AGENT_TOKEN server-side.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"content-type,x-nextgen-agent-token","Access-Control-Allow-Methods":"POST,OPTIONS"};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
function constantTimeEqual(a:string,b:string){if(a.length!==b.length)return false;let out=0;for(let i=0;i<a.length;i++)out|=a.charCodeAt(i)^b.charCodeAt(i);return out===0;}
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({success:false,error:"Method not allowed"},405);
 const expected=Deno.env.get("LAB_HOST_AGENT_TOKEN")||"";const supplied=req.headers.get("x-nextgen-agent-token")||"";
 if(expected.length<32||!constantTimeEqual(expected,supplied))return json({success:false,error:"Agent authentication failed"},401);
 const url=Deno.env.get("SUPABASE_URL")||"",key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";if(!url||!key)return json({success:false,error:"Server configuration incomplete"},503);
 const db=createClient(url,key,{auth:{persistSession:false}});
 try{
  const body=await req.json();const action=String(body.action||"");const agentId=String(body.agent_id||"").slice(0,120);
  if(!agentId)return json({success:false,error:"agent_id is required"},400);
  if(action==="poll"){
   const {data:job,error}=await db.from("infrastructure_host_preflight_jobs").select("id,target,created_at").eq("status","queued").order("created_at",{ascending:true}).limit(1).maybeSingle();
   if(error)throw error;if(!job)return json({success:true,job:null});
   const {data:claimed,error:claimError}=await db.from("infrastructure_host_preflight_jobs").update({status:"leased",agent_id:agentId,leased_at:new Date().toISOString(),updated_at:new Date().toISOString(),message:"Host agent is running read-only checks."}).eq("id",job.id).eq("status","queued").select("id,target,created_at").maybeSingle();
   if(claimError)throw claimError;return json({success:true,job:claimed||null});
  }
  if(action==="report"){
   const jobId=String(body.job_id||"");const report=body.report;
   if(!jobId||!report||report.read_only!==true||report.schema_version!==1||!Array.isArray(report.checks)||report.checks.length<7||report.checks.length>100)return json({success:false,error:"Invalid host report"},400);
   const {data:job,error:jobError}=await db.from("infrastructure_host_preflight_jobs").select("id,status,agent_id").eq("id",jobId).single();if(jobError||!job||job.status!=="leased"||job.agent_id!==agentId)return json({success:false,error:"Job is not leased to this agent"},409);
   const checks=report.checks.map((x:any)=>({id:String(x.id||"unknown").slice(0,80),status:["passed","failed","warning","review"].includes(x.status)?x.status:"review",message:String(x.message||"").slice(0,500)}));
   const required=["os","resources","ssh","docker","k3s","storage","firewall","traefik_tls","dns_https"];const byId=new Map(checks.map((x:any)=>[x.id,x]));const missing=required.filter(id=>!byId.has(id));
   const failed=missing.length>0||required.some(id=>byId.get(id)?.status!=="passed");const status=failed?"failed":"passed";
   const summary={hostname:String(report.hostname||"").slice(0,120),os:String(report.os||"").slice(0,200),kernel:String(report.kernel||"").slice(0,120),public_ip:String(report.public_ip||"").slice(0,64),private_ip:String(report.private_ip||"").slice(0,64),agent_id:agentId,agent_version:String(report.agent_version||"v352").slice(0,40),read_only:true};
   const {data:run,error:runError}=await db.from("infrastructure_preflight_runs").insert({scope:"host",deployment_type:"shared",status,checks,summary,executed_by:null}).select("id,status,created_at").single();if(runError)throw runError;
   const message=status==="passed"?"Automatic host preflight passed.":`Automatic host preflight failed: ${missing.length?`missing checks ${missing.join(", ")}; `:""}review failed or warning checks.`;
   const {error:updateError}=await db.from("infrastructure_host_preflight_jobs").update({status:"completed",message,report_summary:summary,updated_at:new Date().toISOString(),completed_at:new Date().toISOString()}).eq("id",jobId);if(updateError)throw updateError;
   return json({success:true,status,run,message});
  }
  return json({success:false,error:"Unsupported agent action"},400);
 }catch(error){return json({success:false,error:error instanceof Error?error.message:"Agent request failed"},500);}
});
