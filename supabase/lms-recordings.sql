-- NextGen DevSecOps AI — LMS Recordings Extension
-- Run this AFTER the existing supabase/schema.sql and admin security policies.

create table if not exists public.recordings (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.courses(id) on delete cascade,
  title text not null,
  description text,
  recording_date date,
  zoom_url text not null,
  zoom_passcode text,
  duration_minutes integer,
  published boolean not null default false,
  created_at timestamptz not null default now()
);

-- Backward-compatible upgrade for databases where recordings already exists.
alter table public.recordings add column if not exists published boolean not null default false;

alter table public.recordings enable row level security;

drop policy if exists "students read enrolled recordings" on public.recordings;
create policy "students read enrolled recordings" on public.recordings
for select to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role = 'student'
      and p.status = 'active'
  )
  and exists (
    select 1 from public.enrollments e
    where e.student_id = auth.uid()
      and e.course_id = recordings.course_id
      and e.status in ('active','completed')
  )
);

drop policy if exists "admins manage recordings" on public.recordings;
create policy "admins manage recordings" on public.recordings
for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Example (replace course UUID and Zoom URL):
-- insert into public.recordings (course_id,title,description,zoom_url,zoom_passcode,recording_date,duration_minutes,published)
-- values ('COURSE-UUID','DevSecOps Session 01','Introduction to DevSecOps','https://zoom.us/rec/share/...','123456','2026-09-13',120,true);


-- v345: assign recordings to selected enrolled learners.
alter table public.recordings
  add column if not exists recipient_count integer not null default 0;

create table if not exists public.recording_recipients (
  id uuid primary key default gen_random_uuid(),
  recording_id uuid not null references public.recordings(id) on delete cascade,
  student_id uuid not null references public.profiles(id) on delete cascade,
  course_id uuid not null references public.courses(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique(recording_id, student_id)
);

create index if not exists recording_recipients_student_idx
  on public.recording_recipients(student_id, recording_id);
create index if not exists recording_recipients_recording_idx
  on public.recording_recipients(recording_id);

alter table public.recording_recipients enable row level security;

drop policy if exists "admins manage recording recipients" on public.recording_recipients;
create policy "admins manage recording recipients" on public.recording_recipients
for all to authenticated
using (public.is_admin())
with check (public.is_admin());

drop policy if exists "students read own recording recipients" on public.recording_recipients;
create policy "students read own recording recipients" on public.recording_recipients
for select to authenticated
using (student_id = auth.uid());

-- Keep older recordings (recipient_count = 0) course-visible for backward compatibility.
-- New recordings have recipient_count > 0 and are visible only to explicitly selected learners.
drop policy if exists "students read enrolled recordings" on public.recordings;
create policy "students read enrolled recordings" on public.recordings
for select to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'student' and p.status = 'active'
  )
  and exists (
    select 1 from public.enrollments e
    where e.student_id = auth.uid()
      and e.course_id = recordings.course_id
      and e.status in ('active','completed')
  )
  and (
    coalesce(recordings.recipient_count,0) = 0
    or exists (
      select 1 from public.recording_recipients rr
      where rr.recording_id = recordings.id and rr.student_id = auth.uid()
    )
  )
);

comment on column public.recordings.recipient_count is
  '0 means legacy course-wide visibility; greater than 0 means explicit recording_recipients targeting.';
