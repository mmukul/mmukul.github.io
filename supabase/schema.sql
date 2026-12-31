-- ============================================================
-- NextGen DevSecOps AI — Production LMS Supabase Schema
-- ============================================================
-- Single source of truth for:
--   • Student LMS
--   • Admin Portal
--   • Course / Batch / Enrollment management
--   • Progress / Assignments / Submissions / Certificates
--   • Zoom Cloud Recordings
--   • Active-student access control
--   • Least-privilege Row Level Security (RLS)
--
-- Safe to run on a fresh Supabase project.
-- For an existing project, review the migration notes at the end.
-- Never put a Supabase service_role/secret key in the website.
-- ============================================================

create extension if not exists pgcrypto;

-- ============================================================
-- 1. Core tables
-- ============================================================

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  student_id text unique,
  full_name text not null,
  phone text,
  role text not null default 'student',
  status text not null default 'active',
  invitation_status text,
  invited_at timestamptz,
  accepted_at timestamptz,
  created_at timestamptz not null default now(),
  constraint profiles_invitation_status_check
    check (invitation_status is null or invitation_status in ('pending','accepted')),
  constraint profiles_role_check check (role in ('student','admin')),
  constraint profiles_status_check check (status in ('active','inactive'))
);

create table if not exists public.courses (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text unique not null,
  description text,
  created_at timestamptz not null default now()
);

create table if not exists public.batches (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  course_id uuid references public.courses(id) on delete set null,
  start_date date,
  end_date date,
  status text not null default 'planned'
    check (status in ('planned','active','completed')),
  created_at timestamptz not null default now()
);

create table if not exists public.enrollments (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  course_id uuid not null references public.courses(id) on delete cascade,
  batch_id uuid references public.batches(id) on delete set null,
  status text not null default 'active'
    check (status in ('active','completed','cancelled')),
  enrolled_at timestamptz not null default now(),
  unique(student_id, course_id, batch_id)
);

create table if not exists public.modules (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.courses(id) on delete cascade,
  title text not null,
  sort_order int not null default 0
);

create table if not exists public.lessons (
  id uuid primary key default gen_random_uuid(),
  module_id uuid not null references public.modules(id) on delete cascade,
  title text not null,
  content_path text,
  sort_order int not null default 0
);

create table if not exists public.progress (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  lesson_id uuid not null references public.lessons(id) on delete cascade,
  completed boolean not null default false,
  completed_at timestamptz,
  unique(student_id, lesson_id)
);

create table if not exists public.assignments (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.courses(id) on delete cascade,
  title text not null,
  description text,
  due_date date,
  material_path text
);

create table if not exists public.submissions (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.assignments(id) on delete cascade,
  student_id uuid not null references public.profiles(id) on delete cascade,
  submission_path text,
  notes text,
  status text not null default 'submitted'
    check (status in ('submitted','reviewed','returned')),
  feedback text,
  submitted_at timestamptz not null default now(),
  reviewed_at timestamptz
);

create table if not exists public.certificates (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  course_id uuid not null references public.courses(id) on delete cascade,
  certificate_number text unique,
  file_path text,
  issued_at timestamptz
);

-- Zoom Cloud Recording metadata. The actual video remains hosted by Zoom.
create table if not exists public.recordings (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.courses(id) on delete cascade,
  title text not null,
  description text,
  recording_date date,
  duration_minutes int,
  zoom_url text not null,
  zoom_passcode text,
  published boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Existing deployments may already have the older recordings column names.
-- Add the canonical columns and migrate legacy values without deleting data.
alter table public.recordings add column if not exists recording_date date;
alter table public.recordings add column if not exists zoom_url text;
alter table public.recordings add column if not exists zoom_passcode text;
alter table public.recordings add column if not exists published boolean default true;
alter table public.recordings add column if not exists updated_at timestamptz default now();
do $$
begin
  if exists (select 1 from information_schema.columns where table_schema='public' and table_name='recordings' and column_name='session_date') then
    update public.recordings set recording_date = coalesce(recording_date, session_date) where recording_date is null;
  end if;
  if exists (select 1 from information_schema.columns where table_schema='public' and table_name='recordings' and column_name='recording_url') then
    update public.recordings set zoom_url = coalesce(zoom_url, recording_url) where zoom_url is null;
  end if;
  if exists (select 1 from information_schema.columns where table_schema='public' and table_name='recordings' and column_name='passcode') then
    update public.recordings set zoom_passcode = coalesce(zoom_passcode, passcode) where zoom_passcode is null;
  end if;
end $$;

-- ============================================================
-- 2. Existing-schema compatibility / normalization
-- ============================================================

-- Older versions used status = completed on profiles.
-- Normalize it to inactive before enforcing the production constraint.
update public.profiles
set status = 'inactive'
where status = 'completed';

-- If the original table already exists without role, add it safely.
alter table public.profiles
  add column if not exists role text not null default 'student';

-- Older schemas may still have the old constraints. Remove them by name
-- before applying the production constraints below.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles drop constraint if exists profiles_status_check;

alter table public.profiles
  add constraint profiles_role_check
  check (role in ('student','admin'));

alter table public.profiles
  add constraint profiles_status_check
  check (status in ('active','inactive'));

-- ============================================================
-- 3. Indexes
-- ============================================================

create index if not exists idx_enrollments_student on public.enrollments(student_id);
create index if not exists idx_enrollments_course on public.enrollments(course_id);
create index if not exists idx_modules_course on public.modules(course_id);
create index if not exists idx_lessons_module on public.lessons(module_id);
create index if not exists idx_progress_student on public.progress(student_id);
create index if not exists idx_assignments_course on public.assignments(course_id);
create index if not exists idx_submissions_student on public.submissions(student_id);
create index if not exists idx_submissions_assignment on public.submissions(assignment_id);
create index if not exists idx_certificates_student on public.certificates(student_id);
create index if not exists idx_recordings_course on public.recordings(course_id);
create index if not exists idx_recordings_published on public.recordings(published);

-- ============================================================
-- 4. Helper functions
-- ============================================================

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.role = 'admin'
      and p.status = 'active'
      and coalesce(auth.jwt()->>'aal', 'aal1') = 'aal2'
  );
$$;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

create or replace function public.is_active_student()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.role = 'student'
      and p.status = 'active'
  );
$$;

revoke all on function public.is_active_student() from public;
grant execute on function public.is_active_student() to authenticated;

-- Used by RLS to determine whether the current student is enrolled in a course.
create or replace function public.is_enrolled_in_course(target_course_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    join public.enrollments e on e.student_id = p.id
    where p.id = auth.uid()
      and p.role = 'student'
      and p.status = 'active'
      and e.course_id = target_course_id
      and e.status in ('active','completed')
  );
$$;

revoke all on function public.is_enrolled_in_course(uuid) from public;
grant execute on function public.is_enrolled_in_course(uuid) to authenticated;

-- Automatically create a normal student profile for a new Auth user.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, full_name, role, status)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)),
    'student',
    'inactive'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke all on function public.handle_new_user() from public;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- Activate invited students only after Supabase Auth confirms their email.
-- This keeps unaccepted invitations inactive while ensuring accepted invitations
-- become usable without a manual Admin Portal status change.
create or replace function public.handle_auth_user_email_confirmed()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.email_confirmed_at is not null
     and (old.email_confirmed_at is null
          or old.email_confirmed_at is distinct from new.email_confirmed_at) then
    update public.profiles
       set status = 'active',
           invitation_status = 'accepted',
           accepted_at = new.email_confirmed_at
     where id = new.id
       and role = 'student'
       and invitation_status = 'pending';
  end if;
  return new;
end;
$$;

revoke all on function public.handle_auth_user_email_confirmed() from public;

drop trigger if exists on_auth_user_email_confirmed on auth.users;
create trigger on_auth_user_email_confirmed
after update of email_confirmed_at on auth.users
for each row execute procedure public.handle_auth_user_email_confirmed();

-- ============================================================
-- 5. Seed current courses
-- ============================================================

insert into public.courses (name, slug, description) values
  ('DevOps','devops','Practical DevOps training'),
  ('DevSecOps & AppSec','devsecops-appsec','Foundational, Intermediate and Advanced DevSecOps & AppSec training'),
  ('GenAI & AI Security','genai-ai-security','Practical Generative AI and AI Security training')
on conflict (slug) do update
set name = excluded.name,
    description = excluded.description;

-- ============================================================
-- 6. Enable RLS
-- ============================================================

alter table public.profiles enable row level security;
alter table public.courses enable row level security;
alter table public.batches enable row level security;
alter table public.enrollments enable row level security;
alter table public.modules enable row level security;
alter table public.lessons enable row level security;
alter table public.progress enable row level security;
alter table public.assignments enable row level security;
alter table public.submissions enable row level security;
alter table public.certificates enable row level security;
alter table public.recordings enable row level security;

-- ============================================================
-- 7. Rebuild RLS policies cleanly
-- ============================================================
-- Dropping these policy names first makes this section re-runnable.

-- Profiles
 drop policy if exists "students read own profile" on public.profiles;
 drop policy if exists "students update own profile" on public.profiles;
 drop policy if exists "students insert own profile" on public.profiles;
 drop policy if exists "admins manage profiles" on public.profiles;
create policy "students read own profile"
on public.profiles for select to authenticated
using (id = auth.uid());

-- Students must NOT be able to change role/status themselves.
-- Profile changes are managed by the Admin Portal.
create policy "admins manage profiles"
on public.profiles for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Courses
 drop policy if exists "authenticated read courses" on public.courses;
 drop policy if exists "admins manage courses" on public.courses;
 drop policy if exists "students read enrolled courses" on public.courses;
create policy "students read enrolled courses"
on public.courses for select to authenticated
using (public.is_active_student() and public.is_enrolled_in_course(id));

create policy "admins manage courses"
on public.courses for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Batches
 drop policy if exists "students read own batches" on public.batches;
 drop policy if exists "admins manage batches" on public.batches;
create policy "students read own batches"
on public.batches for select to authenticated
using (
  public.is_active_student()
  and exists (
    select 1 from public.enrollments e
    where e.student_id = auth.uid()
      and e.batch_id = public.batches.id
      and e.status in ('active','completed')
  )
);

create policy "admins manage batches"
on public.batches for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Enrollments
 drop policy if exists "students read own enrollments" on public.enrollments;
 drop policy if exists "admins manage enrollments" on public.enrollments;
create policy "students read own enrollments"
on public.enrollments for select to authenticated
using (
  student_id = auth.uid()
  and public.is_active_student()
);

create policy "admins manage enrollments"
on public.enrollments for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Modules
 drop policy if exists "students read modules" on public.modules;
 drop policy if exists "admins manage modules" on public.modules;
create policy "students read enrolled modules"
on public.modules for select to authenticated
using (public.is_enrolled_in_course(course_id));

create policy "admins manage modules"
on public.modules for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Lessons
 drop policy if exists "students read lessons" on public.lessons;
 drop policy if exists "admins manage lessons" on public.lessons;
create policy "students read enrolled lessons"
on public.lessons for select to authenticated
using (
  exists (
    select 1
    from public.modules m
    where m.id = public.lessons.module_id
      and public.is_enrolled_in_course(m.course_id)
  )
);

create policy "admins manage lessons"
on public.lessons for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Progress
 drop policy if exists "students read own progress" on public.progress;
 drop policy if exists "students write own progress" on public.progress;
 drop policy if exists "students update own progress" on public.progress;
 drop policy if exists "admins manage progress" on public.progress;
create policy "students read own progress"
on public.progress for select to authenticated
using (student_id = auth.uid() and public.is_active_student());

create policy "students write own progress"
on public.progress for insert to authenticated
with check (
  student_id = auth.uid()
  and public.is_active_student()
  and exists (
    select 1
    from public.lessons l
    join public.modules m on m.id = l.module_id
    where l.id = public.progress.lesson_id
      and public.is_enrolled_in_course(m.course_id)
  )
);

create policy "students update own progress"
on public.progress for update to authenticated
using (
  student_id = auth.uid()
  and public.is_active_student()
  and exists (
    select 1
    from public.lessons l
    join public.modules m on m.id = l.module_id
    where l.id = public.progress.lesson_id
      and public.is_enrolled_in_course(m.course_id)
  )
)
with check (
  student_id = auth.uid()
  and public.is_active_student()
  and exists (
    select 1
    from public.lessons l
    join public.modules m on m.id = l.module_id
    where l.id = public.progress.lesson_id
      and public.is_enrolled_in_course(m.course_id)
  )
);

create policy "admins manage progress"
on public.progress for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Assignments
 drop policy if exists "students read assignments" on public.assignments;
 drop policy if exists "admins manage assignments" on public.assignments;
create policy "students read enrolled assignments"
on public.assignments for select to authenticated
using (public.is_enrolled_in_course(course_id));

create policy "admins manage assignments"
on public.assignments for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Submissions
 drop policy if exists "students read own submissions" on public.submissions;
 drop policy if exists "students create own submissions" on public.submissions;
 drop policy if exists "admins manage submissions" on public.submissions;
create policy "students read own submissions"
on public.submissions for select to authenticated
using (student_id = auth.uid() and public.is_active_student());

create policy "students create own submissions"
on public.submissions for insert to authenticated
with check (
  student_id = auth.uid()
  and public.is_active_student()
  and exists (
    select 1
    from public.assignments a
    where a.id = public.submissions.assignment_id
      and public.is_enrolled_in_course(a.course_id)
  )
);

create policy "admins manage submissions"
on public.submissions for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Certificates
 drop policy if exists "students read own certificates" on public.certificates;
 drop policy if exists "admins manage certificates" on public.certificates;
create policy "students read own certificates"
on public.certificates for select to authenticated
using (
  student_id = auth.uid()
  and public.is_active_student()
);

create policy "admins manage certificates"
on public.certificates for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Zoom Recordings
 drop policy if exists "students read published recordings" on public.recordings;
 drop policy if exists "admins manage recordings" on public.recordings;
create policy "students read published recordings"
on public.recordings for select to authenticated
using (
  published = true
  and public.is_enrolled_in_course(course_id)
);

create policy "admins manage recordings"
on public.recordings for all to authenticated
using (public.is_admin())
with check (public.is_admin());

-- ============================================================
-- 8. Storage guidance
-- ============================================================
-- Create these PRIVATE buckets from Supabase Storage:
--   course-materials
--   assignments
--   certificates
--
-- Do NOT store Zoom videos in GitHub Pages or Supabase Storage.
-- Keep the Zoom recording hosted by Zoom and store only its URL
-- and optional passcode in public.recordings.

-- ============================================================
-- 9. First-admin bootstrap
-- ============================================================
-- After the first user has signed up, run ONE manual bootstrap:
--
-- update public.profiles
-- set role = 'admin', status = 'active'
-- where id = 'AUTH-USER-UUID';
--
-- Verify:
-- select id, full_name, role, status from public.profiles;
-- ============================================================

-- Existing database note:
-- If your current profiles table contains status='completed', this schema
-- converts those rows to 'inactive' before applying the production check.
-- Existing course/enrollment data is preserved.
-- ============================================================


-- ============================================================
-- 10. Student Lab Assignments
-- ============================================================
-- Canonical lab assignment table used by both Admin Portal and Student Portal.
create table if not exists public.lab_assignments (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  lab_type text not null check (lab_type in ('browser','local','aws')),
  lab_name text not null,
  access_url text,
  status text not null default 'assigned' check (status in ('assigned','active','inactive','expired')),
  assigned_at timestamptz not null default now(),
  expires_at timestamptz,
  notes text,
  assigned_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

alter table public.lab_assignments add column if not exists access_url text;
alter table public.lab_assignments add column if not exists notes text;
alter table public.lab_assignments add column if not exists assigned_by uuid references public.profiles(id) on delete set null;
alter table public.lab_assignments add column if not exists assigned_at timestamptz default now();
alter table public.lab_assignments add column if not exists expires_at timestamptz;

create index if not exists idx_lab_assignments_student on public.lab_assignments(student_id);
create index if not exists idx_lab_assignments_status on public.lab_assignments(status);

alter table public.lab_assignments enable row level security;

drop policy if exists "students read own lab assignments" on public.lab_assignments;
drop policy if exists "admins manage lab assignments" on public.lab_assignments;
create policy "students read own lab assignments"
on public.lab_assignments for select to authenticated
using (student_id = auth.uid() and public.is_active_student());

create policy "admins manage lab assignments"
on public.lab_assignments for all to authenticated
using (public.is_admin())
with check (public.is_admin());

grant select on public.lab_assignments to authenticated;
grant insert, update, delete on public.lab_assignments to authenticated;

-- Legacy compatibility table retained for older deployments.
-- New Admin/Student code uses public.lab_assignments above.

create table if not exists public.student_lab_assignments (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  lab_type text not null check (lab_type in ('free','aws')),
  status text not null default 'active' check (status in ('active','inactive','expired')),
  assigned_at timestamptz not null default now(),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  unique(student_id, lab_type)
);

alter table public.student_lab_assignments enable row level security;

drop policy if exists "students read own lab assignments" on public.student_lab_assignments;
create policy "students read own lab assignments"
on public.student_lab_assignments for select to authenticated
using (student_id = auth.uid() and public.is_active_student());

drop policy if exists "admins manage lab assignments" on public.student_lab_assignments;
create policy "admins manage lab assignments"
on public.student_lab_assignments for all to authenticated
using (public.is_admin())
with check (public.is_admin());

grant select, insert, update, delete on public.student_lab_assignments to authenticated;
-- Secure UPI + UTR/manual-payment workflow for NextGen DevSecOps AI
-- Run once in Supabase SQL Editor after reviewing the course prices below.

create table if not exists public.payment_catalog (
  course_key text primary key,
  course_name text not null,
  full_amount numeric(12,2) not null check (full_amount > 0),
  part_amount numeric(12,2) not null check (part_amount > 0 and part_amount <= full_amount),
  active boolean not null default true,
  updated_at timestamptz not null default now()
);

insert into public.payment_catalog(course_key,course_name,full_amount,part_amount,active)
values
 ('devops','DevOps Training',16000,8000,true),
 ('devsecops-foundational','DevSecOps & Application Security Practitioner',20000,10000,true),
 ('devsecops-advanced','DevSecOps & Application Security Specialist',24000,12000,true),
 ('genai','GenAI & LLM Practitioner',28000,14000,true),
 ('ai-powered-devsecops','AI-Powered DevSecOps',32000,16000,true)
on conflict (course_key) do update set
 course_name=excluded.course_name,
 full_amount=excluded.full_amount,
 part_amount=excluded.part_amount,
 active=excluded.active,
 updated_at=now();

create table if not exists public.payment_submissions (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  course_key text not null references public.payment_catalog(course_key),
  course_name text not null,
  payer_name text not null,
  payer_email text not null,
  payer_phone text,
  plan text not null check (plan in ('full','part1','part2')),
  amount numeric(12,2) not null check (amount > 0),
  utr text not null,
  utr_normalized text not null unique,
  status text not null default 'pending' check (status in ('pending','verified','rejected','refunded')),
  admin_notes text,
  verified_by uuid references auth.users(id),
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_payment_submissions_status on public.payment_submissions(status,created_at desc);
create index if not exists idx_payment_submissions_email on public.payment_submissions(lower(payer_email));
create index if not exists idx_payment_submissions_course on public.payment_submissions(course_key,created_at desc);

alter table public.payment_catalog enable row level security;
alter table public.payment_submissions enable row level security;

-- The public website never writes directly to payment_submissions. The Edge Function
-- uses the service role after server-side validation. Admins can review/update payments.
revoke all on table public.payment_catalog from anon, authenticated;
revoke all on table public.payment_submissions from anon, authenticated;
grant select on table public.payment_submissions to authenticated;
grant select, update on table public.payment_catalog to authenticated;

drop policy if exists payment_catalog_admin_select on public.payment_catalog;
create policy payment_catalog_admin_select on public.payment_catalog
for select to authenticated using (public.is_admin());

drop policy if exists payment_submissions_admin_select on public.payment_submissions;
create policy payment_submissions_admin_select on public.payment_submissions
for select to authenticated using (public.is_admin());

drop policy if exists payment_submissions_admin_update on public.payment_submissions;
create policy payment_submissions_admin_update on public.payment_submissions
for update to authenticated
using (public.is_admin())
with check (public.is_admin());

create or replace function public.touch_payment_submission_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at=now(); return new; end; $$;

drop trigger if exists trg_payment_submission_updated_at on public.payment_submissions;
create trigger trg_payment_submission_updated_at
before update on public.payment_submissions
for each row execute function public.touch_payment_submission_updated_at();

comment on table public.payment_submissions is 'Server-created UPI/UTR submissions. Students/public clients cannot insert, update, or read rows directly.';
comment on column public.payment_submissions.status is 'Only admins may change payment status; verified means manually reconciled against the bank/UPI transaction.';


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
\n\n-- v358 compatibility repair for pre-existing assignment_recipients tables.\n-- v358 compatibility repair: existing assignment_recipients tables may predate
-- course_id and batch_id. Add missing columns and backfill course_id from assignments.
alter table public.assignment_recipients
  add column if not exists course_id uuid;

alter table public.assignment_recipients
  add column if not exists batch_id uuid;

alter table public.assignment_recipients
  add column if not exists assigned_at timestamptz not null default now();

update public.assignment_recipients ar
set course_id = a.course_id
from public.assignments a
where a.id = ar.assignment_id
  and ar.course_id is null;

do $$
begin
  if exists (
    select 1 from public.assignment_recipients
    where course_id is null
  ) then
    raise exception 'Cannot backfill assignment_recipients.course_id: one or more rows reference a missing assignment. Review those records before rerunning this migration.';
  end if;

  alter table public.assignment_recipients
    alter column course_id set not null;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.assignment_recipients'::regclass
      and conname = 'assignment_recipients_course_id_fkey'
  ) then
    alter table public.assignment_recipients
      add constraint assignment_recipients_course_id_fkey
      foreign key (course_id) references public.courses(id) on delete cascade;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.assignment_recipients'::regclass
      and conname = 'assignment_recipients_batch_id_fkey'
  ) then
    alter table public.assignment_recipients
      add constraint assignment_recipients_batch_id_fkey
      foreign key (batch_id) references public.batches(id) on delete set null;
  end if;
end $$;

