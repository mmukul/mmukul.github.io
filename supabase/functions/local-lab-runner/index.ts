// NextGen Local Lab Runner API v329 — simplified single-active-enrollment workflow. Runner tokens are random, hashed server-side, and revocable.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"content-type,authorization,apikey,x-client-info,x-runner-token","Access-Control-Allow-Methods":"POST,OPTIONS"};
const json=(v:unknown,s=200)=>new Response(JSON.stringify(v),{status:s,headers:{...cors,"Content-Type":"application/json"}});
const hex=(b:ArrayBuffer)=>Array.from(new Uint8Array(b)).map(x=>x.toString(16).padStart(2,"0")).join("");
const hash=async(v:string)=>hex(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(v)));
const errorInfo=(e:unknown)=>{
 const x=e as any;
 return {
  error:String(x?.message||x?.error_description||x?.details||"Unexpected Local Lab database or service error"),
  code:x?.code?String(x.code):undefined,
  details:x?.details?String(x.details):undefined,
  hint:x?.hint?String(x.hint):undefined
 };
};
Deno.serve(async req=>{
 let actionName="unknown";
 let diagnosticContext:Record<string,unknown>={};
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors}); if(req.method!=="POST")return json({success:false,error:"POST required"},405);
 const url=Deno.env.get("SUPABASE_URL")||"",key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";if(!url||!key)return json({success:false,error:"Server configuration missing"},503);
 const db=createClient(url,key,{auth:{persistSession:false}});
 try{
  const b=await req.json(),action=String(b.action||"");
  actionName=action||"unknown";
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
   const {data:requests,error:requestError}=await db.from("local_lab_requests").select("id,status,admin_note,created_at,updated_at").eq("student_id",studentId).eq("course_id",courseId).order("created_at",{ascending:false}).limit(1);
   if(requestError)throw requestError;
   const request= requests?.[0] || null;
   let job=null,runner=null,activation=null,consent=null;
   if(request?.status==="approved"){
    // Ensure approved legacy assignments also receive exactly one queued job.
    // The SQL function serializes concurrent refreshes and never restarts terminal jobs.
    const {data:activationData,error:activationError}=await db.rpc("ensure_local_lab_setup_job_v452",{p_request_id:request.id,p_retry_terminal:false});
    if(activationError)throw activationError;
    activation=activationData||null;
    const {data:jobs,error:jobError}=await db.from("local_lab_setup_jobs").select("id,status,progress,message,agent_hostname,updated_at,course_name").eq("local_lab_request_id",request.id).order("created_at",{ascending:false}).limit(1);
    if(jobError)throw jobError;job=jobs?.[0]||null;
    if(job?.id){
     // Device identity belongs to the student, not to a particular request/job.
     // A new approved request must still detect a runner registered under the
     // student's earlier request so the portal offers repair instead of fresh enrollment.
     const {data:runnerRow,error:runnerError}=await db.from("local_lab_runners").select("id,local_lab_request_id,job_id,device_id,hostname,runner_version,status,last_seen_at,revoked_at,preflight_report,preflight_checked_at").eq("student_id",studentId).order("last_seen_at",{ascending:false}).limit(1).maybeSingle();
     if(runnerError)throw runnerError;
     if(runnerRow){const seenAt=runnerRow.last_seen_at?Date.parse(runnerRow.last_seen_at):0;const online=!runnerRow.revoked_at&&runnerRow.status!=="revoked"&&seenAt>0&&(Date.now()-seenAt)<=90000;runner={registered:true,online,last_seen_at:runnerRow.last_seen_at,hostname:runnerRow.hostname,runner_version:runnerRow.runner_version,preflight_report:runnerRow.preflight_report||null,preflight_checked_at:runnerRow.preflight_checked_at||null};}
    }
    if(job?.id){const {data:consentRow,error:consentError}=await db.from("local_lab_install_consents").select("consented_at,consent_version").eq("setup_job_id",job.id).eq("student_id",studentId).maybeSingle();if(consentError)throw consentError;consent=consentRow||null;}
   }
   return json({success:true,request,job,runner,activation,consent});
  }
  // Student requests an independent Local Lab; no Cloud deployment record is created or consulted.
  if(action==="student_local_request_create"){
   const authHeader=req.headers.get("authorization")||"";
   const accessToken=authHeader.replace(/^Bearer\s+/i,"").trim();
   const publishableKey=req.headers.get("apikey")||Deno.env.get("SUPABASE_ANON_KEY")||Deno.env.get("SUPABASE_PUBLISHABLE_KEY")||"";
   if(!accessToken||!publishableKey)return json({success:false,error:"Please sign in to the Student Portal and try again."},401);
   const authClient=createClient(url,publishableKey,{auth:{persistSession:false,autoRefreshToken:false}});
   const {data:authData,error:authError}=await authClient.auth.getUser(accessToken);
   if(authError||!authData?.user)return json({success:false,error:"Your student session could not be verified. Sign in again and retry."},401);
   const studentId=authData.user.id,courseId=String(b.course_id||"").trim();
   if(!courseId)return json({success:false,error:"The assigned course could not be identified."},400);
   const {data:profile,error:profileError}=await db.from("profiles").select("id,role,status,full_name").eq("id",studentId).maybeSingle();
   if(profileError)throw profileError;
   if(!profile||profile.role!=="student"||profile.status!=="active")return json({success:false,error:"An active student account is required."},403);
   const {data:enrollment,error:enrollmentError}=await db.from("enrollments").select("id").eq("student_id",studentId).eq("course_id",courseId).eq("status","active").limit(1).maybeSingle();
   if(enrollmentError)throw enrollmentError;
   if(!enrollment)return json({success:false,error:"You need an active course enrollment to request this Local Lab."},403);
   const {data:course,error:courseError}=await db.from("courses").select("id,name").eq("id",courseId).maybeSingle();
   if(courseError)throw courseError;if(!course)return json({success:false,error:"Course was not found."},404);
   const {data:existing,error:existingError}=await db.from("local_lab_requests").select("id,status").eq("student_id",studentId).eq("course_id",courseId).in("status",["pending","approved"]).order("created_at",{ascending:false}).limit(1).maybeSingle();
   if(existingError)throw existingError;
   if(existing)return json({success:true,request:existing,message:existing.status==="approved"?"Your Local Lab request is approved. You can enroll your computer.":"Your Local Lab request is already awaiting trainer approval."});
   const {data:created,error:createError}=await db.from("local_lab_requests").insert({student_id:studentId,course_id:courseId,student_name:profile.full_name||authData.user.email||"Student",course_name:course.name,status:"pending"}).select("id,status,created_at").single();
   if(createError)throw createError;
   return json({success:true,request:created,message:"Your Local Lab request has been sent to your trainer for approval."},201);
  }
  // Explicit student consent is recorded against the approved setup job; it never enables execution.
  if(action==="student_install_consent"){
   const authHeader=req.headers.get("authorization")||"";const accessToken=authHeader.replace(/^Bearer\s+/i,"").trim();
   const publishableKey=req.headers.get("apikey")||Deno.env.get("SUPABASE_ANON_KEY")||Deno.env.get("SUPABASE_PUBLISHABLE_KEY")||"";
   if(!accessToken||!publishableKey)return json({success:false,error:"Please sign in to the Student Portal."},401);
   const authClient=createClient(url,publishableKey,{auth:{persistSession:false,autoRefreshToken:false}});
   const {data:authData,error:authError}=await authClient.auth.getUser(accessToken);
   if(authError||!authData?.user)return json({success:false,error:"Student session could not be verified."},401);
   const studentId=authData.user.id,courseId=String(b.course_id||"").trim(),requestId=String(b.request_id||"").trim(),jobId=String(b.job_id||"").trim();if(!courseId||!requestId||!jobId||b.consent!==true)return json({success:false,error:"The exact Local Lab request and job plus explicit consent are required."},400);
   const {data:request,error:requestError}=await db.from("local_lab_requests").select("id,status,course_id").eq("id",requestId).eq("student_id",studentId).eq("course_id",courseId).eq("status","approved").maybeSingle();
   if(requestError)throw requestError;if(!request)return json({success:false,error:"The specified approved Local Lab assignment could not be verified."},409);
   const {data:job,error:jobError}=await db.from("local_lab_setup_jobs").select("id,status").eq("id",jobId).eq("local_lab_request_id",request.id).eq("student_id",studentId).in("status",["queued","claimed","running","verification"]).maybeSingle();
   if(jobError)throw jobError;if(!job)return json({success:false,error:"The specified active Local Lab installation job could not be verified."},409);
   const {data:consent,error:consentError}=await db.from("local_lab_install_consents").upsert({local_lab_request_id:request.id,setup_job_id:job.id,student_id:studentId,consent_version:"v322"},{onConflict:"setup_job_id,student_id"}).select("consented_at,consent_version").single();
   if(consentError)throw consentError;return json({success:true,consent,message:"Your consent has been recorded. Installation remains paused until executor validation is complete."});
  }
  // Student-initiated enrollment: validate the caller's Supabase access token,
  // then create a short-lived code only for that student's approved Local Lab job.
  if(action==="student_enrollment_create"||action==="student_device_repair_create"||action==="student_device_connect"){
   let isRepair=action==="student_device_repair_create";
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
   const courseId=String(b.course_id||"").trim(),requestId=String(b.request_id||"").trim();let jobId=String(b.job_id||"").trim();
   if(!courseId||!requestId||!jobId)return json({success:false,error:"The exact approved Local Lab request and job are required. Refresh the Student Portal."},400);
   const {data:request,error:requestError}=await db.from("local_lab_requests").select("id,status,course_id").eq("id",requestId).eq("student_id",studentId).eq("course_id",courseId).maybeSingle();
   if(requestError)throw requestError;
   if(!request)return json({success:false,error:"The specified Local Lab request does not belong to this student and course."},404);
   if(request.status!=="approved")return json({success:false,error:request.status==="pending"?"Your Local Lab request is awaiting trainer approval.":"Your Local Lab request was not approved. Contact your trainer if you need help."},409);
   let {data:job,error:jobError}=await db.from("local_lab_setup_jobs").select("id,local_lab_request_id,student_id,course_id,course_name,status").eq("id",jobId).eq("local_lab_request_id",request.id).eq("student_id",studentId).eq("course_id",courseId).maybeSingle();
   if(jobError)throw jobError;
   if(!job)return json({success:false,error:"The specified Local Lab job does not belong to this approved request."},409);
   // A student action is the explicit authorization to retry a terminal install
   // or reconnect after a completed install. Status polling never creates retries.
   if(action==="student_device_connect"&&["failed","cancelled","completed"].includes(String(job.status||"").toLowerCase())){
    const {data:retryData,error:retryError}=await db.rpc("ensure_local_lab_setup_job_v452",{p_request_id:request.id,p_retry_terminal:true});
    if(retryError)throw retryError;
    const nextJobId=String(retryData?.job_id||"");
    if(!nextJobId)return json({success:false,error:"A new Local Lab installation job could not be prepared. Ask your trainer to reconcile the assignment."},409);
    const {data:retryJob,error:retryJobError}=await db.from("local_lab_setup_jobs").select("id,local_lab_request_id,student_id,course_id,course_name,status").eq("id",nextJobId).eq("local_lab_request_id",request.id).eq("student_id",studentId).eq("course_id",courseId).maybeSingle();
    if(retryJobError)throw retryJobError;if(!retryJob||!['queued','claimed','running','verification'].includes(String(retryJob.status||'')))return json({success:false,error:"The replacement Local Lab job is not ready. Refresh the portal and retry."},409);
    job=retryJob;jobId=retryJob.id;
   }else if(!["queued","claimed","running","verification"].includes(String(job.status||""))){
    return json({success:false,error:"This Local Lab job is not active. Use Reconnect & Setup or ask your trainer to retry the assignment."},409);
   }
   // The single Connect & Setup action is the student's explicit authorization.
   // No separate review/approval screen is required. The UI sends this flag only
   // after showing the installation disclosure beside the primary action.
   if(action==="student_device_connect"){
    if(b.install_consent!==true)return json({success:false,error:"Select Connect & Setup after reading the local installation notice to authorize this computer."},400);
    const {error:connectConsentError}=await db.from("local_lab_install_consents").upsert({
     local_lab_request_id:request.id,setup_job_id:job.id,student_id:studentId,consent_version:"v381-connect-setup"
    },{onConflict:"setup_job_id,student_id"});
    if(connectConsentError)throw connectConsentError;
   }
   // Unified Connect / Repair action: determine mode from authoritative
   // ownership data. A previously registered same-student computer is repaired;
   // a student with no runner record is enrolled for the first time.
   if(action==="student_device_connect"){
    const {data:ownedRunner,error:ownedRunnerError}=await db.from("local_lab_runners").select("id,device_id,status,revoked_at").eq("student_id",studentId).order("last_seen_at",{ascending:false}).limit(1).maybeSingle();
    if(ownedRunnerError)throw ownedRunnerError;
    isRepair=Boolean(ownedRunner);
   }
   let expectedDeviceId:string|null=null;
   if(isRepair){
    // Repair may rebind this student's existing computer to the newly approved
    // request/job. Do not scope lookup to request_id: that was the regression
    // which made an already registered device appear as a first-time connection.
    const {data:existingRunner,error:runnerError}=await db.from("local_lab_runners").select("id,local_lab_request_id,device_id,status,revoked_at").eq("student_id",studentId).order("last_seen_at",{ascending:false}).limit(1).maybeSingle();
    if(runnerError)throw runnerError;
    if(!existingRunner)return json({success:false,error:"No registered device was found for this student. Use Connect Device for first-time enrollment; repair will not create a replacement registration."},409);
    // A revoked runner row is still a valid ownership record for repair. The
    // atomic redemption RPC rotates its token and clears revoked_at only after
    // validating the same student's exact device ID and one-time repair code.
    expectedDeviceId=String(existingRunner.device_id||"");
    if(!/^[A-Za-z0-9._:-]{8,120}$/.test(expectedDeviceId))return json({success:false,error:"The saved device identity is invalid. Contact your trainer before repairing this device."},409);
   }
   // One active enrollment per student/request/job. The SQL RPC serializes
   // concurrent clicks, expires any older unredeemed code, and inserts one new
   // hash atomically. The raw code is returned once and is never stored.
   const code=Array.from(crypto.getRandomValues(new Uint8Array(18))).map(x=>x.toString(16).padStart(2,"0")).join("");
   const codeHash=await hash(code);const expiresAt=new Date(Date.now()+15*60*1000).toISOString();
   const {data:enrollmentId,error:enrollmentCreateError}=await db.rpc("create_local_lab_runner_enrollment_v1",{
    p_request_id:request.id,p_job_id:job.id,p_student_id:studentId,p_code_hash:codeHash,
    p_expires_at:expiresAt,p_created_by:studentId,p_enrollment_mode:isRepair?"repair":"enrollment",
    p_expected_device_id:expectedDeviceId
   });
   if(enrollmentCreateError)throw enrollmentCreateError;
   if(!enrollmentId)throw new Error("Enrollment creation did not return a record ID.");
   return json({success:true,enrollment_code:code,expires_at:expiresAt,course_name:job.course_name,request_id:request.id,job_id:job.id,mode:isRepair?"repair":"enrollment",message:isRepair?"Your one-time device credential repair code is ready.":"Your one-time Windows enrollment code is ready."});
  }
  if(action==="redeem"){
   const code=String(b.enrollment_code||"");
   if(!/^[a-f0-9]{36}$/.test(code))return json({success:false,error:"Invalid enrollment code"},400);
   const device=String(b.device_id||"");
   if(!/^[A-Za-z0-9._:-]{8,120}$/.test(device))return json({success:false,error:"Invalid device ID"},400);
   const token=Array.from(crypto.getRandomValues(new Uint8Array(32))).map(x=>x.toString(16).padStart(2,"0")).join("");
   // Redemption, runner credential rotation, and code consumption are one
   // database transaction. A failed runner write leaves the code usable.
   const {data:runnerId,error:redeemError}=await db.rpc("redeem_local_lab_runner_enrollment_v1",{
    p_code_hash:await hash(code),p_device_id:device,
    p_hostname:String(b.hostname||"").slice(0,120),
    p_os_version:String(b.os_version||"").slice(0,120),
    p_runner_version:String(b.runner_version||"v329").slice(0,40),
    p_token_hash:await hash(token)
   });
   if(redeemError){
    const message=String(redeemError.message||"Enrollment redemption failed.");
    if(message.toLowerCase().includes("invalid, expired")||message.toLowerCase().includes("already used"))
     return json({success:false,error:message},409);
    if(message.toLowerCase().includes("different student")||message.toLowerCase().includes("repair code"))
     return json({success:false,error:message},409);
    throw redeemError;
   }
   if(!runnerId)throw new Error("Enrollment redemption did not return a runner registration.");
   return json({success:true,runner_id:runnerId,runner_token:token,device_id:device,message:"Device credential issued and registration saved atomically. Store the token securely; it is shown once."});
  }
  const supplied=req.headers.get("x-runner-token")||"";if(supplied.length<40)return json({success:false,error:"Runner authentication required"},401);
  const {data:r,error:authError}=await db.from("local_lab_runners").select("id,deployment_id,job_id,student_id,device_id,status,revoked_at,preflight_report,preflight_checked_at").eq("token_hash",await hash(supplied)).maybeSingle();
  if(authError)throw authError;if(!r||r.status==="revoked"||r.revoked_at)return json({success:false,error:"Runner token revoked or invalid"},401);
  const now=new Date().toISOString();
  if(action==="heartbeat"){
   const virtualBoxInstalled=typeof b.virtualbox_installed==="boolean"?b.virtualbox_installed:null;
   const preflight=b.preflight_report&&typeof b.preflight_report==="object"?b.preflight_report:null;
   const safePreflight=preflight?{schema_version:1,checked_at:String(preflight.checked_at||now).slice(0,40),hostname:String(preflight.hostname||"").slice(0,120),windows_caption:String(preflight.windows_caption||"").slice(0,120),windows_version:String(preflight.windows_version||"").slice(0,40),architecture:String(preflight.architecture||"").slice(0,20),ram_gb:Math.max(0,Math.min(4096,Number(preflight.ram_gb)||0)),available_ram_gb:Math.max(0,Math.min(4096,Number(preflight.available_ram_gb)||0)),cpu_count:Math.max(0,Math.min(1024,Number(preflight.cpu_count)||0)),free_disk_gb:Math.max(0,Math.min(100000,Number(preflight.free_disk_gb)||0)),virtualization_enabled:typeof preflight.virtualization_enabled==="boolean"?preflight.virtualization_enabled:null,virtualbox_installed:!!preflight.virtualbox_installed,virtualbox_version:String(preflight.virtualbox_version||"").slice(0,80),vm_provisioning_ready:preflight.vm_provisioning_ready===true,provisioning_warnings:Array.isArray(preflight.provisioning_warnings)?preflight.provisioning_warnings.slice(0,8).map((w:any)=>String(w).slice(0,240)):[],virtualbox_vm_engine_test:typeof preflight.virtualbox_vm_engine_test==="boolean"?preflight.virtualbox_vm_engine_test:null,virtualbox_vm_engine_detail:String(preflight.virtualbox_vm_engine_detail||"").slice(0,500),network_https:!!preflight.network_https,passed:!!preflight.passed,checks:Array.isArray(preflight.checks)?preflight.checks.slice(0,12).map((c:any)=>({name:String(c.name||"").slice(0,80),passed:!!c.passed,detail:String(c.detail||"").slice(0,160)})):[]}:null;
   const runnerUpdate:any={status:"online",last_seen_at:now,hostname:String(b.hostname||"").slice(0,120),runner_version:String(b.runner_version||"unknown").slice(0,40),virtualbox_installed:virtualBoxInstalled,virtualbox_version:b.virtualbox_version?String(b.virtualbox_version).slice(0,80):null,virtualbox_path:b.virtualbox_path?String(b.virtualbox_path).slice(0,500):null,virtualbox_detection:b.virtualbox_detection?String(b.virtualbox_detection).slice(0,60):null,virtualbox_checked_at:now};
   if(safePreflight){runnerUpdate.preflight_report=safePreflight;runnerUpdate.preflight_checked_at=now;}
   const {error}=await db.from("local_lab_runners").update(runnerUpdate).eq("id",r.id);if(error)throw error;
   if(r.job_id){
    const {error:jobUpdateError}=await db.from("local_lab_setup_jobs")
     .update({agent_id:r.device_id,agent_hostname:String(b.hostname||"").slice(0,120),agent_version:String(b.runner_version||"unknown").slice(0,40),updated_at:now})
     .eq("id",r.job_id).eq("student_id",r.student_id).in("status",["queued","claimed","running","verification"]);
    if(jobUpdateError)throw jobUpdateError;
   }
   return json({success:true,status:"online",runner_id:r.id});
  }
  if(action==="claim"){
   // Refresh the authenticated runner heartbeat before evaluating claim readiness.
   // This does not bypass consent, host preflight, manifest, or executor checks.
   const claimHeartbeatAt = new Date().toISOString();
   const {data:heartbeatRunner,error:heartbeatError} = await db
    .from("local_lab_runners")
    .update({status:"online",last_seen_at:claimHeartbeatAt})
    .eq("id",r.id)
    .eq("token_hash",await hash(supplied))
    .is("revoked_at",null)
    .select("id")
    .maybeSingle();

   if(heartbeatError) throw heartbeatError;
   if(!heartbeatRunner) return json({success:false,error:"Runner registration is no longer active. Reconnect this computer."},401);
   // Do not silently clear a terminal failed job and report "no job assigned".
   // Keep the diagnostic pointer intact until the student explicitly retries
   // from the portal; student_device_connect creates/reuses the authorized retry.
   if(r.job_id){
    const {data:terminalJob,error:terminalJobError}=await db.from("local_lab_setup_jobs")
     .select("id,status,message,progress,updated_at").eq("id",r.job_id).eq("student_id",r.student_id).maybeSingle();
    if(terminalJobError)throw terminalJobError;
    if(terminalJob&&String(terminalJob.status||"").toLowerCase()==="failed"){
     const failureMessage=String(terminalJob.message||"The previous Local Lab setup attempt failed.").replace(/[\r\n\t]+/g," ").slice(0,350);
     return json({success:true,job:null,execution_enabled:true,reason_code:"job_failed",assigned_job_status:"failed",
      assigned_job_id:terminalJob.id,assigned_job_progress:Number(terminalJob.progress)||0,assigned_job_updated_at:terminalJob.updated_at||null,
      message:"The previous Local Lab setup attempt failed. "+failureMessage+" Open the Student Portal and select Retry Local Lab Setup. The existing VM and disk will be preserved."});
    }
   }
   // A student's device identity survives course/request changes. If the runner
   // has no job pointer, bind it to the latest approved active Local Lab job for
   // this same student. This repairs the "portal says queued / runner sees no job"
   // state without creating a second runner registration or a second setup job.
   if(r.job_id){
    const {data:currentRunnerJob,error:currentRunnerJobError}=await db.from("local_lab_setup_jobs")
     .select("id,status").eq("id",r.job_id).eq("student_id",r.student_id).maybeSingle();
    if(currentRunnerJobError)throw currentRunnerJobError;
    if(!currentRunnerJob||!["queued","claimed","running","verification"].includes(String(currentRunnerJob.status||""))){
     const {error:clearJobError}=await db.from("local_lab_runners").update({job_id:null})
      .eq("id",r.id).eq("student_id",r.student_id).eq("job_id",r.job_id);
     if(clearJobError)throw clearJobError;
     r.job_id=null;
    }
   }
   if(!r.job_id){
    const {data:latestRequest,error:latestRequestError}=await db.from("local_lab_requests")
     .select("id,course_id").eq("student_id",r.student_id).eq("status","approved")
     .order("created_at",{ascending:false}).limit(1).maybeSingle();
    if(latestRequestError)throw latestRequestError;
    if(latestRequest){
     const {data:activeJob,error:activeJobError}=await db.from("local_lab_setup_jobs")
      .select("id,status,student_id,course_id,local_lab_request_id")
      .eq("local_lab_request_id",latestRequest.id).eq("student_id",r.student_id)
      .eq("course_id",latestRequest.course_id).in("status",["queued","claimed","running","verification"])
      .order("created_at",{ascending:false}).limit(1).maybeSingle();
     if(activeJobError)throw activeJobError;
     if(activeJob){
      const {data:consentRow,error:consentLookupError}=await db.from("local_lab_install_consents")
       .select("id").eq("setup_job_id",activeJob.id).eq("student_id",r.student_id).maybeSingle();
      if(consentLookupError)throw consentLookupError;
      if(consentRow){
       const {data:boundRunner,error:bindError}=await db.from("local_lab_runners")
        .update({job_id:activeJob.id,local_lab_request_id:latestRequest.id})
        .eq("id",r.id).eq("student_id",r.student_id).is("job_id",null).select("id").maybeSingle();
       if(bindError)throw bindError;
       if(boundRunner)r.job_id=activeJob.id;
      }
     }
    }
   }
   // Keep jobs queued until both the signed executor and its lease-aware runner are deployed.
   // Merely enabling the legacy installer flag must never strand a learner job.
   const installerEnabled=Deno.env.get("LOCAL_LAB_INSTALLER_ENABLED")==="true";
   const executorReady=Deno.env.get("LOCAL_LAB_EXECUTOR_V1_READY")==="true";
   // Fail closed before claiming a job: flags alone are not proof that the
   // signed guest manifest and the current Windows host are provisionable.
   const preflight=r.preflight_report&&typeof r.preflight_report==="object"?r.preflight_report:null;
   const preflightAt=r.preflight_checked_at?Date.parse(r.preflight_checked_at):0;
   const preflightFresh=preflightAt>0&&(Date.now()-preflightAt)<=15*60*1000;
   const requiredGuestRamGb=6;
   const availableRamGb=Number(preflight?.available_ram_gb)||0;
   const installedRamGb=Number(preflight?.ram_gb)||0;
   // RAM readings are diagnostics. The runner's temporary 6 GB VirtualBox
   // startup test is the actual pre-claim allocation check; do not duplicate
   // it with a raw Available Bytes threshold.
   const memoryReady=preflight?.virtualbox_vm_engine_test===true;
   const hostReady=!!preflight&&preflightFresh&&preflight.passed===true&&preflight?.vm_provisioning_ready===true&&preflight.virtualbox_installed===true&&preflight.virtualbox_vm_engine_test===true;
   let manifestReady=false;
   let manifestBlocker="Signed guest manifest is not configured.";
   const privatePem=Deno.env.get("LOCAL_LAB_MANIFEST_SIGNING_PRIVATE_KEY")||"";
   const templateRaw=Deno.env.get("LOCAL_LAB_INSTALL_MANIFEST_JSON")||"";
   if(privatePem&&templateRaw){
    try{
     const candidate=JSON.parse(templateRaw);
     const guest=candidate?.guest_vm;
     const isoUrl=new URL(String(guest?.provisioning_iso_url||""));
     const isoHash=String(guest?.provisioning_iso_sha256||"");
     const profileName=String(candidate?.schema_version||"");
     const pemBody=privatePem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,"");
     if(!pemBody)throw new Error("Signing key is empty after PEM normalization.");
     const privateBytes=Uint8Array.from(atob(pemBody),c=>c.charCodeAt(0));
     await crypto.subtle.importKey("pkcs8",privateBytes,{name:"RSA-PSS",hash:"SHA-256"},false,["sign"]);
     const packagesAreArray=Array.isArray(candidate.packages);
     const packagesValid=packagesAreArray&&candidate.packages.length<=10&&candidate.packages.every((p:any)=>p&&String(p.type||"msi")==="msi"&&
      /^\{[0-9a-f-]{36}\}$/i.test(String(p.product_code||""))&&/^https:\/\//i.test(String(p.url||""))&&/^[a-f0-9]{64}$/i.test(String(p.sha256||"")));
     const coursePackageKeys=["devops","devsecops_practitioner","advanced_devsecops","genai_llm_practitioner","ai_powered_devsecops"];
     const validGuestList=(list:any,min=0)=>Array.isArray(list)&&list.length>=min&&list.length<=50&&
      list.every((name:any)=>typeof name==="string"&&/^[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}$/.test(name))&&new Set(list).size===list.length;
     const guestPackagesValid=!!candidate.guest_packages_by_course&&typeof candidate.guest_packages_by_course==="object"&&!Array.isArray(candidate.guest_packages_by_course)&&
      coursePackageKeys.every((key)=>validGuestList(candidate.guest_packages_by_course[key],1));
     const stagedMap=candidate.guest_package_stages_by_course;
     const stagedPackagesValid=stagedMap===undefined||(!!stagedMap&&typeof stagedMap==="object"&&!Array.isArray(stagedMap)&&
      coursePackageKeys.every((key)=>stagedMap[key]&&typeof stagedMap[key]==="object"&&
       validGuestList(stagedMap[key].pre_packages,0)&&validGuestList(stagedMap[key].course_packages,1)&&validGuestList(stagedMap[key].post_packages,0)&&
       [...stagedMap[key].pre_packages,...stagedMap[key].course_packages,...stagedMap[key].post_packages].length<=50&&
       new Set([...stagedMap[key].pre_packages,...stagedMap[key].course_packages,...stagedMap[key].post_packages]).size===
       [...stagedMap[key].pre_packages,...stagedMap[key].course_packages,...stagedMap[key].post_packages].length));
     const guestDefinitionValid=!!guest&&typeof guest==="object"&&!Array.isArray(guest)&&String(guest.installation_method||"")==="kickstart"&&String(guest.installation_type||"")==="minimal";
     manifestReady=profileName==="1"&&packagesValid&&guestPackagesValid&&stagedPackagesValid&&guestDefinitionValid&&isoUrl.protocol==="https:"&&
      !/REPLACE|YOUR[-_ ]HOST|EXAMPLE/i.test(isoUrl.hostname+isoUrl.pathname)&&/^[a-f0-9]{64}$/i.test(isoHash);
     if(!manifestReady)manifestBlocker="Manifest must contain schema_version 1, up to 10 valid Windows MSI prerequisites, course-specific pre/course/post package stages (1–50 total unique safe Rocky Linux package names) for all five supported courses, a Rocky Linux Minimal guest_vm, a real HTTPS ISO URL and a 64-character SHA-256 checksum.";
    }catch{manifestBlocker="Manifest JSON or unattended ISO URL is invalid.";}
   }
   const executorPrerequisites=installerEnabled&&executorReady&&!!privatePem&&manifestReady&&hostReady;
   if(!executorPrerequisites){
    let queuedJob=null;
    if(r.job_id){
     const {data:queued,error:queuedError}=await db.from("local_lab_setup_jobs")
      .select("id,local_lab_request_id,status,student_id,course_id,course_name,created_at")
      .eq("id",r.job_id).eq("student_id",r.student_id).eq("status","queued").maybeSingle();
     if(queuedError)throw queuedError;
     if(queued){
      const {data:approvedRequest,error:approvedError}=await db.from("local_lab_requests").select("id")
       .eq("id",queued.local_lab_request_id).eq("student_id",r.student_id).eq("course_id",queued.course_id).eq("status","approved").maybeSingle();
      if(approvedError)throw approvedError;
      if(approvedRequest)queuedJob=queued;
     }
    }
    return json({success:true,job:null,queued_job:queuedJob,execution_enabled:false,virtualbox_required:!Boolean(b.virtualbox_installed),
     readiness:{installer_enabled:installerEnabled,executor_ready:executorReady,signing_key_configured:!!privatePem,manifest_configured:!!templateRaw,manifest_ready:manifestReady,host_preflight_ready:hostReady,host_preflight_fresh:preflightFresh,host_preflight_age_seconds:preflightAt>0?Math.max(0,Math.floor((Date.now()-preflightAt)/1000)):null,installed_ram_gb:installedRamGb,available_ram_gb:availableRamGb,required_guest_ram_gb:requiredGuestRamGb,memory_ready:memoryReady,virtualbox_installed:preflight?.virtualbox_installed===true,virtualbox_vm_engine_test:preflight?.virtualbox_vm_engine_test===true},
     message:queuedJob?"Your approved Local Lab installation job is queued. Execution is paused until all executor prerequisites are validated.":"Your computer is connected. Waiting for an approved Local Lab setup job.",
     blocked_reasons:[...(!installerEnabled?["LOCAL_LAB_INSTALLER_ENABLED is not true."]:[]),...(!executorReady?["LOCAL_LAB_EXECUTOR_V1_READY is not true."]:[]),...(!privatePem?["Manifest signing private key is not configured."]:[]),...(!manifestReady?[manifestBlocker]:[]),...(!preflightFresh?["A fresh Windows host preflight is required."]:[]),...(preflight?.virtualbox_installed!==true||preflight?.virtualbox_vm_engine_test!==true?["VirtualBox installation and VM startup validation are required."]:[])]});
   }
   let assignedJobStatus:string|null=null;
   if(r.job_id){
    const {data:assignedJob,error:assignedJobError}=await db.from("local_lab_setup_jobs")
     .select("id,status,local_lab_request_id,student_id,course_id")
     .eq("id",r.job_id).eq("student_id",r.student_id).maybeSingle();
    if(assignedJobError)throw assignedJobError;
    if(assignedJob){
     assignedJobStatus=String(assignedJob.status||"");
     const {data:approvedRequest,error:approvedRequestError}=await db.from("local_lab_requests")
      .select("id").eq("id",assignedJob.local_lab_request_id).eq("student_id",r.student_id)
      .eq("course_id",assignedJob.course_id).eq("status","approved").maybeSingle();
     if(approvedRequestError)throw approvedRequestError;
     const {data:consentRow,error:consentError}=await db.from("local_lab_install_consents")
      .select("id").eq("setup_job_id",assignedJob.id).eq("student_id",r.student_id).maybeSingle();
     if(consentError)throw consentError;
     if(approvedRequest&&!consentRow&&["queued","claimed","running","verification"].includes(assignedJobStatus)){
      return json({success:true,job:null,queued_job:assignedJob,execution_enabled:true,
       reason_code:"student_consent_required",
       message:"Your approved Local Lab is ready. Select Start Lab Setup in the Student Portal to authorize installation on this computer."});
     }
    }
   }
   // Keep claim failures distinguishable from runner connectivity and host-preflight failures.
   // Never log runner tokens, lease tokens, or other credentials.
   // Recover an expired verification lease after a legitimate credential rotation.
   // Device identity is stable across repair/re-enrollment; runner_id is not.
   // Rebind only the same student's same-device job, with explicit consent,
   // an approved request, and an already-expired lease. Never take over a live lease.
   let verificationRecovery:any=null;
   if(r.job_id){
    const {data:recoverable,error:recoverableError}=await db.from("local_lab_setup_jobs")
     .select("id,status,local_lab_request_id,student_id,course_id,agent_id,claimed_by_runner_id,lease_expires_at")
     .eq("id",r.job_id).eq("student_id",r.student_id).maybeSingle();
    if(recoverableError)throw recoverableError;
    if(recoverable&&["claimed","running","verification"].includes(String(recoverable.status||""))&&
       recoverable.agent_id===r.device_id&&recoverable.lease_expires_at&&
       Date.parse(recoverable.lease_expires_at)<=Date.now()){
     const {data:approved,error:approvedError}=await db.from("local_lab_requests").select("id")
      .eq("id",recoverable.local_lab_request_id).eq("student_id",r.student_id)
      .eq("course_id",recoverable.course_id).eq("status","approved").maybeSingle();
     if(approvedError)throw approvedError;
     const {data:consent,error:consentError}=await db.from("local_lab_install_consents").select("id")
      .eq("setup_job_id",recoverable.id).eq("student_id",r.student_id).maybeSingle();
     if(consentError)throw consentError;
     if(approved&&consent){
      const {data:rebound,error:rebindError}=await db.from("local_lab_setup_jobs")
       .update({claimed_by_runner_id:r.id,updated_at:claimHeartbeatAt})
       .eq("id",recoverable.id).eq("student_id",r.student_id).eq("agent_id",r.device_id)
       .eq("status",recoverable.status).lte("lease_expires_at",claimHeartbeatAt)
       .select("id").maybeSingle();
      if(rebindError)throw rebindError;
      verificationRecovery={attempted:true,rebound:!!rebound,job_status:recoverable.status,device_match:true,lease_expired:true};
     }
    }else if(recoverable){
     verificationRecovery={attempted:false,job_status:recoverable.status,device_match:recoverable.agent_id===r.device_id,
      lease_expired:recoverable.lease_expires_at?Date.parse(recoverable.lease_expires_at)<=Date.now():null};
    }
   }
   diagnosticContext={
    operation:"claim",
    verification_recovery:verificationRecovery,
    rpc:"claim_local_lab_setup_job_v436",
    runner_id:r.id,
    student_id:r.student_id,
    assigned_job_id:r.job_id||null,
    assigned_job_status:assignedJobStatus,
    device_id:r.device_id
   };
   const {data:claimed,error:claimError}=await db.rpc("claim_local_lab_setup_job_v436",{
    p_runner_id:r.id,p_device_id:r.device_id,p_lease_seconds:600
   });
   if(claimError){
    console.error("local-lab-claim-rpc-failed",JSON.stringify({
     ...diagnosticContext,
     ...errorInfo(claimError)
    }));
    throw claimError;
   }
   diagnosticContext={};
   const lease=Array.isArray(claimed)?claimed[0]:null;
   if(!lease){
    // Return actionable, non-secret readiness and assignment diagnostics. Do not
    // bypass the database lease RPC: a missing lease must never start provisioning.
    let assignedJobDiagnostic:any=null;
    if(r.job_id){
     const {data:diagnosticJob,error:diagnosticJobError}=await db.from("local_lab_setup_jobs")
      .select("id,status,student_id,course_id,local_lab_request_id,claimed_by_runner_id,lease_expires_at")
      .eq("id",r.job_id).eq("student_id",r.student_id).maybeSingle();
     if(diagnosticJobError)throw diagnosticJobError;
     if(diagnosticJob)assignedJobDiagnostic={
      status:String(diagnosticJob.status||""),
      student_matches:diagnosticJob.student_id===r.student_id,
      course_id_present:!!diagnosticJob.course_id,
      request_id_present:!!diagnosticJob.local_lab_request_id,
      claimed_by_this_runner:diagnosticJob.claimed_by_runner_id===r.id,
      lease_expired:diagnosticJob.lease_expires_at?Date.parse(diagnosticJob.lease_expires_at)<=Date.now():null
     };
    }
    return json({success:true,job:null,execution_enabled:true,
     reason_code:r.job_id?"job_not_claimable":"no_job_assigned",
     assigned_job_status:assignedJobStatus,
     assigned_job_diagnostic:assignedJobDiagnostic,
     verification_recovery:verificationRecovery,
     reason_code:r.job_id&&assignedJobStatus==="verification"&&assignedJobDiagnostic?.lease_expired===false?"job_verification_in_progress":(r.job_id?"job_not_claimable":"no_job_assigned"),
     readiness:{installer_enabled:installerEnabled,executor_ready:executorReady,signing_key_configured:!!privatePem,manifest_configured:!!templateRaw,manifest_ready:manifestReady,host_preflight_ready:hostReady,host_preflight_fresh:preflightFresh},
     message:r.job_id&&assignedJobStatus==="verification"&&assignedJobDiagnostic?.lease_expired===false
      ?"The Local Lab job is still under an active verification lease on this device. The runner will wait for that verification attempt to finish; no second VM will be started."
      :r.job_id
      ?"An approved Local Lab job is assigned, but the database claim service did not issue a lease. Review assigned_job_diagnostic and verification_recovery. Provisioning was not started."
      :"Your computer is connected. Waiting for an approved Local Lab setup job to be assigned."});
   }
   return json({success:true,execution_enabled:true,job:{
    id:lease.job_id,request_id:lease.request_id,student_id:lease.student_id,course_id:lease.course_id,
    course_name:lease.course_name,attempt_count:lease.attempt_count,lease_token:lease.lease_token,
    lease_expires_at:lease.lease_expires_at
   },message:"A Local Lab setup job was securely leased to this runner."});
  }
  if(action==="manifest"){
   const jobId=String(b.job_id||"").trim(),leaseToken=String(b.lease_token||"");
   if(!/^[0-9a-f-]{36}$/i.test(jobId)||!/^[0-9a-f]{64}$/.test(leaseToken))
    return json({success:false,error:"A valid job ID and lease token are required."},400);
   const {data:job,error:jobError}=await db.from("local_lab_setup_jobs")
    .select("id,local_lab_request_id,student_id,course_id,course_name,status,claimed_by_runner_id,lease_token_hash,lease_expires_at")
    .eq("id",jobId).eq("claimed_by_runner_id",r.id).maybeSingle();
   if(jobError)throw jobError;
   if(!job||job.status!=="claimed"&&job.status!=="running"||job.lease_expires_at===null||
      Date.parse(job.lease_expires_at)<=Date.now()||job.lease_token_hash!==await hash(leaseToken))
    return json({success:false,error:"This runner does not hold an active lease for the requested job."},409);
   const {data:consent,error:consentError}=await db.from("local_lab_install_consents")
    .select("id").eq("setup_job_id",job.id).eq("student_id",job.student_id).maybeSingle();
   if(consentError)throw consentError;
   if(!consent)return json({success:false,error:"Student installation consent is required before an installer manifest can be issued."},403);

   const privatePem=Deno.env.get("LOCAL_LAB_MANIFEST_SIGNING_PRIVATE_KEY")||"";
   const templateRaw=Deno.env.get("LOCAL_LAB_INSTALL_MANIFEST_JSON")||"";
   if(!privatePem||!templateRaw)return json({success:false,error:"The signed installer manifest is not configured yet. Your setup remains safely queued."},503);
   let template:any;
   try{template=JSON.parse(templateRaw);}catch{return json({success:false,error:"The installer manifest configuration is not valid JSON."},503);}
   const coursePackageKeys=["devops","devsecops_practitioner","advanced_devsecops","genai_llm_practitioner","ai_powered_devsecops"];
   const guestPackageMap=template.guest_packages_by_course;
   const guestPackageMapValid=!!guestPackageMap&&typeof guestPackageMap==="object"&&!Array.isArray(guestPackageMap)&&
    coursePackageKeys.every((key)=>Array.isArray(guestPackageMap[key])&&guestPackageMap[key].length>=1&&guestPackageMap[key].length<=50&&
     guestPackageMap[key].every((name:any)=>typeof name==="string"&&/^[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}$/.test(name))&&new Set(guestPackageMap[key]).size===guestPackageMap[key].length);
   if(template.schema_version!=="1"||!Array.isArray(template.packages)||template.packages.length>10||!template.guest_vm||!guestPackageMapValid)
    return json({success:false,error:"The signed installer manifest must contain schema_version 1, a guest_vm definition, up to 10 Windows prerequisites and valid package lists for all five supported courses."},503);
   const guest=template.guest_vm;
   const isoUrl=String(guest.provisioning_iso_url||"");
   const isoHash=String(guest.provisioning_iso_sha256||"");
   let parsedIso:URL;
   try{parsedIso=new URL(isoUrl);}catch{return json({success:false,error:"The Rocky Linux unattended provisioning ISO URL is invalid."},503);}
   const courseKey=String(job.course_name||"").toLowerCase().replace(/[^a-z0-9]+/g,"_").replace(/^_+|_+$/g,"");
   const courseSizing:Record<string,{cpus:number;ram_gb:number;disk_gb:number}>={
    devops:{cpus:2,ram_gb:6,disk_gb:20},
    devsecops_practitioner:{cpus:2,ram_gb:6,disk_gb:25},
    advanced_devsecops:{cpus:2,ram_gb:6,disk_gb:30},
    genai_llm_practitioner:{cpus:2,ram_gb:6,disk_gb:30},
    ai_powered_devsecops:{cpus:2,ram_gb:6,disk_gb:30}
   };
   const normalizedCourseKey=courseKey.includes("ai_powered")?"ai_powered_devsecops":courseKey.includes("genai")||courseKey.includes("llm")?"genai_llm_practitioner":courseKey.includes("advanced")&&courseKey.includes("devsecops")?"advanced_devsecops":courseKey.includes("devsecops")?"devsecops_practitioner":courseKey.startsWith("devops")?"devops":courseKey;
   const courseGuestPackages=template.guest_packages_by_course[normalizedCourseKey];
   if(!Array.isArray(courseGuestPackages)||courseGuestPackages.length<1||courseGuestPackages.length>50||
      !courseGuestPackages.every((name:any)=>typeof name==="string"&&/^[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}$/.test(name))||
      new Set(courseGuestPackages).size!==courseGuestPackages.length)
    return json({success:false,error:"No valid signed Rocky Linux package list is configured for this course. The job remains uncompleted."},503);
   const stagedCourse=template.guest_package_stages_by_course?.[normalizedCourseKey]||{pre_packages:[],course_packages:courseGuestPackages,post_packages:[]};
   const packageStages={pre_packages:stagedCourse.pre_packages||[],course_packages:stagedCourse.course_packages||courseGuestPackages,post_packages:stagedCourse.post_packages||[]};
   const allStagePackages=[...packageStages.pre_packages,...packageStages.course_packages,...packageStages.post_packages];
   const validStage=(list:any)=>Array.isArray(list)&&list.length<=50&&list.every((name:any)=>typeof name==="string"&&/^[A-Za-z0-9][A-Za-z0-9._+:-]{0,79}$/.test(name))&&new Set(list).size===list.length;
   if(!validStage(packageStages.pre_packages)||!validStage(packageStages.course_packages)||!validStage(packageStages.post_packages)||
      packageStages.course_packages.length<1||allStagePackages.length<1||allStagePackages.length>50||new Set(allStagePackages).size!==allStagePackages.length)
    return json({success:false,error:"The signed pre/course/post package stages are invalid or contain duplicate package names."},503);
   const sizing=courseSizing[normalizedCourseKey];
   if(parsedIso.protocol!=="https:"||! /^[a-f0-9]{64}$/i.test(isoHash)||!sizing)
    return json({success:false,error:"guest_vm requires an HTTPS provisioning ISO with SHA-256 and a recognized course resource profile."},503);
   const guestVm={provisioning_iso_url:isoUrl,provisioning_iso_sha256:isoHash.toLowerCase(),installation_method:"kickstart",installation_type:"minimal",architecture:"x86_64",enable_ssh:true,guest_bootstrap:true,...sizing,os_type:"RedHat_64"};
   const packages=template.packages.map((p:any)=>{
    const product=String(p.product_code||"");
    if(!/^\{[0-9a-f-]{36}\}$/i.test(product))throw new Error("Every MSI package must include a valid Windows product_code.");
    const urlValue=String(p.url||"");
    const parsed=new URL(urlValue);
    if(parsed.protocol!=="https:"||!/^([a-f0-9]{64})$/i.test(String(p.sha256||"")))throw new Error("Each package requires an HTTPS URL and SHA-256 hash.");
    return {id:String(p.id||"").slice(0,60),name:String(p.name||"Approved Windows prerequisite").slice(0,100),
     type:"msi",url:urlValue,sha256:String(p.sha256).toLowerCase(),product_code:product};
   });
   const issuedAt=new Date().toISOString(),expiresAt=new Date(Date.now()+10*60*1000).toISOString();
   const guestPackages=allStagePackages.map((name:any)=>String(name));
   const signedPackageStages={pre_packages:packageStages.pre_packages.map((name:any)=>String(name)),
    course_packages:packageStages.course_packages.map((name:any)=>String(name)),
    post_packages:packageStages.post_packages.map((name:any)=>String(name))};
   const payload={schema_version:"1",job_id:job.id,request_id:job.local_lab_request_id,student_id:job.student_id,
    course_id:job.course_id,course_name:job.course_name,issued_at:issuedAt,expires_at:expiresAt,guest_vm:guestVm,packages,
    guest_packages:guestPackages,guest_package_stages:signedPackageStages};
   const pemBody=privatePem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,"");
   const privateBytes=Uint8Array.from(atob(pemBody),c=>c.charCodeAt(0));
   const signingKey=await crypto.subtle.importKey("pkcs8",privateBytes,{name:"RSA-PSS",hash:"SHA-256"},false,["sign"]);
   const payloadJson=JSON.stringify(payload);
   const payloadBytes=new TextEncoder().encode(payloadJson);
   const signature=await crypto.subtle.sign({name:"RSA-PSS",saltLength:32},signingKey,payloadBytes);
   // Return the exact signed UTF-8 JSON string. The Windows runner verifies these
   // exact bytes instead of re-serializing an object with PowerShell-specific rules.
   return json({success:true,payload_json:payloadJson,signature:hex(signature),signature_algorithm:"RSA-PSS-SHA256"});
  }
  if(action==="lease_update"){
   const jobId=String(b.job_id||"").trim();
   const leaseToken=String(b.lease_token||"");
   const mode=String(b.mode||"update");
   if(!/^[0-9a-f]{64}$/.test(leaseToken))return json({success:false,error:"A valid job lease token is required."},401);
   if(!/^[0-9a-f-]{36}$/i.test(jobId))return json({success:false,error:"A valid job ID is required."},400);
   if(!["renew","update"].includes(mode))return json({success:false,error:"Unsupported lease update mode."},400);
   const requestedStatus=mode==="update"?String(b.status||"running"):null;
   const healthReport=b.health_report&&typeof b.health_report==="object"?b.health_report:null;
   if(requestedStatus==="completed"){
    const checks=["guest_os","ssh","sudo","network","disk","course_packages","all_passed"];
    if(!healthReport||healthReport.schema_version!==1||checks.some((key)=>healthReport[key]!==true)||
       !Array.isArray(healthReport.installed_packages)||healthReport.installed_packages.length<1||healthReport.installed_packages.length>50||
       Number(healthReport.package_count)!==healthReport.installed_packages.length||Number(b.progress)!==100)
     return json({success:false,error:"Completion requires a passing v1 guest health report, verified course packages and 100% progress. Lab Ready was not recorded."},409);
   }
   const {data:rows,error}=await db.rpc("report_local_lab_job_v440",{
    p_runner_id:r.id,p_job_id:jobId,p_lease_token:leaseToken,p_action:mode,
    p_status:requestedStatus,
    p_progress:mode==="update"?Math.max(0,Math.min(100,Number(b.progress)||0)):null,
    p_message:mode==="update"?String(b.message||"Runner update").replace(/[\r\n\t]+/g," ").slice(0,400):null,
    p_step:mode==="update"?String(b.step||"").slice(0,80):null,
    p_lease_seconds:600,
    p_health_report:requestedStatus==="completed"?healthReport:null
   });
   if(error){
    // Emit a focused server-side record for the lease RPC failure.
    // Never log the raw lease token.
    console.error("local-lab-lease-update-rpc-failed",JSON.stringify({
     action:"lease_update",
     rpc:"report_local_lab_job_v440",
     runner_id:r.id,
     job_id:jobId,
     mode,
     requested_status:requestedStatus,
     ...errorInfo(error)
    }));
    throw error;
   }
   const job=Array.isArray(rows)?rows[0]:null;
   if(!job)return json({success:false,error:"Lease update returned no job."},409);
   return json({success:true,job});
  }
  if(action==="update"){
   if(r.job_id)return json({success:false,error:"This runner is assigned to a lease-managed job. Use the authenticated lease_update action."},409);
   const progress=Math.max(0,Math.min(100,Number(b.progress)||0)),status=String(b.status||"running");
   if(!["running","verification","completed","failed","cancelled"].includes(status))return json({success:false,error:"Invalid job status"},400);
   const message=String(b.message||"Runner update").replace(/[\r\n\t]+/g," ").slice(0,400);
   const {data:job,error}=await db.from("local_lab_setup_jobs").update({status,progress,message,agent_id:r.device_id,agent_hostname:String(b.hostname||"").slice(0,120),agent_version:String(b.runner_version||"v325").slice(0,40),updated_at:now,completed_at:["completed","failed","cancelled"].includes(status)?now:null}).eq("id",r.job_id).eq("student_id",r.student_id).in("status",["queued","claimed","running","verification"]).select("id,status,progress").maybeSingle();
   if(error)throw error;if(!job)return json({success:false,error:"No active job is assigned to this runner"},409);
   await db.from("local_lab_runner_events").insert({runner_id:r.id,job_id:r.job_id,event_type:status,progress,message,details:{step:String(b.step||"").slice(0,80)}});
   return json({success:true,job});
  }
  if(action==="status")return json({success:true,runner_id:r.id,status:r.status,job_id:r.job_id});
  return json({success:false,error:"Unsupported runner action"},400);
 }catch(e){
  const info=errorInfo(e);
  const requestId=crypto.randomUUID();
  console.error("local-lab-runner",JSON.stringify({
   request_id:requestId,action:actionName,...diagnosticContext,...info
  }));
  // Return actionable database diagnostics to the authenticated runner.
  // Do not include credentials, request headers, or lease tokens.
  return json({
   success:false,
   error:"Local Lab backend operation failed.",
   request_id:requestId,
   action:actionName,
   code:info.code||null,
   diagnostic_message:info.error,
   diagnostic_details:info.details||null,
   diagnostic_hint:info.hint||null
  },500);
 }
});
