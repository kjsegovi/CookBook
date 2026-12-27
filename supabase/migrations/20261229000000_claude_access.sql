-- HealthyTracking stage 4: Claude can help with the health log, but only after
-- the person turns that on. Steps and workouts are copied here only after a
-- second choice, and deleted when it is turned off. Every change Claude makes is
-- listed for 30 days with what it replaced, so it can be undone.
begin;

alter table public.health_profiles
    add column claude_health boolean not null default false,
    add column claude_movement boolean not null default false;

create table public.health_movement (
    user_id uuid not null references public.health_profiles(user_id) on delete cascade,
    day date not null check (day between date '2000-01-01' and date '2100-12-31'),
    steps integer check (steps between 0 and 1000000),
    workouts jsonb not null default '[]'::jsonb check (jsonb_typeof(workouts) = 'array' and octet_length(workouts::text) <= 8000),
    primary key (user_id, day)
);
create table public.claude_changes (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    operation_id text not null check (operation_id ~ '^[a-zA-Z0-9_-]{8,100}$'),
    -- 'home' is the shared cookbook, which both people see. 'health' is private.
    area text not null check (area in ('home','health')),
    summary text not null check (length(summary) between 1 and 300),
    undo jsonb not null check (jsonb_typeof(undo) = 'object' and octet_length(undo::text) <= 4000000),
    at timestamptz not null default now(),
    undone_at timestamptz,
    unique (user_id, operation_id)
);
create index claude_changes_at on public.claude_changes (at);
alter table public.health_movement enable row level security;
alter table public.claude_changes enable row level security;
revoke all on public.health_movement, public.claude_changes from public, anon, authenticated, service_role;

-- A connected app signs in as the person, and its session carries the app's
-- client_id. It must never reach the private log around the person's choice, nor
-- make that choice.
create function cookbook_private.require_person() returns uuid language plpgsql stable set search_path = '' as $$
begin
    perform cookbook_private.require_login();
    if auth.uid() is null or auth.jwt()->>'client_id' is not null then
        raise exception 'Open HealthyTracking to do this.' using errcode = '42501';
    end if;
    return auth.uid();
end $$;

create or replace function public.sync_health_log(changes jsonb default '[]', new_goals jsonb default null, since bigint default 0) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
    return cookbook_private.sync_health(cookbook_private.require_person(), changes, new_goals, since);
end $$;

-- For the person, in the app ---------------------------------------------------
create function public.read_claude_access() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare account uuid := cookbook_private.require_person();
begin
    return coalesce((select jsonb_build_object('health', claude_health, 'movement', claude_movement) from public.health_profiles where user_id = account),
                    '{"health":false,"movement":false}'::jsonb);
end $$;
create function public.set_claude_access(health boolean, movement boolean) returns jsonb language plpgsql security definer set search_path = '' as $$
declare account uuid := cookbook_private.require_person(); allows_movement boolean := coalesce(health and movement, false);
begin
    insert into public.health_profiles (user_id) values (account) on conflict (user_id) do nothing;
    update public.health_profiles set claude_health = coalesce(health, false), claude_movement = allows_movement where user_id = account;
    if not allows_movement then delete from public.health_movement where user_id = account; end if;
    return public.read_claude_access();
end $$;
create function public.save_movement(days jsonb) returns boolean language plpgsql security definer set search_path = '' as $$
declare account uuid := cookbook_private.require_person();
begin
    -- The lock keeps a copy from landing just after the choice was turned off.
    perform 1 from public.health_profiles where user_id = account and claude_health and claude_movement for update;
    if not found then raise exception 'Sharing steps and workouts is off.' using errcode = '22023'; end if;
    if days is null or jsonb_typeof(days) <> 'array' or jsonb_array_length(days) > 60 then raise exception 'This update could not be read.' using errcode = '22023'; end if;
    insert into public.health_movement (user_id, day, steps, workouts)
    select distinct on (d->>'day') account, (d->>'day')::date, round((d->>'steps')::numeric)::integer, coalesce(d->'workouts', '[]'::jsonb) from jsonb_array_elements(days) d
    on conflict (user_id, day) do update set steps = excluded.steps, workouts = excluded.workouts;
    delete from public.health_movement m where m.user_id = account and m.day < current_date - 400;
    return true;
end $$;

create function cookbook_private.changes_for(account uuid) returns jsonb language sql stable set search_path = '' as $$
    select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'area', c.area, 'summary', c.summary, 'at', c.at, 'undone', c.undone_at is not null, 'mine', c.user_id = account) order by c.at desc), '[]'::jsonb)
    from (select * from public.claude_changes where (area = 'home' or user_id = account) and at > now() - interval '30 days' order by at desc limit 200) c;
$$;
create function public.list_claude_changes() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin return cookbook_private.changes_for(cookbook_private.require_person()); end $$;

-- For Claude, through the Edge Function only -------------------------------------
create function public.claude_read_health(account uuid, from_day date, to_day date, entry_id uuid default null) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare p public.health_profiles;
begin
    select * into p from public.health_profiles where user_id = account;
    if p.claude_health is not true then return '{"allowed":false}'::jsonb; end if;
    if entry_id is null and (from_day is null or to_day is null or to_day < from_day or to_day - from_day > 366) then
        raise exception 'Choose up to a year.' using errcode = '22023';
    end if;
    return jsonb_build_object('allowed', true, 'goals', coalesce(p.goals->'values', '{}'::jsonb), 'movementShared', p.claude_movement,
        'entries', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'day', e.day, 'data', e.data) order by e.day, e.data->>'loggedAt', e.revision), '[]'::jsonb)
                    from public.health_entries e where e.user_id = account and not e.deleted
                      and case when entry_id is null then e.day between from_day and to_day else e.id = entry_id end),
        'movement', case when p.claude_movement and entry_id is null then
            (select coalesce(jsonb_agg(jsonb_build_object('day', m.day, 'steps', m.steps, 'workouts', m.workouts) order by m.day), '[]'::jsonb)
             from public.health_movement m where m.user_id = account and m.day between from_day and to_day) else '[]'::jsonb end);
end $$;

create function public.claude_write_health(account uuid, operation text, summary text, changes jsonb default '[]', goal_changes jsonb default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.health_profiles; before_entries jsonb; dated jsonb; new_goals jsonb; change_id uuid;
begin
    insert into public.health_profiles (user_id) values (account) on conflict (user_id) do nothing;
    select * into strict p from public.health_profiles where user_id = account for update;
    if not p.claude_health then return '{"allowed":false}'::jsonb; end if;
    -- A retry of the same step changes nothing.
    select c.id into change_id from public.claude_changes c where c.user_id = account and c.operation_id = operation;
    if found then return jsonb_build_object('allowed', true, 'changeId', change_id, 'duplicate', true); end if;

    -- The time of a change comes from this clock, so it always follows the last one.
    select coalesce(jsonb_agg(c || jsonb_build_object('changedAt', greatest(now(), e.changed_at))), '[]'::jsonb),
           coalesce(jsonb_agg(jsonb_build_object('id', c->>'id', 'before', case when e.id is null then null else jsonb_build_object('kind', e.kind, 'day', e.day, 'data', e.data) end)), '[]'::jsonb)
      into dated, before_entries
      from jsonb_array_elements(changes) c left join public.health_entries e on e.user_id = account and e.id = (c->>'id')::uuid;
    if exists (select 1 from jsonb_array_elements(changes) c join public.health_entries e on e.user_id = account and e.id = (c->>'id')::uuid where e.deleted) then
        raise exception 'This entry was removed.' using errcode = '40001';
    end if;
    if goal_changes is not null then
        new_goals := jsonb_build_object('changedAt', greatest(now(), p.goals_changed_at), 'values', jsonb_strip_nulls(coalesce(p.goals->'values', '{}'::jsonb) || goal_changes));
    end if;
    perform cookbook_private.sync_health(account, dated, new_goals, 9000000000000000);

    delete from public.claude_changes where at < now() - interval '30 days';
    insert into public.claude_changes (user_id, operation_id, area, summary, undo) values (account, operation, 'health', left(claude_write_health.summary, 300), jsonb_build_object(
        'entries', (select coalesce(jsonb_agg(b || jsonb_build_object('changedAt', e.changed_at)), '[]'::jsonb) from jsonb_array_elements(before_entries) b
                    join public.health_entries e on e.user_id = account and e.id = (b->>'id')::uuid),
        'goals', case when new_goals is null then null else jsonb_build_object('before', coalesce(p.goals->'values', '{}'::jsonb), 'after', new_goals->'values') end)) returning id into change_id;
    return jsonb_build_object('allowed', true, 'changeId', change_id, 'duplicate', false);
end $$;

create function public.claude_record_change(account uuid, operation text, summary text, undo jsonb) returns uuid language plpgsql security definer set search_path = '' as $$
declare change_id uuid;
begin
    delete from public.claude_changes where at < now() - interval '30 days';
    insert into public.claude_changes (user_id, operation_id, area, summary, undo) values (account, operation, 'home', left(claude_record_change.summary, 300), claude_record_change.undo)
        on conflict (user_id, operation_id) do nothing returning id into change_id;
    return change_id;
end $$;
create function public.claude_changes_for(account uuid) returns jsonb language sql stable security definer set search_path = '' as $$ select cookbook_private.changes_for(account) $$;
create function public.claude_find_change(account uuid, change_id uuid) returns jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_build_object('area', area, 'summary', summary, 'undone', undone_at is not null, 'undo', case when area = 'home' then undo end)
    from public.claude_changes where id = change_id and (area = 'home' or user_id = account) and at > now() - interval '30 days';
$$;
create function public.claude_mark_undone(account uuid, change_id uuid) returns void language sql security definer set search_path = '' as $$
    update public.claude_changes set undone_at = coalesce(undone_at, now()) where id = change_id and area = 'home';
$$;
-- Puts back exactly what one change replaced, unless something changed it again.
-- A removed entry returns under a new id, because phones never bring back an old one.
create function public.claude_undo_health(account uuid, change_id uuid) returns void language plpgsql security definer set search_path = '' as $$
declare c public.claude_changes; p public.health_profiles; back jsonb; new_goals jsonb;
begin
    select * into p from public.health_profiles where user_id = account for update;
    select * into c from public.claude_changes where id = change_id and user_id = account and area = 'health' and at > now() - interval '30 days' for update;
    if not found then raise exception 'This change can no longer be undone.' using errcode = '40001'; end if;
    if c.undone_at is not null then return; end if;
    if exists (select 1 from jsonb_array_elements(c.undo->'entries') u join public.health_entries e on e.user_id = account and e.id = (u->>'id')::uuid where e.changed_at <> (u->>'changedAt')::timestamptz)
       or (jsonb_typeof(c.undo->'goals') = 'object' and p.goals->'values' is distinct from c.undo->'goals'->'after') then
        raise exception 'This was changed again since.' using errcode = '40001';
    end if;
    select coalesce(jsonb_agg(case
        when jsonb_typeof(u->'before') = 'object' then jsonb_build_object('id', case when e.deleted then gen_random_uuid() else e.id end, 'changedAt', greatest(now(), e.changed_at)) || (u->'before')
        else jsonb_build_object('id', e.id, 'changedAt', greatest(now(), e.changed_at), 'kind', e.kind, 'day', e.day, 'deleted', true) end), '[]'::jsonb) into back
      from jsonb_array_elements(c.undo->'entries') u join public.health_entries e on e.user_id = account and e.id = (u->>'id')::uuid;
    if jsonb_typeof(c.undo->'goals') = 'object' then new_goals := jsonb_build_object('changedAt', greatest(now(), p.goals_changed_at), 'values', c.undo->'goals'->'before'); end if;
    perform cookbook_private.sync_health(account, back, new_goals, 9000000000000000);
    update public.claude_changes set undone_at = now() where id = change_id;
end $$;

revoke all on all functions in schema cookbook_private from public, anon, authenticated;
revoke all on function public.sync_health_log(jsonb,jsonb,bigint), public.read_claude_access(), public.set_claude_access(boolean,boolean), public.save_movement(jsonb), public.list_claude_changes(),
    public.claude_read_health(uuid,date,date,uuid), public.claude_write_health(uuid,text,text,jsonb,jsonb), public.claude_record_change(uuid,text,text,jsonb), public.claude_changes_for(uuid),
    public.claude_find_change(uuid,uuid), public.claude_mark_undone(uuid,uuid), public.claude_undo_health(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.sync_health_log(jsonb,jsonb,bigint), public.read_claude_access(), public.set_claude_access(boolean,boolean), public.save_movement(jsonb), public.list_claude_changes() to authenticated;
grant execute on function public.claude_read_health(uuid,date,date,uuid), public.claude_write_health(uuid,text,text,jsonb,jsonb), public.claude_record_change(uuid,text,text,jsonb), public.claude_changes_for(uuid),
    public.claude_find_change(uuid,uuid), public.claude_mark_undone(uuid,uuid), public.claude_undo_health(uuid,uuid) to service_role;
commit;
