-- HealthyTracking stage 1: each person's private log of food, drinks and
-- weight, plus their goals. Recipes, plans and groceries stay shared; nothing
-- here is. Browser and app roles get no table access. A signed-in person
-- reaches only their own rows, through one function that takes the account from
-- the session and never from its input.
begin;

create table public.health_profiles (
    user_id uuid primary key references auth.users(id) on delete cascade,
    -- Goes up with every change to this person's log, so a phone can ask for
    -- "everything after N". The row lock keeps the numbers in commit order.
    revision bigint not null default 0 check (revision >= 0),
    goals jsonb not null default '{}'::jsonb check (jsonb_typeof(goals) = 'object' and octet_length(goals::text) <= 4000),
    goals_revision bigint not null default 0,
    goals_changed_at timestamptz not null default '-infinity'
);
create table public.health_entries (
    user_id uuid not null references public.health_profiles(user_id) on delete cascade,
    id uuid not null,
    kind text not null check (kind in ('food','drink','weight')),
    -- The day the person was living in, not a UTC day.
    day date not null check (day between date '2000-01-01' and date '2100-12-31'),
    data jsonb not null check (jsonb_typeof(data) = 'object' and octet_length(data::text) <= 8000),
    deleted boolean not null default false,
    changed_at timestamptz not null,
    revision bigint not null,
    primary key (user_id, id)
);
create index health_entries_revision on public.health_entries (user_id, revision);

-- Row security is a second lock behind the missing grants.
alter table public.health_profiles enable row level security;
alter table public.health_entries enable row level security;
revoke all on public.health_profiles, public.health_entries from public, anon, authenticated, service_role;

-- Amounts are numbers from zero up; an unknown amount is left out, never zero.
create function cookbook_private.health_amounts_ok(amounts jsonb) returns boolean language sql immutable set search_path = '' as $$
    -- `case` keeps the later checks from running on something that isn't an object.
    select case when jsonb_typeof(amounts) = 'object' then
        (select count(*) from jsonb_object_keys(amounts)) <= 60
        and not exists (
            select 1 from jsonb_each(amounts) a
            where a.key !~ '^[a-zA-Z0-9]{1,40}$'
               or case when jsonb_typeof(a.value) = 'number' then a.value::text::numeric not between 0 and 1000000 else true end)
        else false end;
$$;
create function cookbook_private.health_entry_ok(entry_kind text, entry jsonb) returns boolean language sql immutable set search_path = '' as $$
    select case entry_kind
        when 'food' then jsonb_typeof(entry->'name') = 'string' and length(entry->>'name') between 1 and 200
            and entry->>'meal' in ('breakfast','lunch','dinner','snack')
            and cookbook_private.health_amounts_ok(entry->'amounts')
        when 'drink' then jsonb_typeof(entry->'name') = 'string' and length(entry->>'name') between 1 and 200
            and jsonb_typeof(entry->'milliliters') = 'number' and (entry->>'milliliters')::numeric > 0 and (entry->>'milliliters')::numeric <= 20000
            and jsonb_typeof(entry->'countsAsWater') = 'boolean'
            and cookbook_private.health_amounts_ok(entry->'amounts')
        when 'weight' then jsonb_typeof(entry->'kilograms') = 'number' and (entry->>'kilograms')::numeric between 1 and 1000
        else false end;
$$;

-- One call saves what changed on this device and returns what changed anywhere
-- since `since`. Sending the same change twice is safe: the id is chosen by the
-- device, and an older edit never replaces a newer one.
create function public.sync_health_log(changes jsonb default '[]', new_goals jsonb default null, since bigint default 0) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    account uuid := auth.uid();
    p public.health_profiles; change jsonb; next_revision bigint; at timestamptz; is_removal boolean; more boolean;
    page constant integer := 500; rows jsonb; last_revision bigint;
begin
    perform cookbook_private.require_login();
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
           or coalesce(change->>'kind','') not in ('food','drink','weight') or coalesce(change->>'day','') !~ '^\d{4}-\d{2}-\d{2}$'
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

revoke all on all functions in schema cookbook_private from public, anon, authenticated;
revoke all on function public.sync_health_log(jsonb,jsonb,bigint) from public, anon, authenticated, service_role;
grant execute on function public.sync_health_log(jsonb,jsonb,bigint) to authenticated;
commit;
