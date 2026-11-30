// NextGen Lab Expiry Worker
// Invoke from Supabase Cron / an external scheduler with Authorization: Bearer <LAB_EXPIRY_CRON_SECRET>.
// Provider deletion is disabled unless E2E_WRITE_ENABLED=true.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{
  status,headers:{"Content-Type":"application/json","Cache-Control":"no-store"}
});
const constantTimeEqual=(a:string,b:string)=>{
  if(a.length!==b.length)return false;
  let diff=0;for(let i=0;i<a.length;i++)diff|=a.charCodeAt(i)^b.charCodeAt(i);
  return diff===0;
};

Deno.serve(async(req)=>{
  if(req.method!=="POST")return json({success:false,error:"Method not allowed."},405);
  const cronSecret=Deno.env.get("LAB_EXPIRY_CRON_SECRET")||"";
  const auth=req.headers.get("Authorization")||"";
  if(cronSecret.length<32||!auth.startsWith("Bearer ")||!constantTimeEqual(auth.slice(7),cronSecret))
    return json({success:false,error:"Unauthorized scheduled worker request."},401);

  const supabaseUrl=Deno.env.get("SUPABASE_URL")||"";
  const serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";
  if(!supabaseUrl||!serviceKey)return json({success:false,error:"Supabase service configuration is incomplete."},503);
  const admin=createClient(supabaseUrl,serviceKey,{auth:{persistSession:false}});
  const writeEnabled=Deno.env.get("E2E_WRITE_ENABLED")==="true";
  const base=(Deno.env.get("E2E_API_BASE_URL")||"https://api.e2enetworks.com/myaccount").replace(/\/$/,"");
  const apiKey=Deno.env.get("E2E_API_KEY")||"";
  const apiToken=Deno.env.get("E2E_API_TOKEN")||"";
  const projectId=Deno.env.get("E2E_PROJECT_ID")||"62333";
  const location=Deno.env.get("E2E_LOCATION")||"Chennai";
  const providerReady=Boolean(apiKey&&apiToken&&projectId&&location);
  const now=new Date().toISOString();

  const {data:due,error:loadError}=await admin.from("lab_workspaces")
    .select("id,deployment_id,status,expires_at,provider_instance_id,provider_status")
    .lte("expires_at",now).neq("status","expired").order("expires_at",{ascending:true}).limit(50);
  if(loadError)return json({success:false,error:`Unable to load expired workspaces: ${loadError.message}`},500);

  const results:any[]=[];
  for(const workspace of due||[]){
    try{
      if(workspace.provider_instance_id && String(workspace.provider_status||"").toLowerCase()!=="deleted"){
        if(!writeEnabled||!providerReady){
          results.push({workspace_id:workspace.id,status:"pending_provider_termination",reason:!writeEnabled?"E2E_WRITE_ENABLED is false":"E2E credentials are incomplete"});
          continue;
        }
        const url=new URL(`${base}/api/v1/nodes/${encodeURIComponent(workspace.provider_instance_id)}/`);
        url.searchParams.set("project_id",projectId);url.searchParams.set("apikey",apiKey);url.searchParams.set("location",location);
        const response=await fetch(url.toString(),{
          method:"DELETE",headers:{"Authorization":`Bearer ${apiToken}`,"Accept":"application/json"},
          signal:AbortSignal.timeout(30000)
        });
        const raw=await response.text();
        let payload:any={};try{payload=raw?JSON.parse(raw):{};}catch{}
        if(!response.ok && response.status!==404 && !(typeof payload?.code==="number"&&payload.code===404))
          throw new Error(`E2E termination failed (HTTP ${response.status}): ${String(payload?.message||payload?.error||"provider error").slice(0,180)}`);
      }
      const {error:updateError}=await admin.from("lab_workspaces").update({
        status:"expired",provider_status:workspace.provider_instance_id?"deleted":workspace.provider_status,
        error_message:null,provider_last_synced_at:new Date().toISOString(),updated_at:new Date().toISOString()
      }).eq("id",workspace.id);
      if(updateError)throw new Error(`Provider cleanup completed but workspace status update failed: ${updateError.message}`);
      results.push({workspace_id:workspace.id,status:"expired"});
    }catch(error){
      const message=String(error instanceof Error?error.message:error).slice(0,500);
      await admin.from("lab_workspaces").update({error_message:message,updated_at:new Date().toISOString()}).eq("id",workspace.id);
      results.push({workspace_id:workspace.id,status:"failed",error:message});
    }
  }
  return json({
    success:results.every(x=>x.status==="expired"),
    processed:results.length,
    expired:results.filter(x=>x.status==="expired").length,
    pending:results.filter(x=>x.status==="pending_provider_termination").length,
    failed:results.filter(x=>x.status==="failed").length,
    results
  },results.some(x=>x.status==="failed")?207:200);
});
