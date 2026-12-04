// NextGen Local Lab Runner API v390. Runner tokens are random, hashed server-side, and revocable.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"content-type,authorization,x-runner-token","Access-Control-Allow-Methods":"POST,OPTIONS"};
const json=(v:unknown,s=200)=>new Response(JSON.stringify(v),{status:s,headers:{...cors,"Content-Type":"application/json"}});
const hex=(b:ArrayBuffer)=>Array.from(new Uint8Array(b)).map(x=>x.toString(16).padStart(2,"0")).join("");
const hash=async(v:string)=>hex(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(v)));
Deno.serve(async req=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors}); if(req.method!=="POST")return json({success:false,error:"POST required"},405);
 const url=Deno.env.get("SUPABASE_URL")||"",key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";if(!url||!key)return json({success:false,error:"Server configuration missing"},503);
 const db=createClient(url,key,{auth:{persistSession:false}});
 try{
  const b=await req.json(),action=String(b.action||"");
  if(action==="redeem"){
   const code=String(b.enrollment_code||"");if(!/^[a-f0-9]{36}$/.test(code))return json({success:false,error:"Invalid enrollment code"},400);
   const {data:e,error}=await db.from("local_lab_runner_enrollments").select("id,deployment_id,job_id,student_id,expires_at,redeemed_at").eq("code_hash",await hash(code)).maybeSingle();
   if(error)throw error;if(!e||e.redeemed_at||Date.parse(e.expires_at)<Date.now())return json({success:false,error:"Enrollment code is invalid, expired or already used"},409);
   const token=Array.from(crypto.getRandomValues(new Uint8Array(32))).map(x=>x.toString(16).padStart(2,"0")).join("");
   const device=String(b.device_id||"");if(!/^[A-Za-z0-9._:-]{8,120}$/.test(device))return json({success:false,error:"Invalid device ID"},400);
   const {data:existing}=await db.from("local_lab_runners").select("id").eq("device_id",device).maybeSingle();if(existing)return json({success:false,error:"This device is already enrolled. Contact an administrator to revoke or re-enroll."},409);
   const {data:r,error:insertError}=await db.from("local_lab_runners").insert({deployment_id:e.deployment_id,job_id:e.job_id,student_id:e.student_id,device_id:device,hostname:String(b.hostname||"").slice(0,120),os_version:String(b.os_version||"").slice(0,120),runner_version:"v390",token_hash:await hash(token),status:"online",last_seen_at:new Date().toISOString()}).select("id,deployment_id,job_id").single();if(insertError)throw insertError;
   const {error:usedError}=await db.from("local_lab_runner_enrollments").update({redeemed_at:new Date().toISOString()}).eq("id",e.id).is("redeemed_at",null);if(usedError){await db.from("local_lab_runners").delete().eq("id",r.id);throw usedError;}
   return json({success:true,runner_id:r.id,runner_token:token,job_id:r.job_id,message:"Device enrolled. Store the token securely; it is shown once."});
  }
  const supplied=req.headers.get("x-runner-token")||"";if(supplied.length<40)return json({success:false,error:"Runner authentication required"},401);
  const {data:r,error:authError}=await db.from("local_lab_runners").select("id,deployment_id,job_id,student_id,device_id,status,revoked_at").eq("token_hash",await hash(supplied)).maybeSingle();
  if(authError)throw authError;if(!r||r.status==="revoked"||r.revoked_at)return json({success:false,error:"Runner token revoked or invalid"},401);
  const now=new Date().toISOString();
  if(action==="heartbeat"){
   const {error}=await db.from("local_lab_runners").update({status:"online",last_seen_at:now,hostname:String(b.hostname||"").slice(0,120),runner_version:"v390"}).eq("id",r.id);if(error)throw error;
   await db.from("local_lab_setup_jobs").update({agent_id:r.device_id,agent_hostname:String(b.hostname||"").slice(0,120),agent_version:"v390",updated_at:now}).eq("id",r.job_id).in("status",["queued","claimed","running","verification"]);
   return json({success:true,status:"online",runner_id:r.id});
  }
  if(action==="claim"){
   const {data:job,error}=await db.rpc("local_lab_runner_claim_job",{p_runner_id:r.id});if(error)throw error;
   return json({success:true,job:Array.isArray(job)&&job.length?job[0]:null});
  }
  if(action==="update"){
   const progress=Math.max(0,Math.min(100,Number(b.progress)||0)),status=String(b.status||"running");
   if(!["running","verification","completed","failed","cancelled"].includes(status))return json({success:false,error:"Invalid job status"},400);
   const message=String(b.message||"Runner update").replace(/[\r\n\t]+/g," ").slice(0,400);
   const {data:job,error}=await db.from("local_lab_setup_jobs").update({status,progress,message,agent_id:r.device_id,agent_hostname:String(b.hostname||"").slice(0,120),agent_version:"v390",updated_at:now,completed_at:["completed","failed","cancelled"].includes(status)?now:null}).eq("id",r.job_id).eq("student_id",r.student_id).in("status",["queued","claimed","running","verification"]).select("id,status,progress").maybeSingle();
   if(error)throw error;if(!job)return json({success:false,error:"No active job is assigned to this runner"},409);
   await db.from("local_lab_runner_events").insert({runner_id:r.id,job_id:r.job_id,event_type:status,progress,message,details:{step:String(b.step||"").slice(0,80)}});
   return json({success:true,job});
  }
  if(action==="status")return json({success:true,runner_id:r.id,status:r.status,job_id:r.job_id});
  return json({success:false,error:"Unsupported runner action"},400);
 }catch(e){console.error("local-lab-runner",e);return json({success:false,error:e instanceof Error?e.message:"Runner request failed"},500);}
});
