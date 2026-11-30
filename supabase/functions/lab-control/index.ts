// NextGen Lab Control — Website v313 (verified deployment request persistence and diagnostics)
// Requires SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY. Never expose these to the browser.
// E2E read/write actions are server-side gated by E2E_WRITE_ENABLED.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors: Record<string, string> = {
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
    const {data:profile,error:profileError}=await admin.from("profiles").select("role").eq("id",user.id).maybeSingle();
    if(profileError) throw new Error(`Account role lookup failed: ${profileError.message}`);
    if(profile?.role!=="admin" && action!=="student_launch") return json({success:false,error:"Administrator access required."},403);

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

    // E2E Networks read-only API integration. This allowlist contains GET calls only.
    stage = "action_dispatch";
    const e2eConfig = () => ({
      base: (Deno.env.get("E2E_API_BASE_URL") || "https://api.e2enetworks.com/myaccount").replace(/\/$/, ""),
      apiKey: Deno.env.get("E2E_API_KEY") || "",
      apiToken: Deno.env.get("E2E_API_TOKEN") || "",
      projectId: Deno.env.get("E2E_PROJECT_ID") || "62333",
      location: Deno.env.get("E2E_LOCATION") || "Chennai",
    });
    const e2eReady = (c: ReturnType<typeof e2eConfig>) => Boolean(c.apiKey && c.apiToken && c.projectId && c.location);
    const e2eGet = async (path: string) => {
      const c=e2eConfig();
      if(!e2eReady(c)) throw new Error("Cloud connection credentials are incomplete. Configure the server-side connection secrets.");
      const u=new URL(c.base+path);
      u.searchParams.set("project_id",c.projectId);
      u.searchParams.set("apikey",c.apiKey);
      u.searchParams.set("location",c.location);
      const response=await fetch(u.toString(),{method:"GET",headers:{"Authorization":`Bearer ${c.apiToken}`,"Accept":"application/json"},signal:AbortSignal.timeout(15000)});
      const raw=await response.text();
      let parsed:unknown; try{parsed=raw?JSON.parse(raw):{};}catch{parsed={message:"Provider returned a non-JSON response."};}
