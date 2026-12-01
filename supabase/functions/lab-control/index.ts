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
      const emailNote=emailResult.not_configured?" Approval email not sent: configure RESEND_API_KEY and LAB_NOTIFICATION_FROM_EMAIL.":emailResult.failed?` Approval email sent to ${emailResult.sent} learner(s); ${emailResult.failed} failed and can be retried.`:emailResult.sent?` Approval email sent to ${emailResult.sent} learner(s).`:emailResult.skipped?` Approval email was already sent to ${emailResult.skipped} learner(s); no duplicate email was sent.`:" Approval email was not required for this deployment.";
      return json({success:true,deployment:approvalResult.deployment,workspaces_allocated:allocated,provider_provisioning:false,approval_email:emailResult,
        message:`Deployment approved. ${allocated} learner workspace record(s) queued.${allocationNote}${emailNote} VPS provisioning remains disabled.`});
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
    if(action==="request") {
      if(body.deployment_type!=="internal") return json({success:false,error:"External Labs is an independent service and cannot be created through NextGen Lab Management."},409);
      const external=false;
      const {data:course,error:courseError}=await admin.from("courses").select("id,name,slug").eq("id",body.course_id).single();
      if(courseError||!course) return json({success:false,error:"Selected curriculum was not found."},400);
      // Resolve the actual lab template identifier. Course slugs (for example "genai")
      // are not interchangeable with lab template IDs (for example "genai-llm-practitioner").
      const {data:labTemplate,error:templateError}=await admin.from("lab_course_templates")
        .select("id,course_id,course_name,lab_category,level").eq("course_id",course.id).maybeSingle();
      if(templateError) throw new Error(`Unable to resolve the lab template for ${course.name}: ${templateError.message}`);
      if(!labTemplate) return json({success:false,error:`No lab template is configured for ${course.name}. Configure its course-mapped template before requesting a deployment.`},409);
      const studentCount=Number(body.student_count);
      if(!Number.isInteger(studentCount)||studentCount<1||studentCount>500)
        return json({success:false,error:"Learner count must be between 1 and 500."},400);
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
      const duration=Number(body.duration_days);
      if(!Number.isInteger(duration)||duration<1||duration>365) return json({success:false,error:"Total lab duration must be between 1 and 365 days."},400);
      const startAt=body.starts_at?new Date(String(body.starts_at)):new Date();
      if(Number.isNaN(startAt.getTime())) return json({success:false,error:"Invalid lab start date."},400);
      const {data,error}=await admin.from("lab_deployments").insert({
        deployment_type:body.deployment_type,partner_name:external?String(body.partner_name).trim():null,
        external_user_emails:emails,access_model:accessModel,starts_at:startAt.toISOString(),
        trainer_name:body.trainer_name||null,batch_name:body.batch_name||null,course_id:course.id,course_name:course.name,
        template_key:labTemplate.id,toc:body.toc||null,student_count:studentCount,
        duration_days:duration,status:external?"quoted":"requested",estimate,created_by:user.id,
        expires_at:new Date(startAt.getTime()+duration*86400000).toISOString()
      }).select("id,status").single();
      if(error) throw error;

      // Notify the configured admin mailbox that a new internal lab deployment needs approval.
      // Email failure never rolls back the request: the request remains visible in Admin Dashboard.
      let notificationStatus="not_configured";
      const resendKey=Deno.env.get("RESEND_API_KEY")||"";
      const notifyTo=Deno.env.get("LAB_ADMIN_NOTIFICATION_EMAIL")||"admissions@nextgendevsecops.in";
      const notifyFrom=Deno.env.get("LAB_NOTIFICATION_FROM_EMAIL")||Deno.env.get("CERTIFICATE_FROM_EMAIL")||"";
      if(resendKey&&notifyFrom&&notifyTo){
        const esc=(value:unknown)=>String(value??"").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/'/g,"&#39;");
        const site=(Deno.env.get("SITE_URL")||"https://nextgendevsecops.in").replace(/\/$/,"");
        const html=`<div style="font-family:Arial,sans-serif;max-width:620px;margin:auto;color:#17243b"><h2>Lab deployment approval required</h2><p>A new NextGen lab deployment request is waiting for admin review.</p><table style="border-collapse:collapse;width:100%"><tr><td style="padding:8px;border-bottom:1px solid #ddd">Course</td><td style="padding:8px;border-bottom:1px solid #ddd"><strong>${esc(course.name)}</strong></td></tr><tr><td style="padding:8px;border-bottom:1px solid #ddd">Learners</td><td style="padding:8px;border-bottom:1px solid #ddd">${Number(body.student_count)}</td></tr><tr><td style="padding:8px;border-bottom:1px solid #ddd">Duration</td><td style="padding:8px;border-bottom:1px solid #ddd">${duration} days</td></tr><tr><td style="padding:8px;border-bottom:1px solid #ddd">Workspace model</td><td style="padding:8px;border-bottom:1px solid #ddd">${esc(accessModel)}</td></tr><tr><td style="padding:8px;border-bottom:1px solid #ddd">Request ID</td><td style="padding:8px;border-bottom:1px solid #ddd">${esc(data.id)}</td></tr></table><p>No cloud workspace has been created yet. Review and approve the request in the <a href="${esc(site)}/admin-portal/">NextGen Admin Portal</a>.</p></div>`;
        try{
          const mail=await fetch("https://api.resend.com/emails",{method:"POST",headers:{"Authorization":`Bearer ${resendKey}`,"Content-Type":"application/json"},body:JSON.stringify({from:notifyFrom,to:[notifyTo],subject:`Approval required: ${course.name} lab deployment`,html}),signal:AbortSignal.timeout(12000)});
          if(!mail.ok){console.error("lab approval notification failed",JSON.stringify({request_id:requestId,http_status:mail.status}));notificationStatus="failed";}
          else notificationStatus="sent";
        }catch(mailError){
          console.error("lab approval notification failed",JSON.stringify({request_id:requestId,error_name:mailError instanceof Error?mailError.name:"UnknownError"}));
          notificationStatus="failed";
        }
      }
      const notificationMessage=notificationStatus==="sent"?" Admin notification email sent.":notificationStatus==="failed"?" Admin notification email failed; the request remains available in the dashboard.":" Configure RESEND_API_KEY and LAB_NOTIFICATION_FROM_EMAIL to enable admin email notifications.";
      return json({success:true,deployment:data,notification_status:notificationStatus,message:"Internal lab request saved for admin approval. No VPS has been rented or provisioned."+notificationMessage});
    }
    if(["provision","extend","destroy"].includes(action))
      return json({success:false,error:"VPS lifecycle adapter is not installed. No infrastructure was changed. Configure and validate the provider adapter before enabling this action."},503);
    return json({success:false,error:"Unsupported lab action."},400);
  } catch(e: unknown) {
    const message = e instanceof Error ? e.message : "Unexpected lab-control exception.";
    const name = e instanceof Error ? e.name : "UnknownError";
    // Include a correlation ID and processing stage so failures can be diagnosed without
    // exposing credentials, request headers, or provider response bodies.
    console.error("lab-control failure", JSON.stringify({request_id:requestId,stage,error_name:name,message}));
    return json({success:false,error:message,stage,request_id:requestId},500);
  }
});
