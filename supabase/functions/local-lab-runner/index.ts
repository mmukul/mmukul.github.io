// NextGen Local Lab Runner API v390. Runner tokens are random, hashed server-side, and revocable.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"content-type,authorization,apikey,x-client-info,x-runner-token","Access-Control-Allow-Methods":"POST,OPTIONS"};
const json=(v:unknown,s=200)=>new Response(JSON.stringify(v),{status:s,headers:{...cors,"Content-Type":"application/json"}});
const hex=(b:ArrayBuffer)=>Array.from(new Uint8Array(b)).map(x=>x.toString(16).padStart(2,"0")).join("");
const hash=async(v:string)=>hex(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(v)));
Deno.serve(async req=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors}); if(req.method!=="POST")return json({success:false,error:"POST required"},405);
 const url=Deno.env.get("SUPABASE_URL")||"",key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";if(!url||!key)return json({success:false,error:"Server configuration missing"},503);
 const db=createClient(url,key,{auth:{persistSession:false}});
 try{
  const b=await req.json(),action=String(b.action||"");
  // Student-facing status: derive identity from the verified Supabase access token.
  if(action==="student_status"){
   const authHeader=req.headers.get("authorization")||"";const accessToken=authHeader.replace(/^Bearer\s+/i,"").trim();
   const publishableKey=req.headers.get("apikey")||Deno.env.get("SUPABASE_ANON_KEY")||Deno.env.get("SUPABASE_PUBLISHABLE_KEY")||"";
   if(!accessToken||!publishableKey)return json({success:false,error:"Please sign in to the Student Portal."},401);
   const authClient=createClient(url,publishableKey,{auth:{persistSession:false,autoRefreshToken:false}});
   const {data:authData,error:authError}=await authClient.auth.getUser(accessToken);
   if(authError||!authData?.user)return json({success:false,error:"Student session could not be verified."},401);
   const studentId=authData.user.id;const courseId=String(b.course_id||"").trim();
   if(!courseId)return json({success:false,error:"Course reference is required."},400);
   const {data:profile,error:profileError}=await db.from("profiles").select("id,role,status").eq("id",studentId).maybeSingle();
   if(profileError)throw profileError;if(!profile||profile.role!=="student"||profile.status!=="active")return json({success:false,error:"An active student account is required."},403);
   const {data:jobs,error:jobError}=await db.from("local_lab_setup_jobs").select("id,status,progress,message,agent_hostname,updated_at,course_name").eq("student_id",studentId).eq("course_id",courseId).order("created_at",{ascending:false}).limit(1);
   if(jobError)throw jobError;return json({success:true,job:jobs?.[0]||null});
  }
  // Student-initiated enrollment: validate the caller's Supabase access token,
  // then create a short-lived code only for that student's approved Local Lab job.
  if(action==="student_enrollment_create"){
   const authHeader=req.headers.get("authorization")||"";
   const accessToken=authHeader.replace(/^Bearer\s+/i,"").trim();
   const publishableKey=req.headers.get("apikey")||Deno.env.get("SUPABASE_ANON_KEY")||Deno.env.get("SUPABASE_PUBLISHABLE_KEY")||"";
   if(!accessToken||!publishableKey)return json({success:false,error:"Please sign in to the Student Portal and try again."},401);
   const authClient=createClient(url,publishableKey,{auth:{persistSession:false,autoRefreshToken:false}});
   const {data:authData,error:authError}=await authClient.auth.getUser(accessToken);
   if(authError||!authData?.user)return json({success:false,error:"Your student session could not be verified. Sign in again and retry."},401);
   const studentId=authData.user.id;
   const {data:profile,error:profileError}=await db.from("profiles").select("id,role,status").eq("id",studentId).maybeSingle();
   if(profileError)throw profileError;
   if(!profile||profile.role!=="student"||profile.status!=="active")return json({success:false,error:"An active student account is required."},403);
   const courseId=String(b.course_id||"").trim();
   if(!courseId)return json({success:false,error:"The assigned course could not be identified. Contact your trainer."},400);
   const {data:jobs,error:jobError}=await db.from("local_lab_setup_jobs").select("id,deployment_id,student_id,course_id,course_name,status").eq("student_id",studentId).eq("course_id",courseId).in("status",["queued","claimed","running","verification"]).order("created_at",{ascending:false}).limit(1);
   if(jobError)throw jobError;
   const job=jobs?.[0];
   if(!job)return json({success:false,error:"Your trainer has not queued a Local Lab setup for this course yet. Please contact your trainer."},404);
   const {data:deployment,error:deploymentError}=await db.from("lab_deployments").select("id,student_id,status,lab_platform,student_count").eq("id",job.deployment_id).maybeSingle();
   if(deploymentError)throw deploymentError;
   if(!deployment||deployment.student_id!==studentId||deployment.status!=="approved"||String(deployment.lab_platform||"").toLowerCase()!=="local"||Number(deployment.student_count||0)!==1)
    return json({success:false,error:"This Local Lab assignment is not approved for individual setup."},403);
   const code=Array.from(crypto.getRandomValues(new Uint8Array(18))).map(x=>x.toString(16).padStart(2,"0")).join("");
   const codeHash=await hash(code);const expiresAt=new Date(Date.now()+15*60*1000).toISOString();
   const {error:insertError}=await db.from("local_lab_runner_enrollments").insert({deployment_id:job.deployment_id,job_id:job.id,student_id:studentId,code_hash:codeHash,expires_at:expiresAt,created_by:studentId});
   if(insertError)throw insertError;
   return json({success:true,enrollment_code:code,expires_at:expiresAt,course_name:job.course_name,job_id:job.id,message:"Your one-time Windows enrollment code is ready."});
  }
  if(action==="redeem"){
   const code=String(b.enrollment_code||"");if(!/^[a-f0-9]{36}$/.test(code))return json({success:false,error:"Invalid enrollment code"},400);
   const {data:e,error}=await db.from("local_lab_runner_enrollments").select("id,deployment_id,job_id,student_id,expires_at,redeemed_at").eq("code_hash",await hash(code)).maybeSingle();
   if(error)throw error;if(!e||e.redeemed_at||Date.parse(e.expires_at)<Date.now())return json({success:false,error:"Enrollment code is invalid, expired or already used"},409);
   const token=Array.from(crypto.getRandomValues(new Uint8Array(32))).map(x=>x.toString(16).padStart(2,"0")).join("");
   const device=String(b.device_id||"");if(!/^[A-Za-z0-9._:-]{8,120}$/.test(device))return json({success:false,error:"Invalid device ID"},400);
   const {data:existing,error:existingError}=await db.from("local_lab_runners").select("id,student_id,job_id,deployment_id").eq("device_id",device).maybeSingle();if(existingError)throw existingError;
   if(existing && (existing.student_id!==e.student_id || existing.job_id!==e.job_id))return json({success:false,error:"This computer is already registered to a different student or Local Lab request. Ask an administrator to review the device registration."},409);
   let r:any;let insertError:any=null;
   const runnerValues={deployment_id:e.deployment_id,job_id:e.job_id,student_id:e.student_id,device_id:device,hostname:String(b.hostname||"").slice(0,120),os_version:String(b.os_version||"").slice(0,120),runner_version:"v416",token_hash:await hash(token),status:"online",revoked_at:null,last_seen_at:new Date().toISOString()};
   if(existing){const updated=await db.from("local_lab_runners").update(runnerValues).eq("id",existing.id).select("id,deployment_id,job_id").single();r=updated.data;insertError=updated.error;}
   else {const inserted=await db.from("local_lab_runners").insert(runnerValues).select("id,deployment_id,job_id").single();r=inserted.data;insertError=inserted.error;}
   if(insertError)throw insertError;
   const {error:usedError}=await db.from("local_lab_runner_enrollments").update({redeemed_at:new Date().toISOString()}).eq("id",e.id).is("redeemed_at",null);if(usedError){await db.from("local_lab_runners").delete().eq("id",r.id);throw usedError;}
   return json({success:true,runner_id:r.id,runner_token:token,job_id:r.job_id,message:"Device enrolled. Store the token securely; it is shown once."});
  }
  const supplied=req.headers.get("x-runner-token")||"";if(supplied.length<40)return json({success:false,error:"Runner authentication required"},401);
  const {data:r,error:authError}=await db.from("local_lab_runners").select("id,deployment_id,job_id,student_id,device_id,status,revoked_at").eq("token_hash",await hash(supplied)).maybeSingle();
  if(authError)throw authError;if(!r||r.status==="revoked"||r.revoked_at)return json({success:false,error:"Runner token revoked or invalid"},401);
  const now=new Date().toISOString();
  if(action==="heartbeat"){
   const virtualBoxInstalled=typeof b.virtualbox_installed==="boolean"?b.virtualbox_installed:null;
   const {error}=await db.from("local_lab_runners").update({status:"online",last_seen_at:now,hostname:String(b.hostname||"").slice(0,120),runner_version:"v416",virtualbox_installed:virtualBoxInstalled,virtualbox_version:b.virtualbox_version?String(b.virtualbox_version).slice(0,80):null,virtualbox_path:b.virtualbox_path?String(b.virtualbox_path).slice(0,500):null,virtualbox_detection:b.virtualbox_detection?String(b.virtualbox_detection).slice(0,60):null,virtualbox_checked_at:now}).eq("id",r.id);if(error)throw error;
   await db.from("local_lab_setup_jobs").update({agent_id:r.device_id,agent_hostname:String(b.hostname||"").slice(0,120),agent_version:"v416",updated_at:now}).eq("id",r.job_id).in("status",["queued","claimed","running","verification"]);
   return json({success:true,status:"online",runner_id:r.id});
  }
  if(action==="claim"){
   // Fail closed: never claim/strand a learner job until a verified installer executor is deployed.
   // VirtualBox detection is informational; an existing installation satisfies that prerequisite.
   const installerEnabled=Deno.env.get("LOCAL_LAB_INSTALLER_ENABLED")==="true";
   if(!installerEnabled)return json({success:true,job:null,execution_enabled:false,virtualbox_required:!Boolean(b.virtualbox_installed),message:"Your computer is connected. The lab installation workflow is not enabled yet; your setup request remains queued."});
   return json({success:false,job:null,execution_enabled:false,error:"Installer execution is not available in this runner release. The setup request was not claimed."},503);
  }
  if(action==="update"){
   const progress=Math.max(0,Math.min(100,Number(b.progress)||0)),status=String(b.status||"running");
   if(!["running","verification","completed","failed","cancelled"].includes(status))return json({success:false,error:"Invalid job status"},400);
   const message=String(b.message||"Runner update").replace(/[\r\n\t]+/g," ").slice(0,400);
   const {data:job,error}=await db.from("local_lab_setup_jobs").update({status,progress,message,agent_id:r.device_id,agent_hostname:String(b.hostname||"").slice(0,120),agent_version:"v416",updated_at:now,completed_at:["completed","failed","cancelled"].includes(status)?now:null}).eq("id",r.job_id).eq("student_id",r.student_id).in("status",["queued","claimed","running","verification"]).select("id,status,progress").maybeSingle();
   if(error)throw error;if(!job)return json({success:false,error:"No active job is assigned to this runner"},409);
   await db.from("local_lab_runner_events").insert({runner_id:r.id,job_id:r.job_id,event_type:status,progress,message,details:{step:String(b.step||"").slice(0,80)}});
   return json({success:true,job});
  }
  if(action==="status")return json({success:true,runner_id:r.id,status:r.status,job_id:r.job_id});
  return json({success:false,error:"Unsupported runner action"},400);
 }catch(e){console.error("local-lab-runner",e);return json({success:false,error:e instanceof Error?e.message:"Runner request failed"},500);}
});
