-- An owner can compare the same teams across several client projects.
create table public.teams (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name text not null check (btrim(name) <> ''),
  created_at timestamptz not null default now(),
  unique (owner_id, name),
  unique (id, owner_id)
);

create table public.team_members (
  team_id uuid not null references public.teams(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (team_id, user_id)
);
create index team_members_user_idx on public.team_members(user_id);

-- Keep project-level debate entries even when a linked story is deleted.
create table public.estimate_events (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  story_id uuid references public.stories(id) on delete set null,
  actor_id uuid default auth.uid() references auth.users(id) on delete set null,
  change_summary text not null check (btrim(change_summary) <> ''),
  reason text not null check (btrim(reason) <> ''),
  before_days numeric(10,2) not null check (before_days between 0 and 99999999.99),
  after_days numeric(10,2) not null check (after_days between 0 and 99999999.99),
  delta_days numeric generated always as (after_days - before_days) stored,
  created_at timestamptz not null default clock_timestamp()
);
create index estimate_events_project_time_idx on public.estimate_events(project_id, created_at);
create index estimate_events_story_idx on public.estimate_events(story_id);

-- The current vote stays in votes. The trigger below writes this append-only trail.
create table public.vote_history (
  id bigint generated always as identity primary key,
  project_id uuid not null references public.projects(id) on delete cascade,
  story_id uuid references public.stories(id) on delete set null,
  voter_id uuid references auth.users(id) on delete set null,
  action text not null check (action in ('cast', 'changed', 'withdrawn')),
  old_value int check (old_value in (1,2,3,5,8,13,21)),
  new_value int check (new_value in (1,2,3,5,8,13,21)),
  created_at timestamptz not null default clock_timestamp(),
  check (
    (action = 'cast' and old_value is null and new_value is not null) or
    (action = 'changed' and old_value is not null and new_value is not null and old_value <> new_value) or
    (action = 'withdrawn' and old_value is not null and new_value is null)
  )
);
create index vote_history_story_idx on public.vote_history(story_id, id);
create index vote_history_project_idx on public.vote_history(project_id);

-- One quote is a snapshot. The buffer is a fixed currency amount added once per endpoint.
create table public.quotations (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  created_by uuid default auth.uid() references auth.users(id) on delete set null,
  min_days numeric(10,2) not null check (min_days > 0),
  max_days numeric(10,2) not null check (max_days between min_days and 99999999.99),
  currency text not null default 'INR' check (currency ~ '^[A-Z]{3}$'),
  daily_rate numeric(14,2) not null check (daily_rate between 0 and 999999999999.99),
  risk_buffer numeric(14,2) not null default 0 check (risk_buffer between 0 and 999999999999.99),
  min_price numeric generated always as (round(min_days * daily_rate + risk_buffer, 2)) stored,
  max_price numeric generated always as (round(max_days * daily_rate + risk_buffer, 2)) stored,
  created_at timestamptz not null default now()
);
create index quotations_project_idx on public.quotations(project_id, created_at);

-- Both composite keys require the project and candidate to have the same owner.
alter table public.projects add constraint projects_id_owner_key unique (id, owner_id);
create table public.predictions (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null,
  project_id uuid not null,
  team_id uuid not null,
  owner_id uuid not null,
  model_version text not null check (btrim(model_version) <> ''),
  predicted_days numeric(10,2) not null check (predicted_days between 0 and 99999999.99),
  delay_probability numeric(6,5) not null check (delay_probability between 0 and 1),
  fit_score numeric(5,2) check (fit_score between 0 and 100),
  explanation jsonb check (jsonb_typeof(explanation) = 'object'),
  is_sample boolean not null,
  created_at timestamptz not null default now(),
  foreign key (project_id, owner_id) references public.projects(id, owner_id) on delete cascade,
  foreign key (team_id, owner_id) references public.teams(id, owner_id) on delete cascade,
  unique (project_id, run_id, team_id)
);
create index predictions_team_idx on public.predictions(team_id);

alter table public.kanban_cards
  add column story_id uuid references public.stories(id) on delete set null,
  add column started_at timestamptz,
  add column completed_at timestamptz,
  add constraint card_time_order check (completed_at >= started_at);
create index kanban_cards_story_idx on public.kanban_cards(story_id);

-- Prevent moving parent rows out from under existing story links and audit entries.
create function public.reject_parent_change()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'Cannot move % between parents', tg_table_name using errcode = '23514';
end;
$$;
create trigger keep_session_project before update of project_id on public.poker_sessions
  for each row when (new.project_id is distinct from old.project_id)
  execute function public.reject_parent_change();
create trigger keep_story_session before update of session_id on public.stories
  for each row when (new.session_id is distinct from old.session_id)
  execute function public.reject_parent_change();
create trigger keep_vote_identity before update of story_id, user_id on public.votes
  for each row when (new.story_id is distinct from old.story_id or new.user_id is distinct from old.user_id)
  execute function public.reject_parent_change();

create function public.check_story_link()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.story_id is not null and public.story_project(new.story_id) is distinct from new.project_id then
    raise exception 'Story must belong to the same project' using errcode = '23514';
  end if;
  return new;
end;
$$;
create trigger check_card_story before insert or update of story_id, project_id on public.kanban_cards
  for each row execute function public.check_story_link();
create trigger check_event_story before insert or update of story_id, project_id on public.estimate_events
  for each row execute function public.check_story_link();

-- Record the first observed active state. A direct jump to done has no known start.
-- Reopening clears the finish and retains the first observed start.
create function public.track_card_times()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.status = new.status then return new; end if;
  if new.status in ('inprogress', 'review') and new.started_at is null then
    new.started_at := clock_timestamp();
  end if;
  if new.status = 'done' then
    new.completed_at := coalesce(new.completed_at, clock_timestamp());
  else
    new.completed_at := null;
  end if;
  return new;
end;
$$;
create trigger track_card_times before insert or update of status on public.kanban_cards
  for each row execute function public.track_card_times();

create function public.log_vote_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  sid uuid := coalesce(new.story_id, old.story_id);
  voter uuid := coalesce(new.user_id, old.user_id);
  pid uuid := public.story_project(sid);
begin
  -- A cascading story/user removal is not a withdrawal by a voter.
  if tg_op = 'DELETE' and (pid is null or not exists (select from auth.users where id = voter)) then
    return null;
  end if;
  if tg_op = 'UPDATE' and old.value = new.value then return null; end if;
  insert into public.vote_history (project_id, story_id, voter_id, action, old_value, new_value)
  values (pid, sid, voter,
          case tg_op when 'INSERT' then 'cast' when 'UPDATE' then 'changed' else 'withdrawn' end,
          old.value, new.value);
  return null;
end;
$$;
create trigger log_vote_change after insert or update or delete on public.votes
  for each row execute function public.log_vote_change();

revoke execute on function public.reject_parent_change(), public.check_story_link(),
  public.track_card_times(), public.log_vote_change() from public, anon, authenticated;

-- Explicit grants also limit installations with broad Supabase default privileges.
alter table public.teams enable row level security;
alter table public.team_members enable row level security;
alter table public.estimate_events enable row level security;
alter table public.vote_history enable row level security;
alter table public.quotations enable row level security;
alter table public.predictions enable row level security;

revoke all on public.teams, public.team_members, public.estimate_events, public.vote_history,
  public.quotations, public.predictions from public, anon, authenticated;
grant all on public.teams, public.team_members, public.estimate_events, public.vote_history,
  public.quotations, public.predictions to service_role;
grant select, insert, update, delete on public.teams, public.team_members to authenticated;
grant select on public.estimate_events, public.vote_history, public.quotations, public.predictions to authenticated;
grant insert (project_id, story_id, change_summary, reason, before_days, after_days)
  on public.estimate_events to authenticated;
grant insert (project_id, min_days, max_days, currency, daily_rate, risk_buffer)
  on public.quotations to authenticated;

create policy teams_owner on public.teams for all to authenticated
  using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy roster_owner on public.team_members for all to authenticated
  using (exists (select from public.teams t where t.id = team_id and t.owner_id = auth.uid()))
  with check (exists (select from public.teams t where t.id = team_id and t.owner_id = auth.uid()));
create policy events_read on public.estimate_events for select to authenticated
  using (public.is_project_member(project_id, auth.uid()));
create policy events_append on public.estimate_events for insert to authenticated
  with check (actor_id = auth.uid() and public.is_project_member(project_id, auth.uid()));
create policy history_read on public.vote_history for select to authenticated
  using (public.is_project_member(project_id, auth.uid()) and
    (voter_id = auth.uid() or exists (
      select from public.stories s where s.id = story_id and s.revealed
    )));
create policy quotes_read on public.quotations for select to authenticated
  using (public.is_project_owner(project_id, auth.uid()));
create policy quotes_append on public.quotations for insert to authenticated
  with check (created_by = auth.uid() and public.is_project_owner(project_id, auth.uid()));
create policy predictions_read on public.predictions for select to authenticated
  using (owner_id = auth.uid());
