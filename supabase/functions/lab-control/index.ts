// NextGen Lab Control — v313 recovery patch based on the supplied v312 website archive.
// Requires SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY. Never expose these to the browser.
// E2E read/write actions are server-side gated by E2E_WRITE_ENABLED.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status=200) => new Response(JSON.stringify(body), {
  status, headers: { ...cors, "Content-Type": "application/json" },
});
Deno.serve(async (req) => {
  let stage = "request_received";
  let body: any = {}; // Keep request context available to the outer catch handler.
  let action = "unknown";
  const requestId = crypto.randomUUID();
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({success:false,error:"Method not allowed"},405);
  try {
    stage = "supabase_configuration";
    const url=Deno.env.get("SUPABASE_URL");
    const serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if(!url||!serviceKey) return json({success:false,error:"Server configuration is incomplete."},503);
    stage = "request_authentication";
    const auth=req.headers.get("Authorization")||"";
    if(!auth.startsWith("Bearer ")) return json({success:false,error:"Authentication required."},401);
    const admin=createClient(url,serviceKey,{auth:{persistSession:false}});
    const token=auth.slice(7);
    const {data:{user},error:userError}=await admin.auth.getUser(token);
    if(userError||!user) return json({success:false,error:"Invalid or expired Supabase session."},401);
    stage = "request_body";
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return json({success:false,error:"Request body must be a JSON object."},400);
      body = parsed;
    } catch {
      return json({success:false,error:"Request body contains invalid JSON."},400);
    }
    action=String(body.action||"");
    stage = "role_check";
    const {data:profile,error:profileError}=await admin.from("profiles").select("role,status").eq("id",user.id).maybeSingle();
    if(profileError) throw new Error(`Account role lookup failed: ${profileError.message}`);
    if(profile?.role!=="admin" && action!=="student_launch") return json({success:false,error:"Administrator access required."},403);
    if(profile?.role==="admin" && profile.status!=="active") return json({success:false,error:"This administrator account is inactive."},403);

    // Supabase Auth getUser() above validates the access token. Read its signed AAL
    // claim and require aal2 for administrative mutations; never trust a client body flag.
    const adminWriteActions=new Set(["request","approve","reject","reopen","retry_approval_email","extend","delete","destroy","workspace_update","workspace_delete","save_provider_config","save_cost_profile","e2e_create_workspace_node","e2e_workspace_action","e2e_sync_workspace_node","preflight_run","preflight_host_request","preflight_host_retry","local_lab_admin_assign","local_lab_request_approve","local_lab_request_reject","local_lab_request_delete","local_setup_job_cancel","local_setup_job_delete","runner_enrollment_create","runner_enrollment_revoke"]);
    if(profile?.role==="admin" && adminWriteActions.has(action)) {
      try {
        const payloadPart=token.split(".")[1];
        const normalized=payloadPart.replace(/-/g,"+").replace(/_/g,"/");
        const claims=JSON.parse(atob(normalized.padEnd(Math.ceil(normalized.length/4)*4,"=")));
        if(claims.aal!=="aal2") return json({success:false,error:"Administrator MFA verification is required. Complete the MFA challenge and retry."},403);
      } catch {
        return json({success:false,error:"Unable to verify administrator MFA assurance. Sign in again and complete MFA verification."},403);
      }
    }

    // Admin deployment listing uses the service-role client after the admin role check.
    // This avoids an empty approval queue when browser-side RLS policies are incomplete.
    if(action==="admin_list_deployments") {
      stage="admin_list_deployments";
      // Compatibility-first projection: query only stable core columns first.
      // Optional columns are added in a second pass so an unapplied migration
      // cannot take down the entire Admin Portal deployment list.
      const coreColumns="id,deployment_type,partner_name,course_name,student_count,status,expires_at,created_at";
      let deploymentResult=await admin.from("lab_deployments")
        .select(coreColumns)
        .order("created_at",{ascending:false}).limit(300);
      if(deploymentResult.error) {
        throw new Error(`Unable to load lab deployments from lab_deployments: ${deploymentResult.error.message}`);
      }
      let allDeployments:any[]=deploymentResult.data||[];
      const optionalColumns=[
        "student_id","student_name","rejection_reason","course_id","template_key","lab_platform"
      ];
      // Fetch optional fields separately. A missing optional column is logged
      // in the response diagnostics but never blocks the core deployment list.
      let optionalFieldsAvailable=true;
      if(allDeployments.length) {
        const optionalResult=await admin.from("lab_deployments")
          .select(`id,${optionalColumns.join(",")}`)
          .in("id",allDeployments.map((d:any)=>d.id).filter(Boolean));
        optionalFieldsAvailable=!optionalResult.error;
        if(!optionalResult.error) {
          const optionalById=new Map((optionalResult.data||[]).map((d:any)=>[String(d.id),d]));
          allDeployments=allDeployments.map((d:any)=>({...d,...(optionalById.get(String(d.id))||{})}));
        }
      }
      // Keep internal/NextGen rows and rows with a missing type; do not silently hide
      // requests because of case or whitespace differences in deployment_type.
      const deployments=allDeployments.filter((d:any)=>{
        const type=String(d.deployment_type||"").trim().toLowerCase();
        return !type || !["external","partner","external_labs"].includes(type);
      });
      const deploymentIds=deployments.map((d:any)=>d.id).filter(Boolean);
      const workspaceCounts:Record<string,number>={};
      let workspaceCountsAvailable=true;
      if(deploymentIds.length) {
        const {data:workspaceRows,error:workspaceError}=await admin.from("lab_workspaces")
          .select("id,deployment_id").in("deployment_id",deploymentIds).limit(5000);
        if(workspaceError) {
          // Workspace counts are supplementary UI metadata. Keep the deployment
          // queue available even if the workspace table/schema is behind.
          workspaceCountsAvailable=false;
          console.warn("admin_list_deployments: workspace counts unavailable",workspaceError.message);
        } else {
          for(const w of workspaceRows||[]) {
            const key=String(w.deployment_id);
            workspaceCounts[key]=(workspaceCounts[key]||0)+1;
          }
        }
      }
      return json({
        success:true,deployments,workspace_counts:workspaceCounts,total:deployments.length,
        source:"admin_service_role",
        diagnostics:{
          optional_deployment_fields_available:optionalFieldsAvailable,
          workspace_counts_available:workspaceCountsAvailable
        }
      });
    }

        // Infrastructure Preflight v319. All writes use the service-role client after admin + MFA validation.
    if(action==="preflight_latest") {
      stage="preflight_latest";
      const {data,error}=await admin.from("infrastructure_preflight_runs").select("id,scope,deployment_type,status,checks,summary,created_at,executed_by").order("created_at",{ascending:false}).limit(20);
      if(error) throw new Error(`Unable to load preflight history: ${error.message}`);
      const latest=new Map<string,any>(); for(const row of data||[]) if(!latest.has(row.scope)) latest.set(row.scope,row);
      const staleCutoff=new Date(Date.now()-10*60*1000).toISOString();
      const {error:expireError}=await admin.from("infrastructure_host_preflight_jobs").update({status:"expired",message:"Host agent did not complete this request within 10 minutes. Check agent connectivity and retry.",updated_at:new Date().toISOString()}).in("status",["queued","leased"]).lt("updated_at",staleCutoff);
      if(expireError) throw new Error(`Unable to expire stale host-check jobs: ${expireError.message}`);
      const {data:jobs,error:jobError}=await admin.from("infrastructure_host_preflight_jobs").select("id,status,message,created_at,updated_at,agent_id,target,attempts").order("created_at",{ascending:false}).limit(5);
      if(jobError) throw new Error(`Unable to load automatic host-check status: ${jobError.message}`);
      const {data:agents,error:agentError}=await admin.from("infrastructure_host_preflight_agents").select("agent_id,hostname,public_ip,agent_version,last_seen_at,status,last_error").order("last_seen_at",{ascending:false}).limit(5);
      if(agentError) throw new Error(`Unable to load VPS agent heartbeat status: ${agentError.message}`);
      return json({success:true,records:[...latest.values()],history:data||[],agent_jobs:jobs||[],agents:agents||[]});
    }
    if(action==="preflight_host_request") {
      stage="preflight_host_request";
      const publicIp=String(body.public_ip||Deno.env.get("E2E_EXISTING_PUBLIC_IP")||"").trim();
      const instanceName=String(body.instance_name||Deno.env.get("E2E_EXISTING_INSTANCE_NAME")||"").trim();
      if(!publicIp && !instanceName) return json({success:false,error:"Configure the existing VPS public IP or instance name in the Admin Portal before requesting host checks."},400);
      const {data:pending,error:pendingError}=await admin.from("infrastructure_host_preflight_jobs").select("id,status,created_at").in("status",["queued","leased"]).order("created_at",{ascending:false}).limit(1).maybeSingle();
      if(pendingError) throw new Error(`Unable to inspect host-check queue: ${pendingError.message}`);
      if(pending) return json({success:true,job:pending,message:"A host-check request is already queued or being processed by the VPS agent."});
      const {data:job,error}=await admin.from("infrastructure_host_preflight_jobs").insert({status:"queued",target:{public_ip:publicIp,instance_name:instanceName},requested_by:user.id}).select("id,status,created_at").single();
      if(error) throw new Error(`Unable to queue automatic host checks: ${error.message}`);
      return json({success:true,job,message:"Automatic VPS checks queued. The authenticated host agent will collect read-only system, Docker, K3s, storage, firewall, DNS and HTTPS results."});
    }
    if(action==="preflight_host_retry") {
      stage="preflight_host_retry";
      const priorId=String(body.job_id||"").trim();
      if(!priorId) return json({success:false,error:"Select a failed or expired host-check job to retry."},400);
      const {data:prior,error:priorError}=await admin.from("infrastructure_host_preflight_jobs").select("id,status,target,attempts").eq("id",priorId).single();
      if(priorError||!prior) return json({success:false,error:"Previous host-check job was not found."},404);
      if(!["failed","expired"].includes(prior.status)) return json({success:false,error:"Only failed or expired host-check jobs can be retried."},409);
      if(Number(prior.attempts||0)>=3) return json({success:false,error:"This host-check job has reached the three-attempt retry limit. Review the agent logs before creating a new request."},409);
      const targetIp=String(prior.target?.public_ip||"");
      if(!targetIp) return json({success:false,error:"The previous job has no target public IP. Create a new request after configuring the VPS IP."},409);
      const {data:job,error}=await admin.from("infrastructure_host_preflight_jobs").insert({status:"queued",target:prior.target,requested_by:user.id,attempts:Number(prior.attempts||0)+1}).select("id,status,created_at,attempts").single();
      if(error) throw new Error(`Unable to retry host-check job: ${error.message}`);
      return json({success:true,job,message:`Host checks queued again for ${targetIp} (attempt ${job.attempts} of 3).`});
    }

    // Send one approval notification per allocated student workspace. Email failure never
    // rolls back an already-committed approval. Delivery attempts are recorded server-side.
    const sendApprovalNotifications = async (deploymentId: string, forceResend = false) => {
      const {data:deployment,error:deploymentError}=await admin.from("lab_deployments")
        .select("id,course_name,student_count,status,expires_at").eq("id",deploymentId).single();
      if(deploymentError||!deployment) throw new Error("Approved deployment could not be loaded for email notification.");
      if(deployment.status!=="approved") throw new Error("Approval emails can only be sent for approved deployments.");
      const {data:workspaces,error:workspaceError}=await admin.from("lab_workspaces")
        .select("id,student_id,status,expires_at").eq("deployment_id",deploymentId);
      if(workspaceError) throw new Error(`Unable to load approved student workspaces: ${workspaceError.message}`);
      const resendKey=Deno.env.get("RESEND_API_KEY")||"";
      const from=Deno.env.get("LAB_NOTIFICATION_FROM_EMAIL")||Deno.env.get("CERTIFICATE_FROM_EMAIL")||"";
      if(!resendKey||!from) return {sent:0,skipped:0,failed:(workspaces||[]).length,not_configured:true};
      const esc=(value:unknown)=>String(value??"").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/'/g,"&#39;");
      const site=(Deno.env.get("SITE_URL")||"https://nextgendevsecops.in").replace(/\/$/,"");
      let sent=0,skipped=0,failed=0;
      for(const workspace of workspaces||[]) {
        const {data:existing}=await admin.from("lab_notification_events").select("id,status")
          .eq("deployment_id",deploymentId).eq("workspace_id",workspace.id).eq("event_type","student_approval").maybeSingle();
        if(existing?.status==="sent"&&!forceResend){skipped++;continue;}
        const {data:userResult,error:userError}=await admin.auth.admin.getUserById(workspace.student_id);
        const email=userResult?.user?.email?.trim().toLowerCase()||"";
        const eventPayload={deployment_id:deploymentId,workspace_id:workspace.id,student_id:workspace.student_id,
          recipient_email:email||null,event_type:"student_approval",status:"pending",error_message:null,updated_at:new Date().toISOString()};
        const {data:event,error:eventError}=await admin.from("lab_notification_events")
          .upsert(eventPayload,{onConflict:"deployment_id,workspace_id,event_type"}).select("id,attempts").single();
        if(eventError){console.error("approval email event could not be recorded",JSON.stringify({deployment_id:deploymentId,workspace_id:workspace.id}));failed++;continue;}
        if(userError||!email){
          await admin.from("lab_notification_events").update({status:"failed",attempts:Number(event.attempts||0)+1,error_message:"Student email address is unavailable in Supabase Auth.",updated_at:new Date().toISOString()}).eq("id",event.id);
          failed++;continue;
        }
        const portalUrl=`${site}/student-portal/`;
        const html=`<div style="margin:0;padding:32px 16px;background:#f3f6fb;font-family:Arial,Helvetica,sans-serif;color:#17243b"><div style="max-width:640px;margin:0 auto;background:#ffffff;border:1px solid #e2e8f0;border-radius:14px;overflow:hidden"><div style="padding:28px 32px;background:#10213b;color:#ffffff"><p style="margin:0 0 8px;color:#9bdcff;font-size:12px;font-weight:700;letter-spacing:1.4px;text-transform:uppercase">NextGen DevSecOps AI</p><h1 style="margin:0;font-size:25px;line-height:1.3">Your cloud lab is approved</h1></div><div style="padding:28px 32px"><p style="margin:0 0 16px;font-size:16px;line-height:1.65">Good news! Your lab workspace has been <strong>approved and is now queued for setup</strong>.</p><p style="margin:0 0 20px;font-size:15px;line-height:1.7;color:#42516a">Our team is preparing your cloud lab environment. <strong>The VPS has not yet been provisioned</strong>, so your lab access details are not available at this stage.</p><div style="margin:0 0 22px;padding:16px 18px;background:#fff8e7;border:1px solid #f2d58b;border-radius:9px"><p style="margin:0;font-size:14px;line-height:1.6;color:#624b16">We will send you another email when your environment has been successfully provisioned and is ready to use.</p></div><table role="presentation" style="width:100%;border-collapse:collapse;margin:0 0 24px;font-size:14px"><tr><td style="padding:11px 8px;border-bottom:1px solid #e8edf4;color:#64748b">Course</td><td style="padding:11px 8px;border-bottom:1px solid #e8edf4;font-weight:600;color:#17243b">${esc(deployment.course_name)}</td></tr><tr><td style="padding:11px 8px;border-bottom:1px solid #e8edf4;color:#64748b">Workspace status</td><td style="padding:11px 8px;border-bottom:1px solid #e8edf4;font-weight:600;color:#17243b">${esc(workspace.status)}</td></tr><tr><td style="padding:11px 8px;color:#64748b">Reference</td><td style="padding:11px 8px;color:#17243b;font-size:12px;word-break:break-all">${esc(deployment.id)}</td></tr></table><p style="margin:0 0 22px;font-size:15px;line-height:1.7;color:#42516a">In the meantime, visit the Student Portal to check your workspace status and follow updates.</p><p style="margin:0 0 26px"><a href="${esc(portalUrl)}" style="display:inline-block;padding:13px 20px;border-radius:8px;background:#185abd;color:#ffffff;text-decoration:none;font-weight:700">Open Student Portal</a></p><p style="margin:0;font-size:14px;line-height:1.7;color:#42516a">Thank you for choosing <strong>NextGen DevSecOps AI</strong>. We look forward to supporting your hands-on learning journey!</p></div><div style="padding:16px 32px;background:#f8fafc;border-top:1px solid #e8edf4;color:#718096;font-size:12px">This is an automated update about your NextGen cloud lab workspace.</div></div></div>`;
        const textBody=`Your cloud lab is approved

Good news! Your lab workspace has been approved and is now queued for setup.

Our team is preparing your cloud lab environment. The VPS has not yet been provisioned, so your lab access details are not available at this stage.

We will send you another email when your environment has been successfully provisioned and is ready to use.

Course: ${deployment.course_name}
Workspace status: ${workspace.status}
Reference: ${deployment.id}

In the meantime, visit the Student Portal to check your workspace status and follow updates: ${portalUrl}

Thank you for choosing NextGen DevSecOps AI. We look forward to supporting your hands-on learning journey!`;
        try{
          const response=await fetch("https://api.resend.com/emails",{method:"POST",headers:{"Authorization":`Bearer ${resendKey}`,"Content-Type":"application/json","Idempotency-Key":`lab-approval-${deploymentId}-${workspace.id}-${forceResend?crypto.randomUUID():"initial"}`},body:JSON.stringify({from,to:[email],subject:`Your NextGen Cloud Lab is Approved – ${deployment.course_name}`,html,text:textBody}),signal:AbortSignal.timeout(12000)});
          const responseBody=await response.json().catch(()=>({}));
          if(!response.ok) throw new Error(`Resend returned HTTP ${response.status}`);
          await admin.from("lab_notification_events").update({status:"sent",resend_id:responseBody.id||null,sent_at:new Date().toISOString(),attempts:Number(event.attempts||0)+1,error_message:null,updated_at:new Date().toISOString()}).eq("id",event.id);
          sent++;
        }catch(mailError){
          await admin.from("lab_notification_events").update({status:"failed",attempts:Number(event.attempts||0)+1,error_message:mailError instanceof Error?mailError.message:"Email delivery failed",updated_at:new Date().toISOString()}).eq("id",event.id);
          console.error("student approval email failed",JSON.stringify({deployment_id:deploymentId,workspace_id:workspace.id}));failed++;
        }
      }
      return {sent,skipped,failed,not_configured:false};
    };

    // E2E Networks read-only API integration. This allowlist contains GET calls only.
    stage = `action_dispatch:${action || "unknown"}`;
    const e2eConfig = () => ({
      // This is the MyAccount API root, not the docs host and not an individual endpoint.
      base: (Deno.env.get("E2E_API_BASE_URL") || "https://api.e2enetworks.com/myaccount").trim().replace(/\/+$/, ""),
      apiKey: Deno.env.get("E2E_API_KEY") || "",
      apiToken: Deno.env.get("E2E_API_TOKEN") || "",
      projectId: Deno.env.get("E2E_PROJECT_ID") || "62333",
      location: Deno.env.get("E2E_LOCATION") || "Chennai",
      // Default is the path documented in the MyAccount OpenAPI spec. Override only
      // when E2E publishes a changed catalogue route; never pin a plan/SKU/image here.
      imageCataloguePath: (Deno.env.get("E2E_IMAGE_CATALOGUE_PATH") || "/api/v1/images/").trim(),
    });
    const e2eReady = (c: ReturnType<typeof e2eConfig>) => Boolean(c.apiKey && c.apiToken && c.projectId && c.location);
    const e2eGet = async (path: string) => {
      const c=e2eConfig();
      if(!e2eReady(c)) throw new Error("Cloud connection credentials are incomplete. Configure the server-side connection secrets.");
      let u:URL;
      try { u=new URL(c.base+path); } catch { throw new Error("Cloud API base URL is invalid. Set E2E_API_BASE_URL to https://api.e2enetworks.com/myaccount."); }
      u.searchParams.set("project_id",c.projectId);
      u.searchParams.set("apikey",c.apiKey);
      u.searchParams.set("location",c.location);
      const response=await fetch(u.toString(),{method:"GET",headers:{"Authorization":`Bearer ${c.apiToken}`,"Accept":"application/json"},signal:AbortSignal.timeout(15000)});
      const raw=await response.text();
      let parsed:any; try{parsed=raw?JSON.parse(raw):{};}catch{parsed={message:raw.slice(0,500)||"Provider returned a non-JSON response."};}
      if(!response.ok) {
        // Include the provider's safe response detail so a 404 can be distinguished
        // from an incorrect API base, retired route, or account/project mismatch.
        const detail=String(parsed?.detail??parsed?.message??parsed?.error??parsed?.errors?.[0]?.message??"").replace(/[\r\n\t]+/g," ").slice(0,240);
        throw new Error(`Cloud API GET ${path} returned HTTP ${response.status}${detail?`: ${detail}`:""}. Check E2E_API_BASE_URL, E2E_IMAGE_CATALOGUE_PATH, project and region secrets.`);
      }
      return parsed;
    };
    const e2eListImageCatalogue = async () => {
      const c=e2eConfig();
      const path=c.imageCataloguePath.startsWith("/")?c.imageCataloguePath:`/${c.imageCataloguePath}`;
      const data:any=await e2eGet(path);
      const candidates=[data,data?.data,data?.results,data?.images,data?.items,data?.data?.results,data?.data?.images,data?.data?.items,data?.data?.results?.images];
      const entries:any[]=candidates.find((v:any)=>Array.isArray(v))||[];
      if(!entries.length) {
        const shape=data&&typeof data==="object"?Object.keys(data).slice(0,20).join(", "):typeof data;
        throw new Error(`The provider catalogue endpoint responded successfully but returned no plan/image entries (response shape: ${shape||"empty"}). Verify the current MyAccount OpenAPI response schema.`);
      }
      return entries;
    };
    if(action==="preflight_run") {
      stage="preflight_run";
      const c=e2eConfig();
      const checks:any[]=[];
      const add=(id:string,ok:boolean,message:string)=>checks.push({id,status:ok?"passed":"failed",message});
      add("credentials",e2eReady(c),e2eReady(c)?"E2E API credentials and project settings are present.":"E2E API credentials or project settings are incomplete.");
      let plans:any[]=[]; let apiOk=false;
      try { plans=await e2eListImageCatalogue(); apiOk=plans.length>0; } catch(e) { checks.push({id:"provider_api",status:"failed",message:String(e instanceof Error?e.message:e).slice(0,300)}); }
      if(!checks.some(x=>x.id==="provider_api")) add("provider_api",apiOk,apiOk?`E2E API responded with ${plans.length} OS/plan entries.`:"E2E API returned no usable OS/plan entries.");
      add("region",Boolean(c.location),`Configured region: ${c.location||"missing"}.`);
      // Validate the same live catalogue entry that the Admin Portal wizard will provision.
      // The selected plan/image from the authenticated admin request takes precedence;
      // server-side defaults remain the fallback for automated student launches.
      const configuredPlan=String(body.plan||Deno.env.get("E2E_PLAN_SKU")||Deno.env.get("NEXTGEN_DEFAULT_CLOUD_PLAN")||"").trim();
      const configuredImage=String(body.image||Deno.env.get("E2E_OS_IMAGE_ID")||Deno.env.get("NEXTGEN_DEFAULT_CLOUD_IMAGE")||"").trim();
      let selectedEntry:any=null; let cataloguePrice:any=null; let priceUnit=""; let priceCurrency="";
      if(apiOk&&configuredPlan&&configuredImage){
        selectedEntry=plans.find((p:any)=>String(p?.plan??p?.plan_id??p?.plan_sku??p?.sku??p?.sku_id??p?.flavour??p?.flavor??p?.flavour_id??p?.flavor_id??p?.slug??p?.configuration_id??p?.configuration_sku??p?.configuration?.id??"").trim().toLowerCase()===configuredPlan.toLowerCase() && String(p?.image??p?.image_id??p?.os_image??p?.os_image_id??p?.image_uuid??p?.image_slug??p?.template_id??p?.image?.id??"").trim().toLowerCase()===configuredImage.toLowerCase() && String(p?.location??p?.region??p?.region_name??c.location).toLowerCase()===c.location.toLowerCase())||null;
        if(selectedEntry){
          const pricing=selectedEntry?.pricing&&typeof selectedEntry.pricing==="object"?selectedEntry.pricing:{};
          cataloguePrice=selectedEntry?.price??selectedEntry?.monthly_price??selectedEntry?.price_per_month??selectedEntry?.hourly_price??selectedEntry?.price_per_hour??selectedEntry?.cost??selectedEntry?.amount??pricing?.monthly??pricing?.monthly_price??pricing?.price_per_month??pricing?.hourly??pricing?.hourly_price??pricing?.price_per_hour??pricing?.amount??pricing?.value??null;
          const rawUnit=String(selectedEntry?.price_unit??selectedEntry?.billing_cycle??selectedEntry?.billing_unit??selectedEntry?.price?.unit??pricing?.unit??(selectedEntry?.hourly_price!==undefined||selectedEntry?.price_per_hour!==undefined||pricing?.hourly_price!==undefined||pricing?.price_per_hour!==undefined?"hour":selectedEntry?.monthly_price!==undefined||selectedEntry?.price_per_month!==undefined||pricing?.monthly_price!==undefined||pricing?.price_per_month!==undefined?"month":"")).toLowerCase();
          priceUnit=/hour|\bhr\b/.test(rawUnit)?"hour":/day/.test(rawUnit)?"day":/month/.test(rawUnit)?"month":"";
          priceCurrency=String(selectedEntry?.currency??selectedEntry?.price_currency??selectedEntry?.price?.currency??pricing?.currency??"").toUpperCase();
        }
      }
      add("plan_sku",Boolean(selectedEntry),selectedEntry?`Exact plan SKU and OS image match the live E2E catalogue for ${c.location}.`:(configuredPlan&&configuredImage?`Configured plan/image was not found in the live E2E catalogue for ${c.location}. Refresh the catalogue and use the exact plan SKU and image ID.`:"Select a plan and OS image from the live E2E catalogue, or configure E2E_PLAN_SKU and E2E_OS_IMAGE_ID server-side."));
      const selectedOs=selectedEntry?.os??selectedEntry?.operating_system??selectedEntry?.os_details??selectedEntry?.image_metadata??selectedEntry?.image_info??selectedEntry?.os_name??selectedEntry?.operating_system_name??{};
      const selectedOsText=String((typeof selectedOs==="string"?selectedOs:selectedOs?.name||selectedOs?.distribution||selectedOs?.family)||selectedEntry?.os_name||selectedEntry?.operating_system_name||selectedEntry?.image_name||selectedEntry?.image_label||selectedEntry?.distribution||selectedEntry?.distro||selectedEntry?.name||selectedEntry?.image||selectedEntry?.image_id||selectedEntry?.os_image||selectedEntry?.os_image_id||selectedEntry?.image_slug||"");
      add("rocky_linux_image",Boolean(selectedEntry)&&/rocky/i.test(selectedOsText),selectedEntry&&/rocky/i.test(selectedOsText)?`Selected image is identified as ${selectedOsText}.`:`The selected live catalogue image is not explicitly identified as Rocky Linux (${selectedOsText||"OS metadata missing"}). Select a Rocky Linux image; provisioning remains blocked.`);
      const priceAmount=typeof cataloguePrice==="number"?cataloguePrice:(typeof cataloguePrice==="string"?Number(cataloguePrice.replace(/[^0-9.]/g,"")):Number(cataloguePrice?.amount??cataloguePrice?.value??NaN));
      const priceOk=Boolean(selectedEntry)&&Number.isFinite(priceAmount)&&priceAmount>0&&["hour","hourly","hr","day","daily","month","monthly"].includes(priceUnit)&&priceCurrency==="INR";
      add("provider_pricing",priceOk,priceOk?`E2E returned a usable INR price of ₹${priceAmount} per ${priceUnit}.`:(selectedEntry?"The selected E2E catalogue entry has no usable INR amount and billing unit. Manual estimates cannot replace provider pricing.":"No provider price can be verified until the exact plan SKU and OS image match the live catalogue."));
      const maxNodes=Number(Deno.env.get("E2E_MAX_NODES")||1);
      const {count:activeNodes,error:capacityError}=await admin.from("lab_workspaces").select("id",{count:"exact",head:true}).not("provider_instance_id","is",null).neq("provider_status","deleted");
      add("capacity_policy",!capacityError&&Number.isFinite(maxNodes)&&maxNodes>=1&&(activeNodes||0)<maxNodes,capacityError?`Unable to verify active cloud capacity: ${capacityError.message}`:`Active cloud nodes: ${activeNodes||0}; configured maximum: ${maxNodes}.`);
      const durationDays=Math.max(1,Math.min(365,Number(body.duration_days||30)));
      const estimatedCost=priceOk?(priceUnit.startsWith("hour")||priceUnit==="hr"?priceAmount*24*durationDays:priceUnit.startsWith("day")?priceAmount*durationDays:priceAmount*durationDays/30):null;
      // Account credit balance is intentionally not exposed as a workflow/preflight item.
      // The separate VPS-create handler retains the server-side affordability guard and
      // continues to block paid fallback; this preflight reports provider/catalogue checks only.
      const status=checks.every(x=>x.status==="passed")?"passed":"failed";
      const {data,error}=await admin.from("infrastructure_preflight_runs").insert({scope:"pre_provision",deployment_type:"shared",status,checks,summary:{project_id:c.projectId,region:c.location,os_plan_count:plans.length,selected_plan:configuredPlan||null,selected_image:configuredImage||null,provider_estimated_cost_inr:estimatedCost,duration_days:durationDays,write_enabled:Deno.env.get("E2E_WRITE_ENABLED")==="true",read_only:true},executed_by:user.id}).select("id,status,created_at").single();
      if(error) throw new Error(`Unable to save provider preflight result: ${error.message}`);
      return json({success:true,record:data,checks,message:status==="passed"?"E2E pre-provision checks passed. Host pre-installation checks are still required.":"E2E pre-provision checks failed. VPS provisioning must remain blocked."});
    }
    const e2eRequest = async (method: string, path: string, payload?: unknown) => {
      const c=e2eConfig();
      if(!e2eReady(c)) throw new Error("Cloud connection credentials are incomplete. Configure the server-side connection secrets.");
      const u=new URL(c.base+path);
      u.searchParams.set("project_id",c.projectId);
      u.searchParams.set("apikey",c.apiKey);
      u.searchParams.set("location",c.location);
      const response=await fetch(u.toString(),{
        method,headers:{"Authorization":`Bearer ${c.apiToken}`,"Accept":"application/json","Content-Type":"application/json"},
        ...(payload===undefined?{}:{body:JSON.stringify(payload)}),signal:AbortSignal.timeout(30000)
      });
      const raw=await response.text();
      let parsed:any; try{parsed=raw?JSON.parse(raw):{};}catch{parsed={message:"Provider returned a non-JSON response."};}
      if(!response.ok || (typeof parsed?.code==="number" && parsed.code>=400)) {
        const detail=String(parsed?.message||parsed?.error||`HTTP ${response.status}`).slice(0,240);
        throw new Error(`Cloud operation failed: ${detail}`);
      }
      return parsed;
    };
    const e2eWriteAllowed = () => Deno.env.get("E2E_WRITE_ENABLED")==="true";
    const getInternalWorkspace = async (workspaceId:string) => {
      if(!/^[A-Za-z0-9_-]{8,100}$/.test(workspaceId)) throw new Error("Enter a valid workspace ID.");
      const {data:workspace,error}=await admin.from("lab_workspaces")
        .select("id,status,deployment_id,student_id,provider_instance_id,provider_status")
        .eq("id",workspaceId).single();
      if(error||!workspace) throw new Error("Internal student workspace was not found. Apply the v313 lab recovery migration first.");
      const {data:deployment,error:deploymentError}=await admin.from("lab_deployments")
        .select("id,deployment_type,status").eq("id",workspace.deployment_id).single();
      if(deploymentError||!deployment||deployment.deployment_type!=="internal") throw new Error("Only NextGen internal learner workspaces can use automated cloud provisioning.");
      return workspace;
    };
    if(action==="student_launch") {
      stage="student_launch";
      let workspaceId=String(body.workspace_id||"").trim();
      const assignmentId=String(body.assignment_id||"").trim();
      // First launch may begin from an active cloud assignment that has no workspace yet.
      // Never create a deployment or call the provider here: only attach the assignment
      // to an already-approved internal deployment for the same course.
      if(!workspaceId && assignmentId) {
        if(!/^[0-9a-f-]{36}$/i.test(assignmentId)) return json({success:false,error:"Select a valid lab assignment."},400);
        const {data:assignment,error:assignmentError}=await admin.from("lab_assignments")
          .select("id,student_id,course_id,lab_type,platform,status,expires_at")
          .eq("id",assignmentId).eq("student_id",user.id).maybeSingle();
        if(assignmentError) throw new Error(`Unable to validate your lab assignment: ${assignmentError.message}`);
        if(!assignment || !["assigned","active"].includes(String(assignment.status||"").toLowerCase())) return json({success:false,error:"This lab assignment is not active on your account."},404);
        const assignmentLabType=String(assignment.lab_type||"").trim().toLowerCase();
        const assignmentPlatform=String(assignment.platform||"").trim().toLowerCase();
        if(!["e2e","cloud","cloud_vps"].includes(assignmentLabType) || assignmentPlatform!=="cloud_vps") return json({success:false,error:"This assignment is not a valid E2E Networks cloud lab."},400);
        if(assignment.expires_at && new Date(assignment.expires_at).getTime()<=Date.now()) return json({success:false,error:"This NextGen E2E Cloud Lab assignment has expired. Please contact your trainer."},410);
        if(!assignment.course_id) return json({success:false,error:"Your cloud assignment is missing its course mapping. Please ask your trainer to correct the assignment."},409);
        const {data:deployment,error:deploymentError}=await admin.from("lab_deployments")
          .select("id").eq("course_id",assignment.course_id).eq("deployment_type","internal").eq("status","approved")
          .order("created_at",{ascending:false}).limit(1).maybeSingle();
        if(deploymentError) throw new Error(`Unable to locate an approved cloud deployment: ${deploymentError.message}`);
        if(!deployment) return json({success:false,error:"Your cloud assignment is active, but no approved internal lab deployment exists for its course yet. Ask your trainer to submit and approve the matching lab deployment."},409);
        const {data:existing,error:existingError}=await admin.from("lab_workspaces").select("id")
          .eq("deployment_id",deployment.id).eq("student_id",user.id).maybeSingle();
        if(existingError) throw new Error(`Unable to check your existing workspace: ${existingError.message}`);
        if(existing) workspaceId=existing.id;
        else {
          const {data:created,error:createError}=await admin.from("lab_workspaces").upsert({
            deployment_id:deployment.id,student_id:user.id,access_type:"internal",workspace_persistence:"persistent",
            expires_at:assignment.expires_at||null,status:"queued"
          },{onConflict:"deployment_id,student_id"}).select("id").single();
          if(createError) throw new Error(`Unable to create your assigned workspace: ${createError.message}`);
          workspaceId=created.id;
        }
      }
      if(!/^[A-Za-z0-9_-]{8,100}$/.test(workspaceId)) return json({success:false,error:"Select a valid assigned workspace."},400);
      const {data:workspace,error:workspaceError}=await admin.from("lab_workspaces")
        .select("id,student_id,status,workspace_url,deployment_id,provider_instance_id,provider_public_ip,expires_at").eq("id",workspaceId).maybeSingle();
      if(workspaceError||!workspace||workspace.student_id!==user.id) return json({success:false,error:"This workspace is not assigned to your account."},404);
      if(workspace.expires_at&&new Date(workspace.expires_at).getTime()<=Date.now()) return json({success:false,error:"This NextGen E2E Cloud Lab assignment has expired. Please contact your trainer."},410);
      if(workspace.status==="queued"&&!workspace.provider_instance_id){
        stage="student_auto_provision";
        const {data:deployment,error:deploymentError}=await admin.from("lab_deployments").select("id,status,deployment_type,course_name").eq("id",workspace.deployment_id).maybeSingle();
        if(deploymentError||!deployment||deployment.deployment_type!=="internal"||deployment.status!=="approved") return json({success:false,error:"Your lab assignment is awaiting administrator approval."},409);
        if(!e2eWriteAllowed()) return json({success:false,error:"Your lab is approved, but automatic workspace creation is not enabled yet. Please contact your trainer."},503);
        const providerFresh=new Date(Date.now()-30*60*1000).toISOString();
        // A host pre-installation report cannot exist before this first VPS is created.
        // Gate provider creation on the pre-provision check here. The host-agent
        // pre-installation/security check remains mandatory before workspace_update
        // can transition the workspace to READY and expose student access.
        const {data:providerPreflight,error:providerPreflightError}=await admin.from("infrastructure_preflight_runs")
          .select("id,status,created_at").eq("scope","pre_provision").gte("created_at",providerFresh)
          .order("created_at",{ascending:false}).limit(1).maybeSingle();
        if(providerPreflightError) return json({success:false,error:"E2E pre-provision check history is unavailable. Ask your administrator to run the infrastructure preflight check.",stage:"student_preflight"},503);
        if(!providerPreflight||providerPreflight.status!=="passed") return json({success:false,error:"Cloud lab creation is blocked until the latest E2E pre-provision infrastructure checks pass. No VPS was created. Ask your administrator to run Preflight.",stage:"student_preflight"},503);
        const terminalOrigin=(Deno.env.get("NEXTGEN_TERMINAL_GATEWAY_ORIGIN")||"").replace(/\/$/,"");
        const terminalSecret=Deno.env.get("NEXTGEN_TERMINAL_GATEWAY_SECRET")||"";
        if(!terminalOrigin||terminalSecret.length<32) return json({success:false,error:"NextGen secure terminal access is not configured yet. Please contact your trainer."},503);
        let terminalUrl:URL; try{terminalUrl=new URL(terminalOrigin);}catch{return json({success:false,error:"NextGen terminal gateway settings are invalid."},503);}
        if(terminalUrl.protocol!=="https:"||terminalUrl.origin!==terminalOrigin) return json({success:false,error:"NextGen terminal gateway must use HTTPS."},503);
        try{const health=await fetch(`${terminalOrigin}/health`,{method:"GET",signal:AbortSignal.timeout(5000)});if(!health.ok)return json({success:false,error:"NextGen terminal gateway is not ready. Please contact your trainer."},503);}catch{return json({success:false,error:"NextGen terminal gateway is unreachable. Please contact your trainer."},503);}
        const plan=String(Deno.env.get("NEXTGEN_DEFAULT_CLOUD_PLAN")||"").trim();
        const image=String(Deno.env.get("NEXTGEN_DEFAULT_CLOUD_IMAGE")||"").trim();
        const sshKey=String(Deno.env.get("NEXTGEN_BOOTSTRAP_SSH_PUBLIC_KEY")||"").trim();
        if(!plan||!image||!sshKey) return json({success:false,error:"NextGen cloud setup is incomplete. Please contact your trainer."},503);
        if(sshKey.length>4096||! /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521)\s+\S+/.test(sshKey)||/[\r\n]/.test(sshKey)) return json({success:false,error:"NextGen cloud access is not configured correctly. Please contact your trainer."},503);
        const c=e2eConfig();
        const available=await e2eListImageCatalogue();
        const selected=available.find((p:any)=>p?.plan===plan&&p?.image===image&&String(p?.location||"").toLowerCase()===c.location.toLowerCase());
        if(!selected) return json({success:false,error:"The approved NextGen environment plan is unavailable. Please contact your trainer."},409);
        const {count:activeCount,error:countError}=await admin.from("lab_workspaces").select("id",{count:"exact",head:true})
          .not("provider_instance_id","is",null).neq("provider_status","deleted");
        if(countError) throw new Error(`Unable to validate the NextGen workspace limit: ${countError.message}`);
        const maxNodesRaw=Number(Deno.env.get("E2E_MAX_NODES")||1);
        const maxNodes=Number.isFinite(maxNodesRaw)?Math.max(1,Math.min(100,Math.floor(maxNodesRaw))):1;
        if((activeCount||0)>=maxNodes) return json({success:false,error:"The NextGen cloud capacity limit has been reached. Please contact your trainer."},409);
        const {data:claimed,error:claimError}=await admin.from("lab_workspaces").update({status:"provisioning",provider_status:"creating",updated_at:new Date().toISOString()})
          .eq("id",workspaceId).eq("student_id",user.id).is("provider_instance_id",null).eq("status","queued")
          .or("provider_status.is.null,provider_status.eq.create_failed").select("id").maybeSingle();
        if(claimError) throw claimError;
        if(!claimed) return json({success:true,status:"provisioning",message:"Your NextGen Cloud Lab is already being prepared. Check again shortly."},202);
        const safeSuffix=workspaceId.replace(/[^A-Za-z0-9]/g,"").slice(0,12).toUpperCase();
        const nodeName=`NG-LAB-${safeSuffix}`.slice(0,50);
        const payload:any={label:"nextgen-student-labs",name:nodeName,plan,image,ssh_keys:[sshKey],number_of_instances:1,disable_password:true,default_public_ip:true,is_saved_image:false,saved_image_template_id:null,backups:false};
        try{
          const created:any=await e2eRequest("POST","/api/v1/nodes/",payload);
          const node=created?.data||{};
          const nodeId=String(node.id||node.node_id||"");
          if(!/^\\d+$/.test(nodeId)) throw new Error("The cloud service did not return a confirmed instance ID. The request is being held for administrator review to prevent duplicate charges.");
          const patch={provider_instance_id:nodeId,provider_status:String(node.status||"Creating"),provider_name:nodeName,provider_region:c.location,provider_plan:plan,provider_image:image,provider_public_ip:node.public_ip_address||null,provider_private_ip:node.private_ip_address||null,provider_provisioned_at:new Date().toISOString(),provider_last_synced_at:new Date().toISOString(),error_message:null};
          const {error:updateError}=await admin.from("lab_workspaces").update(patch).eq("id",workspaceId).eq("student_id",user.id);
          if(updateError) throw new Error("The cloud instance was created but could not be mapped automatically. An administrator must reconcile it before retrying.");
          return json({success:true,status:"provisioning",message:"Your NextGen Cloud Lab is being created. Return to My Assigned Labs and launch it when its status changes to Ready."},202);
        }catch(createError){
          await admin.from("lab_workspaces").update({status:"failed",provider_status:"create_unknown",error_message:String(createError instanceof Error?createError.message:createError).slice(0,500),updated_at:new Date().toISOString()}).eq("id",workspaceId).is("provider_instance_id",null);
          throw createError;
        }
      }
      if(workspace.status==="provisioning") return json({success:true,status:"provisioning",message:"Your NextGen Cloud Lab is being prepared. Check again shortly."},202);
      if(workspace.status!=="ready"||!workspace.workspace_url||!workspace.provider_instance_id||!workspace.provider_public_ip) return json({success:false,error:"Your NextGen Cloud Lab is not ready yet. Please contact your trainer if this continues."},409);
      const gatewayOrigin=(Deno.env.get("NEXTGEN_TERMINAL_GATEWAY_ORIGIN")||"").replace(/\/$/,"");
      const gatewaySecret=Deno.env.get("NEXTGEN_TERMINAL_GATEWAY_SECRET")||"";
      if(!gatewayOrigin||gatewaySecret.length<32) return json({success:false,error:"NextGen secure terminal access is not configured yet. Please contact your trainer."},503);
      let configuredOrigin:URL; try{configuredOrigin=new URL(gatewayOrigin);}catch{return json({success:false,error:"NextGen terminal gateway settings are invalid."},503);}
      if(configuredOrigin.protocol!=="https:"||configuredOrigin.origin!==gatewayOrigin) return json({success:false,error:"NextGen terminal gateway must use an HTTPS origin only."},503);
      let launchUrl:URL; try{launchUrl=new URL(workspace.workspace_url);}catch{return json({success:false,error:"The workspace access address is invalid."},409);}
      if(launchUrl.protocol!=="https:"||launchUrl.origin!==gatewayOrigin||launchUrl.username||launchUrl.password) return json({success:false,error:"The workspace is not connected to the approved NextGen secure terminal."},409);
      const ticketId=crypto.randomUUID();
      const expiresAt=new Date(Date.now()+60000).toISOString();
      const {error:ticketError}=await admin.from("lab_terminal_tickets").insert({id:ticketId,workspace_id:workspace.id,student_id:user.id,expires_at:expiresAt});
      if(ticketError) throw new Error("Unable to create a secure one-time launch ticket. Apply the v313 lab recovery migration and retry.");
      const b64url=(bytes:Uint8Array)=>btoa(String.fromCharCode(...bytes)).replace(/=/g,"").replace(/\\+/g,"-").replace(/\\//g,"_");
      const header=b64url(new TextEncoder().encode(JSON.stringify({alg:"HS256",typ:"JWT"})));
      const now=Math.floor(Date.now()/1000);
      const payload=b64url(new TextEncoder().encode(JSON.stringify({iss:"nextgen",aud:"nextgen-terminal",sub:user.id,workspace_id:workspace.id,iat:now,exp:now+60,jti:ticketId})));
      const signingInput=`${header}.${payload}`;
      const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(gatewaySecret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
      const signature=new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(signingInput)));
      launchUrl.searchParams.set("ticket",`${signingInput}.${b64url(signature)}`);
      return json({success:true,launch_url:launchUrl.toString(),expires_in:60,message:"Secure NextGen launch ticket created."});
    }
    if(action==="e2e_api_status") {
      stage = "e2e_api_status";
      const c=e2eConfig();
      return json({success:true,configured:e2eReady(c),region:c.location,
        credentials_configured:Boolean(c.apiKey&&c.apiToken),read_only:!e2eWriteAllowed(),write_enabled:e2eWriteAllowed(),
        message:!e2eReady(c)?"Cloud connection is not configured. Add the required connection secrets in Supabase Edge Function Secrets.":(e2eWriteAllowed()?"NextGen cloud connection is configured and authorized write access is enabled.":"NextGen cloud connection is read-only. Enable write access only after reviewing permissions and billing.")});
    }
    if(action==="e2e_connection_test") {
      stage = "e2e_connection_test";
      // Reuse the already documented/read-only node-list call as a real API
      // connectivity test. Secret presence alone is not treated as connectivity.
      const data:any=await e2eGet("/api/v1/nodes/");
      const nodes=Array.isArray(data)?data:(Array.isArray(data?.data)?data.data:(Array.isArray(data?.results)?data.results:null));
      return json({success:true,connected:true,read_only:true,
        node_count:nodes?nodes.length:null,
        message:"NextGen cloud connection verified. No infrastructure was changed."});
    }
    if(action==="e2e_list_nodes") {
      stage = "e2e_list_nodes";
      const raw:any=await e2eGet("/api/v1/nodes/");
      const nodes=Array.isArray(raw)?raw:(Array.isArray(raw?.data)?raw.data:(Array.isArray(raw?.results)?raw.results:[]));
      const servers=nodes.map((n:any)=>({id:String(n.id||n.node_id||""),name:String(n.name||n.label||""),status:String(n.status||"unknown"),public_ip:n.public_ip_address||n.public_ip||null,private_ip:n.private_ip_address||n.private_ip||null,region:n.location||n.region||null,plan:n.plan||null,image:n.image||null}));
      return json({success:true,read_only:true,servers});
    }
    if(action==="e2e_node_details") {
      stage = "e2e_node_details";
      const nodeId=String(body.node_id||"").trim();
      if(!/^[A-Za-z0-9_-]{1,100}$/.test(nodeId)) return json({success:false,error:"Enter a valid server ID."},400);
      const raw:any=await e2eGet(`/api/v1/nodes/${encodeURIComponent(nodeId)}/`);
      const n=raw?.data||raw;
      const server={id:String(n.id||n.node_id||nodeId),name:String(n.name||n.label||""),status:String(n.status||"unknown"),public_ip:n.public_ip_address||n.public_ip||null,private_ip:n.private_ip_address||n.private_ip||null,region:n.location||n.region||null,plan:n.plan||null,image:n.image||null,created_at:n.created_at||null};
      return json({success:true,read_only:true,server});
    }
    if(action==="e2e_node_health") {
      stage = "e2e_node_health";
      const nodeId=String(body.node_id||"").trim();
      if(!/^[A-Za-z0-9_-]{1,100}$/.test(nodeId)) return json({success:false,error:"Enter a valid server ID."},400);
      const [health,info]=await Promise.all([
        e2eGet(`/api/v1/nodes/${encodeURIComponent(nodeId)}/monitor/server-health/`),
        e2eGet(`/api/v1/nodes/${encodeURIComponent(nodeId)}/monitor/server-health-info/`)
      ]);
      return json({success:true,read_only:true,health_summary:health?.data||health,system_summary:info?.data||info});
    }
    if(action==="e2e_list_os_plans") {
      stage="e2e_list_os_plans";
      const data:any=await e2eListImageCatalogue();
      // Provider versions may wrap collections under data/results/images/items,
      // or return a direct array. Normalize common field aliases but retain only
      // safe, non-secret diagnostics in the response.
      const candidates=[data,data?.data,data?.results,data?.images,data?.items,data?.data?.results,data?.data?.images,data?.data?.items];
      const rawPlans:any[]=candidates.find((v:any)=>Array.isArray(v))||[];
      const plans=rawPlans.map((p:any)=>{
        const os=p?.os??p?.operating_system??p?.os_details??p?.image_metadata??p?.image_info??p?.os_name??p?.operating_system_name??{};
        const osName=typeof os==="string"?os:(os?.name??os?.distribution??os?.family??p?.os_name??p?.operating_system_name??p?.image_name??p?.image_label??p?.distribution??p?.distro??null);
        const specs=p?.specs||p?.configuration||p?.resources||{};
        const pricing=p?.pricing&&typeof p.pricing==="object"?p.pricing:{};
        const price=p?.price??p?.monthly_price??p?.price_per_month??p?.hourly_price??p?.price_per_hour??p?.cost??p?.amount??pricing?.monthly??pricing?.monthly_price??pricing?.price_per_month??pricing?.hourly??pricing?.hourly_price??pricing?.price_per_hour??pricing?.amount??pricing?.value??null;
        const rawUnit=String(p?.price_unit??p?.billing_cycle??p?.billing_unit??p?.price?.unit??pricing?.unit??(p?.hourly_price!==undefined||p?.price_per_hour!==undefined||pricing?.hourly_price!==undefined||pricing?.price_per_hour!==undefined?"hour":p?.monthly_price!==undefined||p?.price_per_month!==undefined||pricing?.monthly_price!==undefined||pricing?.price_per_month!==undefined?"month":"")).toLowerCase();
        const priceUnit=/hour|\bhr\b/.test(rawUnit)?"hour":/day/.test(rawUnit)?"day":/month/.test(rawUnit)?"month":null;
        const currency=p?.currency??p?.price_currency??p?.price?.currency??pricing?.currency??null;
        return {
          plan:p?.plan??p?.plan_id??p?.plan_sku??p?.sku??p?.sku_id??p?.flavour??p?.flavor??p?.flavour_id??p?.flavor_id??p?.slug??p?.configuration_id??p?.configuration_sku??p?.configuration?.id??null,
          image:p?.image??p?.image_id??p?.os_image??p?.os_image_id??p?.image_uuid??p?.image_slug??p?.template_id??p?.image?.id??null,
          name:p?.name??p?.label??p?.display_name??null,
          os:{name:osName,version:typeof os==="object"?(os?.version??p?.os_version??null):(p?.os_version??null)},
          specs:{vcpu:specs?.vcpu??specs?.cpu??p?.vcpu??null,ram:specs?.ram??specs?.memory??p?.ram??null,disk:specs?.disk??specs?.storage??p?.disk??null},
          price,price_unit:priceUnit,currency,
          location:p?.location??p?.region??null
        };
      });
      const responseShape=Array.isArray(data)?"array":(data&&typeof data==="object"?Object.keys(data).join(",")||"object":"empty");
      const priceFieldNames=rawPlans.length?Object.keys(rawPlans[0]).filter((k:string)=>/price|cost|amount|billing|pricing/i.test(k)):[];
      console.info("e2e_list_os_plans",JSON.stringify({request_id:requestId,record_count:rawPlans.length,response_shape:responseShape,usable_count:plans.filter((p:any)=>p.plan!==null&&p.image!==null).length,recognized_price_count:plans.filter((p:any)=>p.price!==null&&p.price!==undefined).length,price_field_names:priceFieldNames}));
      return json({success:true,read_only:true,plans,response_shape:responseShape,raw_count:rawPlans.length,usable_count:plans.filter((p:any)=>p.plan!==null&&p.image!==null).length,recognized_price_count:plans.filter((p:any)=>p.price!==null&&p.price!==undefined).length,price_field_names:priceFieldNames});
    }
    if(action==="e2e_create_workspace_node") {
      stage="e2e_create_workspace_node";
      if(!e2eWriteAllowed()) return json({success:false,error:"Cloud provisioning is disabled. Validate the connection and enable authorized write access in server settings."},409);
      const cutoffProvider=new Date(Date.now()-30*60*1000).toISOString();
      const {data:providerRun,error:providerRunError}=await admin.from("infrastructure_preflight_runs")
        .select("id,status,created_at").eq("scope","pre_provision").gte("created_at",cutoffProvider)
        .order("created_at",{ascending:false}).limit(1).maybeSingle();
      if(providerRunError) throw new Error("Infrastructure preflight history is unavailable. Apply migration 20261130_infrastructure_preflight_v319.sql before provisioning.");
      // A host report cannot exist until a VPS has been created. Only the pre-provision
      // gate is required to create the VPS; the host gate is enforced before readiness.
      if(!providerRun||providerRun.status!=="passed") return json({success:false,error:"Provisioning blocked: the latest pre-provision infrastructure check (within 30 minutes) must pass before creating a cloud instance."},409);
      const workspaceId=String(body.workspace_id||"").trim();
      const workspace=await getInternalWorkspace(workspaceId);
      if(workspace.provider_instance_id) return json({success:false,error:"This workspace already has a cloud instance. Refresh its status instead of creating a duplicate."},409);
      if(!["queued","failed","provisioning"].includes(String(workspace.status))) return json({success:false,error:`Workspace status ${workspace.status} is not eligible for cloud provisioning.`},409);
      const plan=String(body.plan||"").trim(), image=String(body.image||"").trim();
      const sshKey=String(Deno.env.get("NEXTGEN_BOOTSTRAP_SSH_PUBLIC_KEY")||"").trim();
      if(!plan||!/^[A-Za-z0-9._-]{3,255}$/.test(plan)||!image||!/^[A-Za-z0-9.-]{2,120}$/.test(image)) return json({success:false,error:"Select a valid environment plan and image."},400);
      if(sshKey.length>4096||! /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521)\s+\S+/.test(sshKey)||/[\r\n]/.test(sshKey)) return json({success:false,error:"The NextGen bootstrap public key is missing or invalid. Configure NEXTGEN_BOOTSTRAP_SSH_PUBLIC_KEY in Supabase Edge Function Secrets."},400);
      const c=e2eConfig();
      const available:any[]=await e2eListImageCatalogue();
      const selected=available.find((p:any)=>(p?.plan??p?.plan_id??p?.flavour??p?.slug??p?.configuration_id)===plan&&(p?.image??p?.image_id??p?.os_image??p?.image_slug??p?.template_id)===image&&String(p?.location??p?.region??c.location).toLowerCase()===c.location.toLowerCase());
      if(!selected) return json({success:false,error:"The selected plan/image is not available in the configured region. Reload plans and select a matching entry."},409);
      const pricing=selected?.pricing&&typeof selected.pricing==="object"?selected.pricing:{};
      const providerPrice=selected?.price??selected?.monthly_price??selected?.price_per_month??selected?.hourly_price??selected?.price_per_hour??selected?.cost??selected?.amount??pricing?.monthly??pricing?.monthly_price??pricing?.hourly??pricing?.hourly_price??null;
      if(providerPrice===null||providerPrice===undefined||String(providerPrice).trim()==="") return json({success:false,error:`Provisioning blocked: E2E returned no verified price for plan ${plan} in ${c.location}. The image catalogue price is unavailable; verify the current provider quote before retrying. No VPS was created.`,plan,region:c.location,price_verified:false},409);
      const quoteCurrency=String(selected?.currency??selected?.pricing?.currency??selected?.price_currency??"").toUpperCase();
      const quoteUnit=String(selected?.price_unit??selected?.billing_cycle??selected?.pricing?.unit??(selected?.hourly_price!==undefined?"hour":selected?.monthly_price!==undefined?"month":"")).toLowerCase();
      if(quoteCurrency!=="INR"||!(/hour|hr|day|month/.test(quoteUnit))) return json({success:false,error:"Provisioning blocked: the live E2E catalogue entry does not provide a verified INR price and supported billing unit. A manual estimate cannot replace this quote."},409);
      const providerPriceToken=typeof providerPrice==="string"?providerPrice:JSON.stringify(providerPrice);
      if(String(body.confirmed_price??"")!==providerPriceToken) return json({success:false,error:"The confirmed price does not match the latest provider catalogue response. Reload plans and confirm the current price again."},409);
      // Free-credit-only safety gate. The sole operator-configured credit secret is
      // E2E_FREE_CREDIT_BALANCE_INR. It is a manually maintained snapshot, not a live
      // provider balance lookup or reservation. This gate always blocks paid fallback.
      const balance=Number(Deno.env.get("E2E_FREE_CREDIT_BALANCE_INR")||"NaN");
      if(!Number.isFinite(balance)||balance<=0)
        return json({success:false,error:"VPS creation blocked: configure a positive E2E_FREE_CREDIT_BALANCE_INR value. No paid fallback is permitted."},409);
      const numericPrice=typeof providerPrice==="number"?providerPrice:(typeof providerPrice==="string"?Number(providerPrice.replace(/[^0-9.]/g,"")):Number(providerPrice?.amount??providerPrice?.value??NaN));
      const unit=quoteUnit;
      const days=Math.max(1,Math.min(365,Number(body.duration_days||30)));
      const estimatedCost=/hour|hr/.test(unit)?numericPrice*24*days:/day/.test(unit)?numericPrice*days:/month/.test(unit)?numericPrice*days/30:NaN;
      if(!Number.isFinite(estimatedCost)||estimatedCost<=0||estimatedCost>balance)
        return json({success:false,error:`Free-credit-only estimate: configured balance ₹${balance.toFixed(2)} is insufficient or billing unit is unsupported for ${days} days. Estimated provider cost: ${Number.isFinite(estimatedCost)?"₹"+estimatedCost.toFixed(2):"unavailable"}. No paid fallback is permitted.`},409);
      const {count:activeCount,error:countError}=await admin.from("lab_workspaces").select("id",{count:"exact",head:true})
        .not("provider_instance_id","is",null).neq("provider_status","deleted");
      if(countError) throw new Error(`Unable to validate the NextGen workspace limit: ${countError.message}`);
      const maxNodesRaw=Number(Deno.env.get("E2E_MAX_NODES")||1);
      const maxNodes=Number.isFinite(maxNodesRaw)?Math.max(1,Math.min(100,Math.floor(maxNodesRaw))):1;
      if((activeCount||0)>=maxNodes) return json({success:false,error:`NextGen cloud workspace limit reached (${maxNodes}). Increase the workspace limit only after reviewing capacity and budget.`},409);
      const {data:claimed,error:claimError}=await admin.from("lab_workspaces").update({status:"provisioning",provider_status:"creating",updated_at:new Date().toISOString()})
        .eq("id",workspaceId).is("provider_instance_id",null).in("status",["queued","failed","provisioning"])
        .or("provider_status.is.null,provider_status.eq.create_failed")
        .select("id").maybeSingle();
      if(claimError) throw claimError;
      if(!claimed) return json({success:false,error:"This learner already has a cloud workspace assigned or being created. Refresh and retry."},409);
      const safeSuffix=workspaceId.replace(/[^A-Za-z0-9]/g,"").slice(0,12).toUpperCase();
      const nodeName=`NG-LAB-${safeSuffix}`.slice(0,50);
      const payload:any={label:"nextgen-student-labs",name:nodeName,plan,image,ssh_keys:[sshKey],number_of_instances:1,disable_password:true,default_public_ip:true,is_saved_image:false,saved_image_template_id:null,backups:false};
      if(Number.isInteger(Number(body.image_id))&&Number(body.image_id)>0) payload.image_id=Number(body.image_id);
      try {
        const created:any=await e2eRequest("POST","/api/v1/nodes/",payload);
        const node=created?.data||{};
        const nodeId=String(node.id||node.node_id||"");
        if(!/^\d+$/.test(nodeId)) throw new Error("The cloud service accepted the create request but did not return an instance ID. Check the cloud console before retrying to avoid duplicate charges.");
        const patch={provider_instance_id:nodeId,provider_status:String(node.status||"Creating"),provider_name:nodeName,provider_region:c.location,provider_plan:plan,provider_image:image,provider_public_ip:node.public_ip_address||null,provider_private_ip:node.private_ip_address||null,provider_provisioned_at:new Date().toISOString(),provider_last_synced_at:new Date().toISOString(),error_message:null};
        const {data:updated,error:updateError}=await admin.from("lab_workspaces").update(patch).eq("id",workspaceId).select("id,status,provider_instance_id,provider_status,provider_public_ip,provider_private_ip").single();
        if(updateError) {
          try{await e2eRequest("DELETE",`/api/v1/nodes/${encodeURIComponent(nodeId)}/`);}catch{}
          throw new Error(`Cloud instance ${nodeId} was created but workspace mapping failed. A cleanup attempt was made; verify the cloud console before retrying. ${updateError.message}`);
        }
        return json({success:true,workspace:updated,message:`NextGen cloud workspace creation was accepted for workspace ${workspaceId}. Status is ${patch.provider_status}; student access remains unavailable until setup and access checks pass.`});
      } catch(error) {
        await admin.from("lab_workspaces").update({status:"failed",provider_status:"create_unknown",error_message:String(error instanceof Error?error.message:error).slice(0,500),updated_at:new Date().toISOString()}).eq("id",workspaceId).is("provider_instance_id",null);
        throw error;
      }
    }
    if(action==="e2e_workspace_action") {
      stage="e2e_workspace_action";
      if(!e2eWriteAllowed()) return json({success:false,error:"E2E write operations are disabled. Configure a READ+WRITE API token and explicitly enable E2E_WRITE_ENABLED."},409);
      const workspaceId=String(body.workspace_id||"").trim();
      const workspace=await getInternalWorkspace(workspaceId);
      const nodeId=String(workspace.provider_instance_id||"");
      if(!/^\d+$/.test(nodeId)) return json({success:false,error:"No server is mapped to this workspace."},409);
      const operation=String(body.operation||"");
      if(operation==="terminate") {
        const deleted:any=await e2eRequest("DELETE",`/api/v1/nodes/${encodeURIComponent(nodeId)}/`);
        const {data:updated,error}=await admin.from("lab_workspaces").update({provider_status:"deleted",provider_public_ip:null,provider_private_ip:null,workspace_url:null,status:"failed",error_message:"Cloud workspace removed by administrator.",provider_last_synced_at:new Date().toISOString(),updated_at:new Date().toISOString()}).eq("id",workspaceId).select("id,status,provider_status").single();
        if(error) throw error;
        return json({success:true,workspace:updated,message:"Cloud workspace deletion request succeeded. Student access has been disabled."});
      }
      if(operation==="add_ssh_key") {
        const sshKey=String(Deno.env.get("NEXTGEN_BOOTSTRAP_SSH_PUBLIC_KEY")||"").trim(), label=String(body.ssh_key_label||"nextgen-admin@nextgendevsecops.in").trim();
        if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(label)) return json({success:false,error:"Use a valid email-style label for the NextGen access key."},400);
        if(sshKey.length>4096||! /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521)\s+\S+/.test(sshKey)||/[\r\n]/.test(sshKey)) return json({success:false,error:"The NextGen bootstrap public key is missing or invalid. Configure NEXTGEN_BOOTSTRAP_SSH_PUBLIC_KEY in Supabase Edge Function Secrets."},400);
        const result=await e2eRequest("PUT",`/api/v1/nodes/${encodeURIComponent(nodeId)}/actions/`,{type:"add_ssh_keys",ssh_keys:[{label,ssh_key:sshKey}]});
        return json({success:true,message:"NextGen access key registration was accepted. Verify secure access before marking the workspace ready."});
      }
      const actionType:Record<string,string>={start:"power_on",stop:"power_off",restart:"reboot"};
      const type=actionType[operation];
      if(!type) return json({success:false,error:"Unsupported workspace operation."},400);
      const result:any=await e2eRequest("PUT",`/api/v1/nodes/${encodeURIComponent(nodeId)}/actions/`,{type});
      let actualStatus=String(result?.data?.status||`${type}_requested`);
      let publicIp:string|null=null,privateIp:string|null=null;
      try {
        const details:any=await e2eGet(`/api/v1/nodes/${encodeURIComponent(nodeId)}/`);
        const n=details?.data||{}; actualStatus=String(n.status||actualStatus); publicIp=n.public_ip_address||null; privateIp=n.private_ip_address||null;
      } catch{}
      const patch:any={provider_status:actualStatus,provider_last_synced_at:new Date().toISOString(),updated_at:new Date().toISOString()};
      if(publicIp) patch.provider_public_ip=publicIp;
      if(privateIp) patch.provider_private_ip=privateIp;
      const {data:updated,error}=await admin.from("lab_workspaces").update(patch).eq("id",workspaceId).select("id,status,provider_status,provider_public_ip,provider_private_ip").single();
      if(error) throw error;
      return json({success:true,workspace:updated,message:`${operation} request accepted. Current status: ${actualStatus}.`});
    }
    if(action==="e2e_sync_workspace_node") {
      stage="e2e_sync_workspace_node";
      const workspaceId=String(body.workspace_id||"").trim();
      const workspace=await getInternalWorkspace(workspaceId);
      const nodeId=String(workspace.provider_instance_id||"");
      if(!/^\d+$/.test(nodeId)) return json({success:false,error:"No server is mapped to this workspace."},409);
      const details:any=await e2eGet(`/api/v1/nodes/${encodeURIComponent(nodeId)}/`);
      const n=details?.data||{};
      const patch={provider_status:String(n.status||workspace.provider_status||"unknown"),provider_public_ip:n.public_ip_address||null,provider_private_ip:n.private_ip_address||null,provider_last_synced_at:new Date().toISOString()};
      const {data:updated,error}=await admin.from("lab_workspaces").update(patch).eq("id",workspaceId).select("id,status,provider_instance_id,provider_status,provider_public_ip,provider_private_ip").single();
      if(error) throw error;
      return json({success:true,workspace:updated,details,message:"Cloud status synchronized. Student launch remains disabled until the workspace passes readiness checks."});
    }
    if(action==="provider_config_status") {
      const {data,error}=await admin.from("lab_provider_settings").select("provider,mode,instance_name,region,public_ip,private_ip,cpu,ram_gb,disk_gb,max_workspaces,monthly_budget_inr,updated_at").eq("provider","e2e").maybeSingle();
      if(error) throw error;
      return json({success:true,config:data||null,provisioning_enabled:e2eWriteAllowed(),
        message:data?"Existing NextGen cloud workspace metadata is registered. Automated provisioning is controlled by the server-side safety switch.":"No existing cloud workspace metadata has been saved. Automated provisioning can be configured in server settings."});
    }
    if(action==="save_provider_config") {
      if(body.provider!=="e2e" || body.mode!=="existing") return json({success:false,error:"Only the configured NextGen cloud mode is enabled for this pilot."},400);
      const ipOk=(v:string)=>{try{return new URL(`http://${v}`).hostname===v && /^[0-9a-fA-F:.]+$/.test(v);}catch{return false;}};
      const values={
        provider:"e2e",mode:"existing",
        instance_name:String(body.instance_name||"").trim().slice(0,100),
        region:String(body.region||"").trim().slice(0,100),
        public_ip:String(body.public_ip||"").trim(),
        private_ip:String(body.private_ip||"").trim(),
        cpu:Number(body.cpu),ram_gb:Number(body.ram_gb),disk_gb:Number(body.disk_gb),
        max_workspaces:Number(body.max_workspaces),monthly_budget_inr:Number(body.monthly_budget_inr),
        updated_at:new Date().toISOString()
      };
      if(!values.instance_name||!values.region||!ipOk(values.public_ip)||!ipOk(values.private_ip)||
        ![values.cpu,values.ram_gb,values.disk_gb,values.max_workspaces,values.monthly_budget_inr].every(v=>Number.isFinite(v)&&v>0))
        return json({success:false,error:"Enter valid NextGen cloud details, network addresses and positive resource limits."},400);
      const {data,error}=await admin.from("lab_provider_settings").upsert(values,{onConflict:"provider"}).select("provider,mode,instance_name,region,public_ip,private_ip,cpu,ram_gb,disk_gb,max_workspaces,monthly_budget_inr,updated_at").single();
      if(error) throw error;
      return json({success:true,config:data,provisioning_enabled:e2eWriteAllowed(),message:"NextGen cloud metadata saved. Automated provisioning remains controlled by the server-side safety switch."});
    }
    if(action==="status") {
      const c=e2eConfig(); const providerReady=e2eReady(c);
      const writeEnabled=providerReady&&e2eWriteAllowed();
      return json({success:true,health:writeEnabled?"NextGen cloud configured — write actions enabled":providerReady?"NextGen cloud read-only mode":"Manual workspace mode",
        provider_configured:providerReady,provisioning_enabled:writeEnabled,
        message:writeEnabled?"Cloud connection is configured and write actions are enabled. Validate with one test workspace before rollout.":providerReady?"Cloud connection is read-only. Enable authorized write access in server settings before provisioning.":"Manual workspace mode is active. Configure the cloud connection in server settings to discover plans and resources."});
    }
    if(action==="save_cost_profile") {
      const courseId=String(body.course_id||"");
      const {data:course,error:courseError}=await admin.from("courses").select("id,slug").eq("id",courseId).single();
      if(courseError||!course) return json({success:false,error:"Select a valid curriculum."},400);
      const values={
        course_id:course.id,template_key:String(body.template_key||course.slug||"default"),
        currency:String(body.currency||"INR").toUpperCase(),
        base_vps_daily:Number(body.base_vps_daily),worker_vps_daily:Number(body.worker_vps_daily),
        storage_daily_per_student:Number(body.storage_daily_per_student),backup_daily:Number(body.backup_daily),
        estimated_students_per_worker:Number(body.estimated_students_per_worker)
      };
      if(!values.currency||![values.base_vps_daily,values.worker_vps_daily,values.storage_daily_per_student,values.backup_daily].every(v=>Number.isFinite(v)&&v>=0)||
        !Number.isInteger(values.estimated_students_per_worker)||values.estimated_students_per_worker<1)
        return json({success:false,error:"Enter valid non-negative daily rates and students-per-worker."},400);
      const {data,error}=await admin.from("lab_cost_profiles").upsert(values,{onConflict:"course_id,template_key"}).select("*").single();
      if(error) throw error;
      return json({success:true,cost_profile:data,message:"Monthly lab rental saved. Estimates use the monthly amount divided by 30."});
    }
    if(action==="delete"||action==="destroy") {
      stage=action==="destroy"?"deployment_destroy":"deployment_delete";
      const deploymentId=String(body.deployment_id||"").trim();
      if(!/^[0-9a-f-]{36}$/i.test(deploymentId)) return json({success:false,error:"Enter a valid deployment ID."},400);
      const {data:deployment,error:deploymentError}=await admin.from("lab_deployments").select("id,deployment_type,course_name,status").eq("id",deploymentId).maybeSingle();
      if(deploymentError) throw deploymentError;
      if(!deployment) return json({success:false,error:"Deployment not found or already deleted."},404);
      if(deployment.deployment_type!=="internal") return json({success:false,error:"Only internal NextGen deployments can be removed here."},409);
      const {data:workspaces,error:workspaceError}=await admin.from("lab_workspaces").select("id,provider_instance_id,provider_status,status").eq("deployment_id",deploymentId);
      if(workspaceError) throw workspaceError;
      const attached=(workspaces||[]).filter((w:any)=>w.provider_instance_id && String(w.provider_status||"").toLowerCase()!=="deleted");
      const uncertain=(workspaces||[]).filter((w:any)=>!w.provider_instance_id && ["create_unknown","provisioning"].includes(String(w.provider_status||"").toLowerCase()));
      if(uncertain.length) return json({success:false,error:"Removal blocked: one or more workspaces have an uncertain or in-progress cloud creation state. Sync provider status before retrying."},409);
      if(action==="delete" && attached.length) return json({success:false,error:`Delete is blocked because ${attached.length} workspace(s) still have cloud instances. Use Destroy after enabling authorized E2E writes.`},409);
      if(action==="destroy" && attached.length && !e2eWriteAllowed()) return json({success:false,error:"Destroy is blocked because cloud instances are attached. Enable E2E_WRITE_ENABLED only after validating the provider credentials and approving the termination."},409);
      const terminated:string[]=[];
      for(const workspace of attached){
        const nodeId=String(workspace.provider_instance_id||"");
        if(!/^\d+$/.test(nodeId)) return json({success:false,error:`Workspace ${workspace.id} has an invalid provider instance ID. No deployment records were removed.`},409);
        try {
          await e2eRequest("DELETE",`/api/v1/nodes/${encodeURIComponent(nodeId)}/`);
          const {error:updateError}=await admin.from("lab_workspaces").update({provider_status:"deleted",provider_public_ip:null,provider_private_ip:null,workspace_url:null,status:"failed",error_message:"Cloud instance terminated during deployment destroy.",provider_last_synced_at:new Date().toISOString(),updated_at:new Date().toISOString()}).eq("id",workspace.id);
          if(updateError) throw updateError;
          terminated.push(workspace.id);
        } catch(error) {
          return json({success:false,error:`Destroy stopped after ${terminated.length} successful termination(s). Workspace ${workspace.id} failed: ${String(error instanceof Error?error.message:error)}. Refresh and retry after checking the E2E console.`},502);
        }
      }
      const {error:deleteWorkspaceError}=await admin.from("lab_workspaces").delete().eq("deployment_id",deploymentId);
      if(deleteWorkspaceError) throw new Error(`Cloud cleanup completed, but workspace records could not be removed: ${deleteWorkspaceError.message}`);
      const {error:deleteDeploymentError}=await admin.from("lab_deployments").delete().eq("id",deploymentId);
      if(deleteDeploymentError) throw new Error(`Workspace cleanup completed, but deployment record could not be removed: ${deleteDeploymentError.message}`);
      return json({success:true,deleted:true,terminated_instances:terminated.length,message:action==="destroy"?`Deployment destroyed. ${terminated.length} cloud instance(s) terminated and workspace records removed.`:"Deployment and unprovisioned workspace records deleted."});
    }
    if(action==="extend") {
      const deploymentId=String(body.deployment_id||""),days=Number(body.days);
      if(!/^[0-9a-f-]{36}$/i.test(deploymentId)||!Number.isInteger(days)||days<1||days>365)
        return json({success:false,error:"Deployment ID and extension between 1 and 365 days are required."},400);
      const {data:extensionResult,error:extensionError}=await admin.rpc("lab_extend_deployment_atomic",{
        p_deployment_id:deploymentId,p_admin_id:user.id,p_days:days
      });
      if(extensionError) throw new Error(`Extension was not committed: ${extensionError.message}`);
      return json({success:true,expires_at:extensionResult?.expires_at,message:`Lab access extended by ${days} days. Deployment, active workspaces and audit history were updated together.`});
    }
    if(action==="workspace_delete") {
      stage="workspace_delete";
      const workspaceId=String(body.workspace_id||"").trim();
      if(!/^[0-9a-f-]{36}$/i.test(workspaceId)) return json({success:false,error:"A valid workspace ID is required."},400);
      const {data:current,error:loadError}=await admin.from("lab_workspaces")
        .select("id,status,provider_instance_id,provider_status")
        .eq("id",workspaceId).maybeSingle();
      if(loadError) throw new Error(`Unable to verify workspace before deletion: ${loadError.message}`);
      if(!current) return json({success:false,error:"Workspace record was not found or was already deleted."},404);
      const providerState=String(current.provider_status||"").toLowerCase();
      const workspaceState=String(current.status||"").toLowerCase();
      const hasLiveInstance=Boolean(current.provider_instance_id) && providerState!=="deleted";
      if(hasLiveInstance) return json({success:false,error:"This workspace still has a cloud instance. Terminate the cloud server first, then delete the workspace record."},409);
      if(["creating","create_unknown"].includes(providerState) || workspaceState==="provisioning")
        return json({success:false,error:"This workspace is provisioning or its provider result is uncertain. Reconcile the cloud instance before deleting the record."},409);
      const {data:deleted,error:deleteError}=await admin.from("lab_workspaces")
        .delete().eq("id",workspaceId).select("id").maybeSingle();
      if(deleteError) throw new Error(`Workspace record could not be deleted: ${deleteError.message}`);
      if(!deleted) return json({success:false,error:"Workspace record was not deleted. Refresh the workspace list and retry."},409);
      return json({success:true,deleted:true,workspace_id:workspaceId,message:"Student lab workspace record deleted. The deployment and student account were retained."});
    }

    if(action==="workspace_update") {
      const workspaceId=String(body.workspace_id||"");
      const nextStatus=String(body.status||"");
      if(!workspaceId) return json({success:false,error:"Workspace ID is required."},400);
      if(!["provisioning","ready","failed"].includes(nextStatus)) return json({success:false,error:"Unsupported workspace status."},400);
      const {data:current,error:loadError}=await admin.from("lab_workspaces").select("id,status,deployment_id,provider_instance_id,provider_public_ip").eq("id",workspaceId).single();
      if(loadError||!current) return json({success:false,error:"Workspace record not found."},404);
      const allowed:Record<string,string[]>={queued:["provisioning"],failed:["provisioning"],provisioning:["ready","failed"]};
      if(!(allowed[current.status]||[]).includes(nextStatus)) return json({success:false,error:`Cannot change workspace from ${current.status} to ${nextStatus}.`},409);
      let workspaceUrl:string|null=null;
      if(nextStatus==="ready") {
        const hostCutoff=new Date(Date.now()-24*60*60*1000).toISOString();
        const {data:hostRun,error:hostRunError}=await admin.from("infrastructure_preflight_runs")
          .select("id,status,created_at").eq("scope","host").gte("created_at",hostCutoff)
          .order("created_at",{ascending:false}).limit(1).maybeSingle();
        if(hostRunError) throw new Error("Host pre-installation report history is unavailable. Apply the infrastructure preflight migration and rerun host validation.");
        if(!hostRun||hostRun.status!=="passed") return json({success:false,error:"Workspace readiness blocked: the latest VPS host pre-installation and security checks (within 24 hours) must pass before enabling student access."},409);
        const candidate=String(body.workspace_url||"").trim();
        let parsed:URL; try{parsed=new URL(candidate);}catch{return json({success:false,error:"Enter a valid HTTPS workspace URL."},400);}
        if(parsed.protocol!=="https:"||!parsed.hostname||parsed.username||parsed.password) return json({success:false,error:"Workspace URL must be a valid HTTPS URL without embedded credentials."},400);
        const gatewayOrigin=(Deno.env.get("NEXTGEN_TERMINAL_GATEWAY_ORIGIN")||"").replace(/\/$/,"");
        if(!current.provider_instance_id||!current.provider_public_ip) return json({success:false,error:"Provision and verify this learner's cloud workspace before enabling launch."},409);
        if(!gatewayOrigin||parsed.origin!==gatewayOrigin) return json({success:false,error:"Connect this workspace to the approved NextGen terminal gateway before marking it ready."},409);
        try{
          const health=await fetch(`${gatewayOrigin}/health`,{method:"GET",headers:{"Accept":"application/json"},signal:AbortSignal.timeout(5000)});
          if(!health.ok) return json({success:false,error:"The NextGen terminal gateway health check failed. Workspace remains unavailable."},503);
        }catch{return json({success:false,error:"The NextGen terminal gateway is unreachable. Workspace remains unavailable."},503);}
        workspaceUrl=parsed.toString();
      }
      const patch:Record<string,unknown>={status:nextStatus,updated_at:new Date().toISOString()};
      if(nextStatus==="ready") {patch.workspace_url=workspaceUrl;patch.error_message=null;patch.ready_at=new Date().toISOString();}
      if(nextStatus==="failed") patch.error_message=String(body.error_message||"Workspace setup failed").slice(0,500);
      if(nextStatus==="provisioning") {patch.error_message=null;patch.workspace_url=null;}
      const {data:updated,error:updateError}=await admin.from("lab_workspaces").update(patch).eq("id",workspaceId).select("id,status,workspace_url").single();
      if(updateError) throw updateError;
      return json({success:true,workspace:updated,message:nextStatus==="ready"?"Workspace marked ready. The student can now launch the verified HTTPS URL.":`Workspace status updated to ${nextStatus}.`});
    }
    if(action==="retry_approval_email") {
      const id=String(body.deployment_id||"").trim();
      if(!/^[0-9a-f-]{36}$/i.test(id)) return json({success:false,error:"Enter a valid deployment ID."},400);
      const result=await sendApprovalNotifications(id,true);
      return json({success:result.failed===0&&!result.not_configured,approval_email:result,
        message:result.not_configured?"Configure Resend secrets before retrying approval emails.":`Approval email retry completed: ${result.sent} sent, ${result.skipped||0} already sent (skipped), ${result.failed} failed.`},result.not_configured?503:200);
    }
    if(action==="approve"||action==="reject"||action==="reopen") {
      const id=String(body.deployment_id||"").trim();
      if(!/^[0-9a-f-]{36}$/i.test(id)) return json({success:false,error:"Enter a valid deployment ID."},400);
      const {data:deployment,error:loadError}=await admin.from("lab_deployments").select("*").eq("id",id).single();
      if(loadError||!deployment) return json({success:false,error:"Deployment request not found."},404);
      if(deployment.deployment_type!=="internal") return json({success:false,error:"Only internal NextGen deployments can be reviewed here. Manage External Labs in its independent service."},409);
      const now=new Date().toISOString();
      if(action==="reopen") {
        if(deployment.status!=="rejected") return json({success:false,error:"Only rejected deployments can be reopened for review."},409);
        const {data:reopened,error}=await admin.from("lab_deployments").update({status:"requested",rejection_reason:null,reviewed_by:null,reviewed_at:null,updated_at:now}).eq("id",id).select("id,status").single();
        if(error) throw error;
        return json({success:true,deployment:reopened,message:"Deployment reopened as a pending request. Review its course, student count, dates and configuration before approving."});
      }
      if(deployment.status!=="quoted" && deployment.status!=="requested")
        return json({success:false,error:"Only pending deployment requests can be reviewed. Reopen a rejected request first."},409);
      if(action==="reject") {
        const reason=String(body.rejection_reason||"").trim();
        if(!reason) return json({success:false,error:"A rejection reason is required."},400);
        if(reason.length>1000) return json({success:false,error:"Rejection reason must be 1,000 characters or fewer."},400);
        const {data:rejected,error}=await admin.from("lab_deployments").update({status:"rejected",rejection_reason:reason,reviewed_by:user.id,reviewed_at:now,updated_at:now}).eq("id",id).select("id,status,rejection_reason").single();
        if(error) throw error;
        return json({success:true,deployment:rejected,message:"Deployment rejected with a recorded review reason. No infrastructure was provisioned."});
      }
      const {data:approvalResult,error:approvalError}=await admin.rpc("lab_approve_deployment_atomic",{
        p_deployment_id:id,p_admin_id:user.id
      });
      if(approvalError) throw new Error(`Approval was not committed: ${approvalError.message}`);
      if(!approvalResult?.success) return json({success:false,error:approvalResult?.error||"Approval could not be completed."},409);
      const allocated=Number(approvalResult.workspaces_allocated||0);
      const allocationNote=approvalResult.allocation_complete===false
        ? ` Only ${allocated} of ${approvalResult.requested_students} requested learner workspaces were eligible; review enrolments and assignments.`
        : "";
      const emailResult=await sendApprovalNotifications(id);
      let adminNotice=" Admin notification email not sent: configure RESEND_API_KEY and LAB_NOTIFICATION_FROM_EMAIL.";
      const resendKey=Deno.env.get("RESEND_API_KEY")||"";
      const notifyFrom=Deno.env.get("LAB_NOTIFICATION_FROM_EMAIL")||Deno.env.get("CERTIFICATE_FROM_EMAIL")||"";
      const notifyTo=Deno.env.get("LAB_ADMIN_NOTIFICATION_EMAIL")||"admissions@nextgendevsecops.in";
      if(resendKey&&notifyFrom&&notifyTo){
        try{
          const site=(Deno.env.get("SITE_URL")||"https://nextgendevsecops.in").replace(/\/$/,"");
          const safe=(v:unknown)=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]||c));
          const mail=await fetch("https://api.resend.com/emails",{method:"POST",headers:{"Authorization":`Bearer ${resendKey}`,"Content-Type":"application/json"},body:JSON.stringify({from:notifyFrom,to:[notifyTo],subject:`Approved: ${approvalResult.deployment?.course_name||"Internal lab"} deployment request`,html:`<div style="font-family:Arial,sans-serif;color:#17243b"><h2>Internal lab request approved</h2><p>The request has been approved and ${allocated} learner workspace record(s) have been queued.</p><p>Course: <b>${safe(approvalResult.deployment?.course_name||"Internal lab")}</b></p><p>Request ID: ${safe(id)}</p><p><a href="${safe(site)}/admin-portal/">Open NextGen Admin Portal</a></p><p>No VPS has been provisioned by this approval notification.</p></div>`}),signal:AbortSignal.timeout(12000)});
          adminNotice=mail.ok?" Admin approval notification email sent.":" Admin approval notification email failed; the approval remains recorded.";
          if(!mail.ok)console.error("lab admin approval email failed",JSON.stringify({request_id:id,http_status:mail.status}));
        }catch(mailError){adminNotice=" Admin approval notification email failed; the approval remains recorded.";console.error("lab admin approval email failed",JSON.stringify({request_id:id,error_name:mailError instanceof Error?mailError.name:"UnknownError"}));}
      }
      const emailNote=emailResult.not_configured?" Learner approval email not sent: configure RESEND_API_KEY and LAB_NOTIFICATION_FROM_EMAIL.":emailResult.failed?` Learner approval email sent to ${emailResult.sent} learner(s); ${emailResult.failed} failed and can be retried.`:emailResult.sent?` Learner approval email sent to ${emailResult.sent} learner(s).`:emailResult.skipped?` Learner approval email was already sent to ${emailResult.skipped} learner(s); no duplicate email was sent.`:" Learner approval email was not required for this deployment.";
      return json({success:true,deployment:approvalResult.deployment,workspaces_allocated:allocated,provider_provisioning:false,approval_email:emailResult,
        admin_notification_status:adminNotice.includes("sent")?"sent":"failed_or_not_configured",
        message:`Deployment approved. ${allocated} learner workspace record(s) queued.${allocationNote}${emailNote}${adminNotice} VPS provisioning remains disabled.`});
    }

    if(action==="estimate") {
      const students=Number(body.student_count), days=Number(body.duration_days);
      if(!Number.isInteger(students)||students<1||students>500||!Number.isInteger(days)||days<1||days>365)
        return json({success:false,error:"Student count or duration is outside the allowed range."},400);
      const {data:course,error:courseError}=await admin.from("courses").select("id,slug").eq("id",body.course_id).single();
      if(courseError||!course) return json({success:false,error:"Selected curriculum was not found."},400);
      const {data:profile,error}=await admin.from("lab_cost_profiles").select("*").eq("course_id",body.course_id).eq("template_key",course.slug||"default").maybeSingle();
      if(error) throw error;
      if(!profile) return json({success:false,error:"No approved cost profile exists for this curriculum. Configure provider and template rates first."},409);
      const workers=Math.ceil(students/profile.estimated_students_per_worker);
      const total=(Number(profile.base_vps_daily)+workers*Number(profile.worker_vps_daily)+students*Number(profile.storage_daily_per_student)+Number(profile.backup_daily))*days;
      return json({success:true,estimate:{currency:profile.currency,total:Number(total.toFixed(2)),per_student:Number((total/students).toFixed(2)),students,days,workers,assumptions:"Uses admin-configured daily VPS, worker, storage and backup rates. Excludes taxes and unconfigured provider charges."}});
    }
    if(action==="local_lab_admin_assign") {
      stage="local_lab_admin_assign";
      const studentId=String(body.student_id||"").trim(),courseId=String(body.course_id||"").trim();
      if(!studentId||!courseId) return json({success:false,error:"Select a student and course."},400);
      const {data:student,error:studentError}=await admin.from("profiles").select("id,full_name,role,status").eq("id",studentId).maybeSingle();
      if(studentError) throw studentError;
      if(!student||student.role!=="student"||student.status!=="active") return json({success:false,error:"Select an active student account."},400);
      const {data:course,error:courseError}=await admin.from("courses").select("id,name").eq("id",courseId).maybeSingle();
      if(courseError) throw courseError;
      if(!course) return json({success:false,error:"Selected course was not found."},404);
      const {data:enrollment,error:enrollmentError}=await admin.from("enrollments").select("id,status").eq("student_id",studentId).eq("course_id",courseId).eq("status","active").limit(1).maybeSingle();
      if(enrollmentError) throw enrollmentError;
      if(!enrollment) return json({success:false,error:"This student is not actively enrolled in the selected course. Choose one of the student's active course enrollments."},409);
      const {data:existing,error:existingError}=await admin.from("local_lab_requests").select("id,status").eq("student_id",studentId).eq("course_id",courseId).in("status",["approved","pending"]).order("created_at",{ascending:false}).limit(1).maybeSingle();
      if(existingError) throw existingError;
      // Assignment is idempotent: reuse an already-approved request and repair
      // its missing setup job instead of returning 409 before job reconciliation.
      let requestId=existing?.id;
      let requestReused=Boolean(existing);
      if(existing?.status==="pending"){
        const {error:updateError}=await admin.from("local_lab_requests").update({status:"approved",reviewed_by:user.id,reviewed_at:new Date().toISOString(),updated_at:new Date().toISOString(),admin_note:"Assigned directly by administrator."}).eq("id",requestId);
        if(updateError) throw updateError;
      } else if(!existing){
        const {data:request,error:requestError}=await admin.from("local_lab_requests").insert({student_id:studentId,course_id:courseId,student_name:student.full_name||"Student",course_name:course.name,status:"approved",reviewed_by:user.id,reviewed_at:new Date().toISOString(),admin_note:"Assigned directly by administrator."}).select("id").single();
        if(requestError) throw requestError;
        requestId=request.id;
      }
      const {data:latestJob,error:latestJobError}=await admin.from("local_lab_setup_jobs").select("id,status").eq("local_lab_request_id",requestId).order("created_at",{ascending:false}).limit(1).maybeSingle();
      if(latestJobError) throw latestJobError;
      const retryTerminal=Boolean(latestJob&&["failed","cancelled"].includes(String(latestJob.status||"").toLowerCase()));
      const {data:activation,error:activationError}=await admin.rpc("ensure_local_lab_setup_job_v452",{p_request_id:requestId,p_retry_terminal:retryTerminal});
      if(activationError) throw new Error(`Unable to prepare Local Lab installation job: ${activationError.message}`);
      const jobId=String(activation?.job_id||"");
      if(!jobId) throw new Error("Local Lab job reconciliation did not return a job ID.");
      const {data:job,error:jobReadError}=await admin.from("local_lab_setup_jobs").select("id,status,progress").eq("id",jobId).maybeSingle();
      if(jobReadError) throw jobReadError;
      if(!job) throw new Error("The Local Lab installation job could not be loaded after reconciliation.");
      const jobCreated=Boolean(activation?.created);
      return json({success:true,request_id:requestId,request_reused:requestReused,job,job_created:jobCreated,message:jobCreated?"Local Lab assignment is ready. An installation job was created automatically; no Cloud deployment or E2E provisioning was triggered.":"Existing Local Lab assignment was reconciled. Its installation job is available; no duplicate assignment or Cloud deployment was created."});
    }
    if(action==="local_lab_request_list") {
      stage="local_lab_request_list";
      const {data,error}=await admin.from("local_lab_requests")
        .select("id,student_id,student_name,course_id,course_name,status,request_note,admin_note,created_at,reviewed_at")
        .order("created_at",{ascending:false}).limit(200);
      if(error) throw new Error(`Unable to load Local Lab assignments [${error.code||"database"}]: ${error.message}. Apply the latest Local Lab migration and reload the PostgREST schema cache.`);
      return json({success:true,requests:data||[]});
    }
    if(action==="local_lab_request_delete") {
      stage="local_lab_request_delete";
      const requestId=String(body.request_id||"").trim();
      if(!requestId) return json({success:false,error:"Select a Local Lab assignment."},400);
      const {data:reqRow,error:reqError}=await admin.from("local_lab_requests")
        .select("id,student_name,course_name,status").eq("id",requestId).maybeSingle();
      if(reqError) throw new Error(`Unable to load Local Lab assignment: ${reqError.message}`);
      if(!reqRow) return json({success:false,error:"Local Lab assignment was not found. Refresh the assignments list."},404);

      const {data:activeJobs,error:activeJobError}=await admin.from("local_lab_setup_jobs")
        .select("id,status").eq("local_lab_request_id",requestId)
        .in("status",["queued","claimed","running","verification"]);
      if(activeJobError) throw new Error(`Unable to check active setup jobs: ${activeJobError.message}`);
      if((activeJobs||[]).length) return json({success:false,error:"This assignment still has an active setup job. Cancel the job first, refresh setup jobs, then delete the assignment."},409);

      const {data:onlineRunners,error:runnerError}=await admin.from("local_lab_runners")
        .select("id,status").eq("local_lab_request_id",requestId).eq("status","online").is("revoked_at",null);
      if(runnerError) throw new Error(`Unable to check connected runners: ${runnerError.message}`);
      // Active setup jobs are blocked above. An idle heartbeat must not force a
      // separate manual action: revoke idle runners as part of assignment deletion.
      if((onlineRunners||[]).length){
        const runnerIds=(onlineRunners||[]).map((r:any)=>r.id).filter(Boolean);
        const {error:revokeError}=await admin.from("local_lab_runners")
          .update({revoked_at:new Date().toISOString(),status:"revoked"})
          .in("id",runnerIds).is("revoked_at",null);
        if(revokeError) throw new Error(`Unable to revoke connected idle runner(s): ${revokeError.message}`);
      }

      const {data:otherJobs,error:otherJobError}=await admin.from("local_lab_setup_jobs")
        .select("id,status").eq("local_lab_request_id",requestId);
      if(otherJobError) throw new Error(`Unable to inspect setup history: ${otherJobError.message}`);
      const unsafe=(otherJobs||[]).filter((j:any)=>!["cancelled","failed","completed"].includes(String(j.status||"").toLowerCase()));
      if(unsafe.length) return json({success:false,error:"The assignment has a setup job in an unrecognized state. Review the job before deleting this assignment."},409);

      // Remove terminal setup history first. Runner events/enrollments tied to those jobs
      // are cleaned by their declared foreign-key cascades; unrelated student/course data remains.
      if((otherJobs||[]).length){
        const ids=(otherJobs||[]).map((j:any)=>j.id);
        const {error:deleteJobsError}=await admin.from("local_lab_setup_jobs").delete().in("id",ids);
        if(deleteJobsError) throw new Error(`Unable to remove stale setup history: ${deleteJobsError.message}`);
      }
      const {data:deleted,error:deleteError}=await admin.from("local_lab_requests")
        .delete().eq("id",requestId).select("id").maybeSingle();
      if(deleteError) throw new Error(`Unable to delete Local Lab assignment: ${deleteError.message}`);
      if(!deleted) return json({success:false,error:"Assignment was not deleted. Refresh and try again."},409);
      return json({success:true,request_id:requestId,message:"Stale Local Lab assignment and its terminal setup history were deleted. Student enrollment and Cloud Lab resources were preserved."});
    }
    if(action==="local_lab_request_approve") {
      stage="local_lab_request_approve";
      const requestId=String(body.request_id||"").trim();
      if(!requestId) return json({success:false,error:"Select a Local Lab request."},400);
      const {data:reqRow,error:reqError}=await admin.from("local_lab_requests").select("id,student_id,student_name,course_id,course_name,status").eq("id",requestId).maybeSingle();
      if(reqError) throw reqError;
      if(!reqRow) return json({success:false,error:"Local Lab request was not found."},404);
      if(reqRow.status!=="pending") return json({success:false,error:"Only pending Local Lab requests can be approved."},409);
      const {data:approved,error:approveError}=await admin.from("local_lab_requests").update({status:"approved",reviewed_by:user.id,reviewed_at:new Date().toISOString(),updated_at:new Date().toISOString()}).eq("id",requestId).eq("status","pending").select("id,status").maybeSingle();
      if(approveError) throw approveError;
      if(!approved) return json({success:false,error:"Request status changed. Refresh the request list."},409);
      const {data:activation,error:activationError}=await admin.rpc("ensure_local_lab_setup_job_v452",{p_request_id:requestId,p_retry_terminal:true});
      if(activationError) throw new Error(`Request approved, but installation job creation failed: ${activationError.message}`);
      const jobId=String(activation?.job_id||"");
      const {data:job,error:jobReadError}=await admin.from("local_lab_setup_jobs").select("id,status,progress,message,created_at").eq("id",jobId).maybeSingle();
      if(jobReadError) throw jobReadError;
      if(!job) throw new Error("Request approved, but the installation job could not be loaded.");
      return json({success:true,request:approved,job,message:"Local Lab request approved and an independent local setup job was created. No Cloud deployment or E2E provisioning was triggered."});
    }
    if(action==="local_lab_request_reject") {
      stage="local_lab_request_reject";
      const requestId=String(body.request_id||"").trim();
      if(!requestId) return json({success:false,error:"Select a Local Lab request."},400);
      const {data:rejected,error}=await admin.from("local_lab_requests").update({status:"rejected",reviewed_by:user.id,reviewed_at:new Date().toISOString(),admin_note:String(body.admin_note||"").slice(0,500),updated_at:new Date().toISOString()}).eq("id",requestId).eq("status","pending").select("id,status").maybeSingle();
      if(error) throw error;
      if(!rejected) return json({success:false,error:"Pending Local Lab request was not found."},409);
      return json({success:true,request:rejected,message:"Local Lab request rejected. No Cloud workflow was changed."});
    }
    if(action==="local_setup_job_list") {
      stage="local_setup_job_list";
      const fullColumns="id,local_lab_request_id,student_id,student_name,course_id,course_name,status,progress,message,created_at,updated_at,agent_id,agent_hostname";
      let result=await admin.from("local_lab_setup_jobs").select(fullColumns).order("created_at",{ascending:false}).limit(100);
      if(result.error && /agent_id|agent_hostname|column .* does not exist|schema cache/i.test(result.error.message||"")){
        result=await admin.from("local_lab_setup_jobs")
          .select("id,local_lab_request_id,student_id,student_name,course_id,course_name,status,progress,message,created_at,updated_at")
          .order("created_at",{ascending:false}).limit(100);
      }
      if(result.error) throw new Error(`Unable to load Local Lab setup jobs [${result.error.code||"database"}]: ${result.error.message}. Verify Local Lab migrations and refresh the PostgREST schema cache.`);
      const jobs=result.data||[];
      // Runner telemetry is read server-side with the existing service-role client.
      // This avoids browser RLS differences and keeps the Admin Portal to one request.
      const studentIds=[...new Set(jobs.map((j:any)=>String(j.student_id||"")).filter(Boolean))];
      const runnerByJobOrRequest=new Map<string,any>();
      if(studentIds.length){
        const {data:runnerRows,error:runnerError}=await admin.from("local_lab_runners")
          .select("id,job_id,local_lab_request_id,student_id,hostname,runner_version,status,last_seen_at,revoked_at,preflight_report,preflight_checked_at")
          .in("student_id",studentIds).order("last_seen_at",{ascending:false}).limit(300);
        if(runnerError){
          // Runner telemetry is supplementary; never hide the actual setup jobs.
          console.warn("local_setup_job_list: runner telemetry unavailable",runnerError.message);
        } else {
          for(const runner of runnerRows||[]){
            const studentKey=String(runner.student_id||"");
            const jobKey=String(runner.job_id||"");
            const requestKey=String(runner.local_lab_request_id||"");
            const exactJob=jobKey&&jobs.some((j:any)=>String(j.student_id||"")===studentKey&&String(j.id||"")===jobKey);
            const exactRequest=requestKey&&jobs.some((j:any)=>String(j.student_id||"")===studentKey&&String(j.local_lab_request_id||"")===requestKey);
            if(exactJob)runnerByJobOrRequest.set(`job:${jobKey}`,runner);
            else if(exactRequest)runnerByJobOrRequest.set(`request:${requestKey}`,runner);
          }
        }
      }
      const enrichedJobs=jobs.map((job:any)=>({...job,runner:runnerByJobOrRequest.get(`job:${String(job.id||"")}`)||runnerByJobOrRequest.get(`request:${String(job.local_lab_request_id||"")}`)||null}));
      return json({success:true,jobs:enrichedJobs,runner_telemetry_source:"admin_service_role"});
    }
    if(action==="local_setup_job_create") {
      return json({success:false,error:"This legacy deployment-based action is disabled. Approve a request in the independent Local Lab Requests workflow instead."},410);
    }
    if(action==="runner_enrollment_create") {
      stage="runner_enrollment_create";
      const requestId=String(body.local_lab_request_id||body.request_id||"").trim();
      if(!requestId) return json({success:false,error:"Select an assigned Local Lab before enrolling the Windows runner."},400);
      const {data:request,error:reqError}=await admin.from("local_lab_requests").select("id,student_id,course_id,status,student_name,course_name").eq("id",requestId).maybeSingle();
      if(reqError) throw new Error(`Unable to validate Local Lab assignment: ${reqError.message}`);
      if(!request || request.status!=="approved") return json({success:false,error:"Runner enrollment is available only after an administrator assigns the Local Lab."},409);
      const {data:job,error:jobError}=await admin.from("local_lab_setup_jobs").select("id,status").eq("local_lab_request_id",requestId).in("status",["queued","claimed","running","verification"]).order("created_at",{ascending:false}).limit(1).maybeSingle();
      if(jobError) throw new Error(`Unable to find the Local Lab setup job: ${jobError.message}`);
      if(!job) return json({success:false,error:"The Local Lab setup job is not available yet. Ask the administrator to refresh the assignment."},409);
      const code=Array.from(crypto.getRandomValues(new Uint8Array(18))).map(x=>x.toString(16).padStart(2,"0")).join("");
      const codeHash=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(code)))).map(x=>x.toString(16).padStart(2,"0")).join("");
      const expiresAt=new Date(Date.now()+15*60*1000).toISOString();
      const {error:insError}=await admin.from("local_lab_runner_enrollments").insert({deployment_id:null,local_lab_request_id:requestId,job_id:job.id,student_id:request.student_id,code_hash:codeHash,expires_at:expiresAt,created_by:user.id});
      if(insError) throw new Error(`Unable to create runner enrollment: ${insError.message}`);
      return json({success:true,enrollment_code:code,expires_at:expiresAt,job_id:job.id,message:"One-time Local Lab runner enrollment code created. It expires in 15 minutes and is shown only once."});
    }
    if(action==="runner_enrollment_revoke") {
      stage="runner_enrollment_revoke";
      const runnerId=String(body.runner_id||"").trim(); if(!runnerId) return json({success:false,error:"Runner ID is required."},400);
      const {data,error}=await admin.from("local_lab_runners").update({revoked_at:new Date().toISOString(),status:"revoked"}).eq("id",runnerId).select("id,status").maybeSingle();
      if(error) throw new Error(`Unable to revoke runner: ${error.message}`); if(!data) return json({success:false,error:"Runner not found."},404);
      return json({success:true,runner:data,message:"Runner revoked."});
    }
    if(action==="local_setup_job_delete") {
      stage="local_setup_job_delete";
      const jobId=String(body.job_id||"").trim();
      if(!jobId) return json({success:false,error:"Select a Local Lab setup job."},400);
      // A queued job has not been claimed by a runner. Stop it and remove its
      // job record in this single request so administrators do not need to
      // click Cancel and then Delete separately. Never auto-delete claimed,
      // running, or verification jobs because provisioning may be underway.
      const {data:current,error:loadError}=await admin.from("local_lab_setup_jobs")
        .select("id,status").eq("id",jobId).maybeSingle();
      if(loadError) throw new Error(`Unable to inspect Local Lab setup job: ${loadError.message}`);
      if(!current) return json({success:false,error:"Local Lab setup job was not found. Refresh the job list."},404);
      let status=String(current.status||"").toLowerCase();
      if(status==="queued") {
        const {data:stopped,error:stopError}=await admin.from("local_lab_setup_jobs")
          .update({status:"cancelled",message:"Deleted by administrator before runner claim.",updated_at:new Date().toISOString()})
          .eq("id",jobId).eq("status","queued").select("id,status").maybeSingle();
        if(stopError) throw new Error(`Unable to stop queued Local Lab job: ${stopError.message}`);
        if(!stopped) return json({success:false,error:"The job changed state while you were deleting it. Refresh and review its current status; active jobs are not auto-deleted."},409);
        status="cancelled";
      }
      if(!["cancelled","failed","completed"].includes(status))
        return json({success:false,error:"Only queued, cancelled, failed or completed jobs can be deleted directly. Claimed, running and verification jobs must be stopped and reviewed first."},409);
      const {data:job,error}=await admin.from("local_lab_setup_jobs")
        .delete().eq("id",jobId).eq("status",status).select("id,status").maybeSingle();
      if(error) throw new Error(`Unable to delete Local Lab job: ${error.message}`);
      if(!job) return json({success:false,error:"The job changed state or could not be deleted. Refresh the job list and try again."},409);
      return json({success:true,job,message:"Local Lab setup job deleted. The Local Lab assignment, runner registration, course enrollment and Cloud Labs were preserved."});
    }
    if(action==="local_setup_job_cancel") {
      stage="local_setup_job_cancel";
      const jobId=String(body.job_id||"").trim();
      if(!jobId) return json({success:false,error:"Select a Local Lab setup job."},400);
      const {data:job,error}=await admin.from("local_lab_setup_jobs").update({
        status:"cancelled",message:"Cancelled by administrator.",updated_at:new Date().toISOString()
      }).eq("id",jobId).in("status",["queued","claimed","running","verification"])
        .select("id,status").maybeSingle();
      if(error) throw new Error(`Unable to cancel Local Lab setup job: ${error.message}`);
      if(!job) return json({success:false,error:"Job was not found or is already completed."},409);
      return json({success:true,job,message:"Local Lab setup job cancelled."});
    }
    if(action==="request") {
      stage="request:validate_payload";
      if(body.deployment_type!=="internal") return json({success:false,error:"External Labs is an independent service and cannot be created through NextGen Lab Management."},409);
      const external=false;
      stage="request:load_course";
      const {data:course,error:courseError}=await admin.from("courses").select("id,name,slug").eq("id",body.course_id).single();
      if(courseError||!course) return json({success:false,error:"Selected curriculum was not found."},400);
      // Resolve the actual lab template identifier. Course slugs (for example "genai")
      // are not interchangeable with lab template IDs (for example "genai-llm-practitioner").
      stage="request:load_course_template";
      const {data:labTemplate,error:templateError}=await admin.from("lab_course_templates")
        .select("id,course_id,course_name,lab_category,level").eq("course_id",course.id).maybeSingle();
      if(templateError) throw new Error(`Unable to resolve the lab template for ${course.name}: ${templateError.message}`);
      if(!labTemplate) return json({success:false,error:`No lab template is configured for ${course.name}. Configure its course-mapped template before requesting a deployment.`},409);
      const studentCount=Number(body.student_count);
      if(!Number.isInteger(studentCount)||studentCount<1||studentCount>500)
        return json({success:false,error:"Participant count must be between 1 and 500."},400);
      let estimate=null;
      if(external){
        const {data:cp}=await admin.from("lab_cost_profiles").select("*").eq("course_id",body.course_id).eq("template_key",course.slug||"default").maybeSingle();
        if(!cp) return json({success:false,error:"Configure a cost profile before requesting an external deployment."},409);
        const students=Number(body.student_count),days=Number(body.duration_days);
        if(!Number.isInteger(students)||students<1||students>500||!Number.isInteger(days)||days<1||days>365) return json({success:false,error:"Student count or total lab duration is outside the allowed range."},400);
        const workers=Math.ceil(students/Number(cp.estimated_students_per_worker));
        const total=(Number(cp.base_vps_daily)+workers*Number(cp.worker_vps_daily)+students*Number(cp.storage_daily_per_student)+Number(cp.backup_daily))*days;
        estimate={currency:cp.currency,total:Number(total.toFixed(2)),per_student:Number((total/students).toFixed(2)),students,days,workers};
        if(!body.estimate||Number(body.estimate.total)!==estimate.total) return json({success:false,error:"Recalculate the partner estimate before submitting."},409);
      }
      const emails=Array.isArray(body.external_user_emails)?[...new Set(body.external_user_emails.map((x:unknown)=>String(x).trim().toLowerCase()).filter(Boolean))]:[];
      if(external&&(emails.length<1||emails.length>200||emails.some((x:string)=>! /^[^\s@]+@[^\s@]+\\.[^\s@]+$/.test(x)))) return json({success:false,error:"Enter 1–200 valid additional account email addresses."},400);
      if(!external&&emails.length) return json({success:false,error:"External account emails are only allowed for external deployments."},400);
      const accessModel=String(body.access_model||"hybrid");
      if(!["hybrid","persistent","ephemeral"].includes(accessModel)) return json({success:false,error:"Invalid workspace model."},400);
      const labPlatform=String(body.lab_platform||"cloud");
      if(!["local","cloud"].includes(labPlatform)) return json({success:false,error:"Invalid lab platform. Choose Local lab or Cloud lab."},400);
      const duration=Number(body.duration_days);
      if(!Number.isInteger(duration)||duration<1||duration>365) return json({success:false,error:"Total lab duration must be between 1 and 365 days."},400);
      const startAt=body.starts_at?new Date(String(body.starts_at)):new Date();
      if(Number.isNaN(startAt.getTime())) return json({success:false,error:"Invalid lab start date."},400);
      let selectedStudentId:string|null=null;
      let selectedStudentName:string|null=null;
      if(body.student_id) {
        stage="request:validate_student";
        selectedStudentId=String(body.student_id);
        const {data:student,error:studentError}=await admin.from("profiles")
          .select("id,full_name,role,status").eq("id",selectedStudentId).maybeSingle();
        if(studentError) throw new Error(`Unable to validate selected student: ${studentError.message}`);
        if(!student || String(student.role||"student").toLowerCase()!=="student" || String(student.status||"active").toLowerCase()!=="active")
          return json({success:false,error:"Select an active student profile for an individual lab."},400);
        selectedStudentName=String(student.full_name||body.student_name||"").trim()||null;
      }
      stage="request:insert_deployment";
      const {data,error}=await admin.from("lab_deployments").insert({
        deployment_type:body.deployment_type,partner_name:external?String(body.partner_name).trim():null,
        external_user_emails:emails,access_model:accessModel,starts_at:startAt.toISOString(),
        trainer_name:body.trainer_name||null,batch_name:body.batch_name||null,course_id:course.id,course_name:course.name,
        template_key:labTemplate.id,toc:body.toc||null,lab_platform:labPlatform,student_count:studentCount,
        student_id:selectedStudentId,student_name:selectedStudentName,
        duration_days:duration,status:external?"quoted":"requested",estimate,created_by:user.id,
        expires_at:new Date(startAt.getTime()+duration*86400000).toISOString()
      }).select("id,status").single();
      if(error) {
        // Supabase/PostgREST errors are plain objects, not necessarily Error instances.
        // Convert them explicitly so the catch handler preserves the real DB failure.
        const detail=[error.message,error.code?`code=${error.code}`:null,error.details?`details=${error.details}`:null,error.hint?`hint=${error.hint}`:null].filter(Boolean).join("; ");
        throw new Error(`Unable to save lab deployment${detail?`: ${detail}`:"."}`);
      }

      // Admin notification is intentionally deferred until an administrator approves
      // the request. Saving a request must not claim that an email has been sent.
      const notificationStatus="deferred_until_approval";
      const notificationMessage=" Admin notification will be sent after this request is approved.";
      return json({success:true,deployment:{...data,lab_platform:labPlatform},notification_status:notificationStatus,message:`Internal ${labPlatform} lab request saved for admin approval${selectedStudentName?` for ${selectedStudentName}`:""}. ${labPlatform==="cloud"?"No VPS has been rented or provisioned.":"Local setup configuration is saved; device-side execution requires the signed Windows setup runner."}`+notificationMessage});
    }
    if(["provision","extend","destroy"].includes(action))
      return json({success:false,error:"VPS lifecycle adapter is not installed. No infrastructure was changed. Configure and validate the provider adapter before enabling this action."},503);
    return json({success:false,error:"Unsupported lab action."},400);
  } catch(e: unknown) {
    const thrownRecord = e && typeof e === "object" ? e as Record<string, unknown> : null;
    let message = e instanceof Error ? e.message : String(thrownRecord?.message || thrownRecord?.error_description || "Unexpected lab-control exception.");
    const name = e instanceof Error ? e.name : String(thrownRecord?.name || thrownRecord?.code || "UnknownError");
    if (!(e instanceof Error) && thrownRecord) {
      const extra = [thrownRecord.code, thrownRecord.details, thrownRecord.hint].filter(Boolean).map(String).join("; ");
      if (extra && message === "Unexpected lab-control exception.") message += ` (${extra})`;
    }
    // Give admins an actionable migration hint instead of an opaque 500 when v380
    // student identity columns have not yet been applied to the project database.
    if (/student_id|student_name/i.test(message) && /(column|schema cache|does not exist|could not find)/i.test(message)) {
      message = "The v380 student-identity database migration is missing. Apply supabase/local-lab-individual-student-v380.sql, then redeploy lab-control and retry. Original database detail: " + message;
    }
    // Include a correlation ID and processing stage so failures can be diagnosed without
    // exposing credentials, request headers, or provider response bodies.
    const failedAction = action || (typeof body === "object" && body ? String(body.action || "unknown") : "unknown");
    console.error("lab-control failure", JSON.stringify({
      request_id:requestId, stage, action:failedAction, error_name:name, message
    }));
    return json({
      success:false, error:message, stage, action:failedAction,
      error_name:name, request_id:requestId
    },500);
  }
});
