-- Run as postgres in a disposable local Supabase database after applying all migrations.
-- Synthetic fixtures only. Any failed check raises an exception.
begin;
do $test$
declare
  owner_a uuid := gen_random_uuid();
  member_a uuid := gen_random_uuid();
  outsider uuid := gen_random_uuid();
  project_a uuid := gen_random_uuid();
  project_b uuid := gen_random_uuid();
  session_a uuid := gen_random_uuid();
  story_a uuid := gen_random_uuid();
  team_a uuid := gen_random_uuid();
  card_a uuid := gen_random_uuid();
  started timestamptz;
begin
  insert into auth.users (id, email)
    select u, u::text || '@example.invalid' from unnest(array[owner_a, member_a, outsider]) as u;
  insert into public.projects (id, owner_id, name)
    values (project_a, owner_a, 'SAMPLE A'), (project_b, outsider, 'SAMPLE B');
  insert into public.project_members (project_id, user_id) values (project_a, member_a);
  insert into public.poker_sessions (id, project_id, title, created_by)
    values (session_a, project_a, 'SAMPLE session', owner_a);
  insert into public.stories (id, session_id, title) values (story_a, session_a, 'SAMPLE story');

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', owner_a::text, true);
  insert into public.teams (id, name) values (team_a, 'SAMPLE team');
  insert into public.team_members (team_id, user_id) values (team_a, member_a);
  insert into public.quotations (project_id, min_days, max_days, daily_rate, risk_buffer)
    values (project_a, 8, 10, 2000, 500);
  if not exists (select from public.quotations where project_id = project_a
                 and min_price = 16500 and max_price = 20500) then
    raise exception 'Incorrect range arithmetic';
  end if;
  begin
    insert into public.quotations (project_id, min_days, max_days, daily_rate)
      values (project_a, 4, 3, 2000);
    raise exception 'Reversed range allowed';
  exception when check_violation then null;
  end;

  perform set_config('request.jwt.claim.sub', member_a::text, true);
  insert into public.estimate_events (project_id, story_id, change_summary, reason, before_days, after_days)
    values (project_a, story_a, 'Reuse login screen', 'Existing component', 8, 6),
           (project_a, story_a, 'Add tests', 'Extra edge cases', 6, 7);
  if (select sum(delta_days) from public.estimate_events
      where project_id = project_a and actor_id = member_a) is distinct from -1 then
    raise exception 'Incorrect change or actor';
  end if;
  if exists (select from public.quotations where project_id = project_a) then
    raise exception 'Member read owner pricing';
  end if;
  insert into public.kanban_cards (id, project_id, title, story_id)
    values (card_a, project_a, 'SAMPLE card', story_a);
  update public.kanban_cards set status = 'inprogress' where id = card_a returning started_at into started;
  update public.kanban_cards set status = 'done' where id = card_a;
  if not exists (select from public.kanban_cards where id = card_a and completed_at >= started) then
    raise exception 'Missing work timestamps';
  end if;
  update public.kanban_cards set status = 'review' where id = card_a;
  if not exists (select from public.kanban_cards where id = card_a and completed_at is null
                 and started_at = started) then raise exception 'Reopening lost the start'; end if;

  insert into public.votes (story_id, user_id, value) values (story_a, member_a, 3);
  insert into public.votes (story_id, user_id, value) values (story_a, member_a, 5)
    on conflict (story_id, user_id) do update set value = excluded.value;
  update public.votes set value = 5 where story_id = story_a;
  delete from public.votes where story_id = story_a;
  if (select array_agg(action order by id) from public.vote_history where story_id = story_a)
      is distinct from array['cast','changed','withdrawn'] then raise exception 'Bad vote log'; end if;
  begin
    delete from public.vote_history where story_id = story_a;
    raise exception 'Direct history edit allowed';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', owner_a::text, true);
  if exists (select from public.vote_history where story_id = story_a) then
    raise exception 'Unrevealed history exposed';
  end if;
  update public.stories set revealed = true where id = story_a;
  if not exists (select from public.vote_history where story_id = story_a and old_value = 3 and new_value = 5)
    then raise exception 'Missing revealed vote change'; end if;

  perform set_config('request.jwt.claim.sub', outsider::text, true);
  if exists (select from public.teams where id = team_a)
     or exists (select from public.team_members where team_id = team_a)
     or exists (select from public.estimate_events where project_id = project_a)
     or exists (select from public.vote_history where story_id = story_a) then
    raise exception 'Project or team data exposed';
  end if;
  begin
    insert into public.estimate_events (project_id, change_summary, reason, before_days, after_days)
      values (project_a, 'SAMPLE change', 'SAMPLE reason', 1, 2);
    raise exception 'Outsider wrote event';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.kanban_cards (project_id, story_id, title) values (project_b, story_a, 'Bad link');
    raise exception 'Cross-project story allowed';
  exception when check_violation then null;
  end;

  reset role;
  set local role service_role;
  insert into public.predictions (project_id, team_id, owner_id, run_id, model_version,
                                  predicted_days, delay_probability, is_sample)
    values (project_a, team_a, owner_a, gen_random_uuid(), 'SAMPLE', 7, 0.25, true);
  begin
    update public.predictions set delay_probability = 1.1 where team_id = team_a;
    raise exception 'Invalid probability accepted';
  exception when check_violation then null;
  end;
  begin
    update public.predictions set project_id = project_b where team_id = team_a;
    raise exception 'Cross-owner prediction allowed';
  exception when foreign_key_violation then null;
  end;
  reset role;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', owner_a::text, true);
  if not exists (select from public.predictions where team_id = team_a and is_sample) then
    raise exception 'Missing owner prediction';
  end if;
  begin
    update public.predictions set predicted_days = 5 where team_id = team_a;
    raise exception 'Browser wrote predictions';
  exception when insufficient_privilege then null;
  end;
  reset role;
end;
$test$;
rollback;
