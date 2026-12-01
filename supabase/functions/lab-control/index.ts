// NextGen Lab Control — v341 syntax-clean deployment source (based on v340).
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
    let body: any;
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return json({success:false,error:"Request body must be a JSON object."},400);
      body = parsed;
    } catch {
      return json({success:false,error:"Request body contains invalid JSON."},400);
    }
    const action=String(body.action||"");
    stage = "role_check";
    const {data:profile,error:profileError}=await admin.from("profiles").select("role,status").eq("id",user.id).maybeSingle();
    if(profileError) throw new Error(`Account role lookup failed: ${profileError.message}`);
    if(profile?.role!=="admin" && action!=="student_launch") return json({success:false,error:"Administrator access required."},403);
    if(profile?.role==="admin" && profile.status!=="active") return json({success:false,error:"This administrator account is inactive."},403);

    // Supabase Auth getUser() above validates the access token. Read its signed AAL
    // claim and require aal2 for administrative mutations; never trust a client body flag.
    const adminWriteActions=new Set(["request","approve","reject","reopen","retry_approval_email","extend","delete","destroy","workspace_update","workspace_delete","save_provider_config","save_cost_profile","e2e_create_workspace_node","e2e_workspace_action","e2e_sync_workspace_node","preflight_run","preflight_submit_host"]);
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
      let deploymentResult=await admin.from("lab_deployments")
        .select("id,deployment_type,partner_name,course_name,student_count,status,expires_at,rejection_reason,created_at,course_id,template_key")
        .order("created_at",{ascending:false}).limit(300);
      if(deploymentResult.error && /rejection_reason|template_key|course_id/i.test(deploymentResult.error.message||"")) {
        deploymentResult=await admin.from("lab_deployments")
          .select("id,deployment_type,partner_name,course_name,student_count,status,expires_at,created_at")
          .order("created_at",{ascending:false}).limit(300);
      }
      if(deploymentResult.error) throw new Error(`Unable to load lab deployment approval queue: ${deploymentResult.error.message}`);
      const allDeployments=deploymentResult.data||[];
      // Keep internal/NextGen rows and rows with a missing type; do not silently hide
      // requests because of case or whitespace differences in deployment_type.
      const deployments=allDeployments.filter((d:any)=>{
        const type=String(d.deployment_type||"").trim().toLowerCase();
        return !type || !["external","partner","external_labs"].includes(type);
      });
      const deploymentIds=deployments.map((d:any)=>d.id).filter(Boolean);
      let workspaceCounts:Record<string,number>={};
      if(deploymentIds.length) {
        const {data:workspaceRows,error:workspaceError}=await admin.from("lab_workspaces")
          .select("id,deployment_id").in("deployment_id",deploymentIds).limit(5000);
        if(workspaceError) throw new Error(`Deployments loaded, but workspace counts could not be read: ${workspaceError.message}`);
        for(const w of workspaceRows||[]) { const key=String(w.deployment_id); workspaceCounts[key]=(workspaceCounts[key]||0)+1; }
      }
      return json({success:true,deployments,workspace_counts:workspaceCounts,total:deployments.length,source:"admin_service_role"});
    }

    // Infrastructure Preflight v319. All writes use the service-role client after admin + MFA validation.
    if(action==="preflight_latest") {
      stage="preflight_latest";
      const {data,error}=await admin.from("infrastructure_preflight_runs").select("id,scope,deployment_type,status,checks,summary,created_at,executed_by").order("created_at",{ascending:false}).limit(20);
      if(error) throw new Error(`Unable to load preflight history: ${error.message}`);
