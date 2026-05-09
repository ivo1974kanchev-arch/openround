-- openround database schema
-- PostgreSQL / Supabase

-- ─── Extensions ────────────────────────────────────────────────────────────────
create extension if not exists "uuid-ossp";
create extension if not exists "pgcrypto";

-- ─── Enums ─────────────────────────────────────────────────────────────────────
create type user_role          as enum ('admin', 'recruiter', 'candidate');
create type plan_tier          as enum ('starter', 'growth', 'enterprise');
create type assessment_status  as enum ('draft', 'active', 'archived');
create type invitation_status  as enum ('pending', 'started', 'submitted', 'expired');
create type ats_provider       as enum ('greenhouse', 'lever', 'workday');

-- ─── organizations ─────────────────────────────────────────────────────────────
create table organizations (
  id                  uuid primary key default uuid_generate_v4(),
  name                text        not null,
  slug                text        not null unique,
  plan_tier           plan_tier   not null default 'starter',
  assessment_quota    int         not null default 20,
  assessments_used    int         not null default 0,
  stripe_customer_id  text,
  stripe_sub_id       text,
  billing_email       text,
  ats_credentials     jsonb       default '{}'::jsonb,  -- encrypted at app layer
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

alter table organizations enable row level security;

create policy "org_members_select" on organizations
  for select using (
    id in (
      select org_id from users where id = auth.uid()
    )
  );

create policy "org_admins_update" on organizations
  for update using (
    id in (
      select org_id from users where id = auth.uid() and role = 'admin'
    )
  );

-- ─── users ─────────────────────────────────────────────────────────────────────
create table users (
  id          uuid primary key references auth.users(id) on delete cascade,
  org_id      uuid references organizations(id) on delete set null,
  email       text        not null unique,
  full_name   text,
  role        user_role   not null default 'recruiter',
  avatar_url  text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

alter table users enable row level security;

create policy "users_select_own" on users
  for select using (id = auth.uid());

create policy "org_admins_select_members" on users
  for select using (
    org_id in (
      select org_id from users where id = auth.uid() and role in ('admin', 'recruiter')
    )
  );

create policy "users_update_own" on users
  for update using (id = auth.uid());

-- ─── project_templates ─────────────────────────────────────────────────────────
create table project_templates (
  id               uuid primary key default uuid_generate_v4(),
  name             text     not null,
  slug             text     not null unique,
  description      text,
  language         text     not null,
  repo_url         text     not null,                  -- seed repo
  test_suite_config jsonb   not null default '{}'::jsonb,
  default_rubric   jsonb   not null default '[]'::jsonb,
  is_active        boolean  not null default true,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

alter table project_templates enable row level security;

create policy "templates_public_select" on project_templates
  for select using (is_active = true);

create policy "admins_manage_templates" on project_templates
  for all using (
    exists (
      select 1 from users where id = auth.uid() and role = 'admin'
    )
  );

-- ─── rubrics ───────────────────────────────────────────────────────────────────
create table rubrics (
  id             uuid primary key default uuid_generate_v4(),
  org_id         uuid not null references organizations(id) on delete cascade,
  name           text not null,
  criteria       jsonb not null default '[]'::jsonb,
  -- e.g. [{"key":"architecture","label":"Architecture","weight":0.25}, ...]
  total_points   int  not null default 100,
  created_by     uuid references users(id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

alter table rubrics enable row level security;

create policy "rubrics_org_select" on rubrics
  for select using (
    org_id in (select org_id from users where id = auth.uid())
  );

create policy "rubrics_org_write" on rubrics
  for all using (
    org_id in (
      select org_id from users where id = auth.uid() and role in ('admin', 'recruiter')
    )
  );

-- ─── assessments ───────────────────────────────────────────────────────────────
create table assessments (
  id                  uuid primary key default uuid_generate_v4(),
  org_id              uuid not null references organizations(id) on delete cascade,
  template_id         uuid not null references project_templates(id),
  rubric_id           uuid references rubrics(id) on delete set null,
  title               text not null,
  time_limit_minutes  int  not null default 180,
  ai_logging_enabled  boolean not null default true,
  status              assessment_status not null default 'draft',
  created_by          uuid references users(id) on delete set null,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

alter table assessments enable row level security;

create policy "assessments_org_select" on assessments
  for select using (
    org_id in (select org_id from users where id = auth.uid())
  );

create policy "assessments_org_write" on assessments
  for all using (
    org_id in (
      select org_id from users where id = auth.uid() and role in ('admin', 'recruiter')
    )
  );

-- ─── invitations ───────────────────────────────────────────────────────────────
create table invitations (
  id              uuid primary key default uuid_generate_v4(),
  assessment_id   uuid not null references assessments(id) on delete cascade,
  candidate_email text not null,
  token           text not null unique default encode(gen_random_bytes(32), 'hex'),
  status          invitation_status not null default 'pending',
  expires_at      timestamptz not null default (now() + interval '7 days'),
  started_at      timestamptz,
  submitted_at    timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

alter table invitations enable row level security;

create policy "invitations_org_select" on invitations
  for select using (
    assessment_id in (
      select id from assessments where org_id in (
        select org_id from users where id = auth.uid()
      )
    )
  );

create policy "invitations_org_write" on invitations
  for all using (
    assessment_id in (
      select id from assessments where org_id in (
        select org_id from users where id = auth.uid() and role in ('admin','recruiter')
      )
    )
  );

create policy "invitations_token_select" on invitations
  for select using (true);  -- token lookup handled at API layer with anon key

-- ─── submissions ───────────────────────────────────────────────────────────────
create table submissions (
  id              uuid primary key default uuid_generate_v4(),
  invitation_id   uuid not null unique references invitations(id) on delete cascade,
  assessment_id   uuid not null references assessments(id) on delete cascade,
  candidate_email text not null,
  git_diff_s3_key text,                -- S3 object key for patch file
  artifact_s3_keys jsonb default '[]'::jsonb,
  loom_url        text,
  elapsed_seconds int,
  overall_score   numeric(5,2),
  runner_metadata jsonb default '{}'::jsonb,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

alter table submissions enable row level security;

create policy "submissions_org_select" on submissions
  for select using (
    assessment_id in (
      select id from assessments where org_id in (
        select org_id from users where id = auth.uid()
      )
    )
  );

create policy "submissions_org_write" on submissions
  for all using (
    assessment_id in (
      select id from assessments where org_id in (
        select org_id from users where id = auth.uid() and role in ('admin','recruiter')
      )
    )
  );

-- ─── ai_usage_events ───────────────────────────────────────────────────────────
create table ai_usage_events (
  id                  uuid primary key default uuid_generate_v4(),
  submission_id       uuid not null references submissions(id) on delete cascade,
  tool_name           text not null,       -- e.g. "GitHub Copilot", "ChatGPT"
  prompt_snippet_hash text,               -- sha256 of prompt; never store raw
  occurred_at         timestamptz not null,
  metadata            jsonb default '{}'::jsonb,
  created_at          timestamptz not null default now()
);

alter table ai_usage_events enable row level security;

create policy "ai_events_org_select" on ai_usage_events
  for select using (
    submission_id in (
      select s.id from submissions s
      join assessments a on a.id = s.assessment_id
      where a.org_id in (select org_id from users where id = auth.uid())
    )
  );

create policy "ai_events_insert_runner" on ai_usage_events
  for insert with check (true);  -- restricted to service role at API layer

-- ─── rubric_scores ─────────────────────────────────────────────────────────────
create table rubric_scores (
  id              uuid primary key default uuid_generate_v4(),
  submission_id   uuid not null references submissions(id) on delete cascade,
  rubric_id       uuid not null references rubrics(id) on delete cascade,
  criterion_key   text not null,
  automated_score numeric(5,2),
  reviewer_score  numeric(5,2),
  reviewer_notes  text,
  reviewed_by     uuid references users(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (submission_id, criterion_key)
);

alter table rubric_scores enable row level security;

create policy "rubric_scores_org_select" on rubric_scores
  for select using (
    submission_id in (
      select s.id from submissions s
      join assessments a on a.id = s.assessment_id
      where a.org_id in (select org_id from users where id = auth.uid())
    )
  );

create policy "rubric_scores_org_write" on rubric_scores
  for all using (
    submission_id in (
      select s.id from submissions s
      join assessments a on a.id = s.assessment_id
      where a.org_id in (
        select org_id from users where id = auth.uid() and role in ('admin','recruiter')
      )
    )
  );

-- ─── ats_webhooks ──────────────────────────────────────────────────────────────
create table ats_webhooks (
  id              uuid primary key default uuid_generate_v4(),
  org_id          uuid not null references organizations(id) on delete cascade,
  provider        ats_provider not null,
  endpoint_url    text not null,
  auth_token_enc  text not null,           -- encrypted at application layer
  event_triggers  text[] not null default array['submission.scored'],
  is_active       boolean not null default true,
  last_fired_at   timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

alter table ats_webhooks enable row level security;

create policy "ats_webhooks_org_select" on ats_webhooks
  for select using (
    org_id in (select org_id from users where id = auth.uid())
  );

create policy "ats_