-- NextGen Local Lab v392.42
-- Idempotent setup-job lifecycle: polling never manufactures endless retries.
-- A terminal job is returned unchanged unless an authenticated admin assignment
-- or explicit student Connect/Repair action requests p_retry_terminal = true.
CREATE OR REPLACE FUNCTION public.ensure_local_lab_setup_job_v452(
  p_request_id uuid,
  p_retry_terminal boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  req public.local_lab_requests%ROWTYPE;
  job public.local_lab_setup_jobs%ROWTYPE;
  created boolean := false;
BEGIN
  SELECT * INTO req
  FROM public.local_lab_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'LOCAL_LAB_REQUEST_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  IF req.status <> 'approved' THEN
    RAISE EXCEPTION 'LOCAL_LAB_REQUEST_NOT_APPROVED' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO job
  FROM public.local_lab_setup_jobs
  WHERE local_lab_request_id = req.id
  ORDER BY created_at DESC
  LIMIT 1;

  IF FOUND THEN
    IF job.status IN ('queued','claimed','running','verification') THEN
      RETURN jsonb_build_object('job_id',job.id,'status',job.status,'created',false);
    END IF;
    IF job.status IN ('completed','failed','cancelled') AND NOT COALESCE(p_retry_terminal,false) THEN
      RETURN jsonb_build_object('job_id',job.id,'status',job.status,'created',false);
    END IF;
  END IF;

  INSERT INTO public.local_lab_setup_jobs(
    local_lab_request_id, student_id, course_id, course_name,
    status, progress, message
  ) VALUES (
    req.id, req.student_id, req.course_id, req.course_name,
    'queued', 0, 'Approved Local Lab installation queued. Waiting for the student Windows runner.'
  )
  ON CONFLICT (local_lab_request_id)
    WHERE status IN ('queued','claimed','running','verification')
  DO NOTHING
  RETURNING * INTO job;

  created := FOUND;
  IF NOT created THEN
    SELECT * INTO job
    FROM public.local_lab_setup_jobs
    WHERE local_lab_request_id = req.id
      AND status IN ('queued','claimed','running','verification')
    ORDER BY created_at DESC
    LIMIT 1;
  END IF;

  IF job.id IS NULL THEN
    RAISE EXCEPTION 'LOCAL_LAB_SETUP_JOB_CREATE_FAILED';
  END IF;

  RETURN jsonb_build_object('job_id',job.id,'status',job.status,'created',created);
END;
$function$;

REVOKE ALL ON FUNCTION public.ensure_local_lab_setup_job_v452(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ensure_local_lab_setup_job_v452(uuid, boolean) TO service_role;
