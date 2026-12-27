-- HealthyTracking stage 2: exercise joins each person's private log. What Apple
-- Health holds (steps, workouts, weight from a scale) stays on the phone and is
-- never saved here. The saving itself moves into a private function, so another
-- caller can use the same checks later; the public one still takes the account
-- from the session and never from its input.
begin;

alter table public.health_entries drop constraint health_entries_kind_check;
alter table public.health_entries add constraint health_entries_kind_check check (kind in ('food','drink','weight','exercise'));

create or replace function cookbook_private.health_entry_ok(entry_kind text, entry jsonb) returns boolean language sql immutable set search_path = '' as $$
    select case entry_kind
        when 'food' then jsonb_typeof(entry->'name') = 'string' and length(entry->>'name') between 1 and 200
            and entry->>'meal' in ('breakfast','lunch','dinner','snack')
            and cookbook_private.health_amounts_ok(entry->'amounts')
        when 'drink' then jsonb_typeof(entry->'name') = 'string' and length(entry->>'name') between 1 and 200
            and jsonb_typeof(entry->'milliliters') = 'number' and (entry->>'milliliters')::numeric > 0 and (entry->>'milliliters')::numeric <= 20000
            and jsonb_typeof(entry->'countsAsWater') = 'boolean'
            and cookbook_private.health_amounts_ok(entry->'amounts')
        when 'weight' then jsonb_typeof(entry->'kilograms') = 'number' and (entry->>'kilograms')::numeric between 1 and 1000
        when 'exercise' then jsonb_typeof(entry->'name') = 'string' and length(entry->>'name') between 1 and 200
            and jsonb_typeof(entry->'minutes') = 'number' and (entry->>'minutes')::numeric > 0 and (entry->>'minutes')::numeric <= 1440
            and (not entry ? 'calories' or (jsonb_typeof(entry->'calories') = 'number' and (entry->>'calories')::numeric between 0 and 20000))
        else false end;
$$;


create function cookbook_private.sync_health(account uuid, changes jsonb, new_goals jsonb, since bigint) returns jsonb language plpgsql set search_path = '' as $$
declare
    p public.health_profiles; change jsonb; next_revision bigint; at timestamptz; is_removal boolean; more boolean;
    page constant integer := 500; rows jsonb; last_revision bigint;
begin
    if account is null then raise exception 'Sign in to open your log.' using errcode = '42501'; end if;
    if since is null or since < 0 or changes is null or jsonb_typeof(changes) <> 'array' or jsonb_array_length(changes) > 200 then
        raise exception 'This update could not be read.' using errcode = '22023';
    end if;
    insert into public.health_profiles (user_id) values (account) on conflict (user_id) do nothing;
    select * into strict p from public.health_profiles where user_id = account for update;
    next_revision := p.revision;

    for change in select value from jsonb_array_elements(changes) loop
        is_removal := coalesce(change->'deleted' = 'true'::jsonb, false);
        if jsonb_typeof(change) <> 'object' or coalesce(change->>'id','') !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
           or coalesce(change->>'kind','') not in ('food','drink','weight','exercise') or coalesce(change->>'day','') !~ '^\d{4}-\d{2}-\d{2}$'
           or change->>'changedAt' is null
           or not (is_removal or coalesce(cookbook_private.health_entry_ok(change->>'kind', change->'data'), false)) then
            raise exception 'This entry could not be saved.' using errcode = '22023';
        end if;
        -- A phone with a fast clock can't lock an entry against later edits.
        at := least((change->>'changedAt')::timestamptz, now());
        next_revision := next_revision + 1;
        -- A removed entry keeps its id, so other devices hear about it, and nothing else.
        insert into public.health_entries as e (user_id, id, kind, day, data, deleted, changed_at, revision)
        values (account, (change->>'id')::uuid, change->>'kind', (change->>'day')::date,
                case when is_removal then '{}'::jsonb else change->'data' end, is_removal, at, next_revision)
        on conflict (user_id, id) do update
            set kind = excluded.kind, day = excluded.day, data = excluded.data, deleted = excluded.deleted, changed_at = excluded.changed_at, revision = excluded.revision
            where excluded.changed_at >= e.changed_at and not e.deleted;
        -- A device whose change lost must hear what is kept instead, so that entry counts as changed again.
        if not found then
            update public.health_entries set revision = next_revision where user_id = account and id = (change->>'id')::uuid;
        end if;
    end loop;

    if new_goals is not null then
        if jsonb_typeof(new_goals) <> 'object' or new_goals->>'changedAt' is null or not cookbook_private.health_amounts_ok(new_goals->'values')
           or octet_length(new_goals::text) > 4000 then
            raise exception 'These goals could not be saved.' using errcode = '22023';
        end if;
        at := least((new_goals->>'changedAt')::timestamptz, now());
        next_revision := next_revision + 1;
        if at >= p.goals_changed_at then
            update public.health_profiles set goals = new_goals, goals_revision = next_revision, goals_changed_at = at where user_id = account returning * into p;
        else
            update public.health_profiles set goals_revision = next_revision where user_id = account returning * into p;
        end if;
    end if;
    update public.health_profiles set revision = next_revision where user_id = account;

    select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'day', r.day, 'data', r.data, 'deleted', r.deleted, 'changedAt', r.changed_at) order by r.revision), '[]'::jsonb),
           max(r.revision), count(*) = page
      into rows, last_revision, more
      from (select * from public.health_entries where user_id = account and revision > since order by revision limit page) r;
    return jsonb_build_object('revision', case when more then last_revision else next_revision end, 'more', more, 'entries', rows)
        || case when p.goals_revision > since then jsonb_build_object('goals', p.goals) else '{}'::jsonb end;
end $$;

create or replace function public.sync_health_log(changes jsonb default '[]', new_goals jsonb default null, since bigint default 0) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
    perform cookbook_private.require_login();
    return cookbook_private.sync_health(auth.uid(), changes, new_goals, since);
end $$;

revoke all on all functions in schema cookbook_private from public, anon, authenticated;
revoke all on function public.sync_health_log(jsonb,jsonb,bigint) from public, anon, authenticated, service_role;
grant execute on function public.sync_health_log(jsonb,jsonb,bigint) to authenticated;
commit;
