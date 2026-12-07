-- "Recommended for you": picks from outside the library (YouTube, recipe-site
-- feeds, and links an assistant adds). Like the cookbook records, browser roles
-- get no table access; the Edge Function reads and writes through the
-- service-role functions below after verifying the signed-in account. A
-- dismissed pick stays as a row so the same link is never suggested again.
begin;

create table public.recommendations (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.cookbook_meta(household_id) on delete cascade,
    source text not null check (source in ('youtube','tiktok','site')),
    url text not null check (length(url) between 12 and 2000 and url like 'https://%'),
    title text not null check (length(title) between 1 and 200),
    image text not null default '' check (image = '' or (length(image) <= 2000 and image like 'https://%')),
    author text not null default '' check (length(author) <= 200),
    reason text not null default '' check (length(reason) <= 200),
    created_at timestamptz not null default now(),
    dismissed_at timestamptz,
    unique (household_id, url)
);
create index recommendations_shelf on public.recommendations (household_id, created_at desc) where dismissed_at is null;

-- One row per cookbook: when picks were last refreshed, and when YouTube was
-- last searched (its free quota allows about 100 searches a day).
create table public.recommendation_refreshes (
    household_id uuid primary key references public.cookbook_meta(household_id) on delete cascade,
    refreshed_at timestamptz not null,
    youtube_at timestamptz
);

alter table public.recommendations enable row level security;
alter table public.recommendation_refreshes enable row level security;
revoke all on public.recommendations, public.recommendation_refreshes from public, anon, authenticated;
grant all on public.recommendations, public.recommendation_refreshes to service_role;

create function cookbook_private.require_cookbook(cookbook_id uuid) returns void language plpgsql stable security definer set search_path = '' as $$
begin
    if cookbook_id is null or not exists (select 1 from public.cookbook_meta where singleton and household_id = cookbook_id) then
        raise exception 'This cookbook is not available.' using errcode = '42501';
    end if;
end $$;

-- Current picks, newest first.
create function public.list_recommendations(cookbook_id uuid, max_count integer default 12) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    perform cookbook_private.require_cookbook(cookbook_id);
    return (select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'source',r.source,'url',r.url,'title',r.title,'image',r.image,'author',r.author,'reason',r.reason,'createdAt',r.created_at) order by r.created_at desc, r.id), '[]'::jsonb)
        from (select * from public.recommendations where household_id = cookbook_id and dismissed_at is null
              order by created_at desc, id limit greatest(1, least(coalesce(max_count, 12), 50))) r);
end $$;

-- Adds validated picks (the Edge Function checks links and text first; the
-- table constraints check again). Links already known, including dismissed
-- ones, are skipped. Returns the number of new picks.
create function public.add_recommendations(cookbook_id uuid, picks jsonb) returns integer language plpgsql security definer set search_path = '' as $$
declare added integer;
begin
    perform cookbook_private.require_cookbook(cookbook_id);
    if jsonb_typeof(picks) <> 'array' or jsonb_array_length(picks) > 50 then raise exception 'Invalid recommendations.' using errcode = '22023'; end if;
    with inserted as (
        insert into public.recommendations (household_id, source, url, title, image, author, reason)
        select cookbook_id, p->>'source', p->>'url', p->>'title', coalesce(p->>'image',''), coalesce(p->>'author',''), coalesce(p->>'reason','')
        from jsonb_array_elements(picks) p
        on conflict (household_id, url) do nothing
        returning 1
    ) select count(*) into added from inserted;
    -- Picks nobody acted on fade after two months; dismissed links are kept.
    delete from public.recommendations where household_id = cookbook_id and dismissed_at is null and created_at < now() - interval '60 days';
    return added;
end $$;

create function public.dismiss_recommendation(cookbook_id uuid, recommendation_id uuid) returns boolean language plpgsql security definer set search_path = '' as $$
begin
    perform cookbook_private.require_cookbook(cookbook_id);
    update public.recommendations set dismissed_at = coalesce(dismissed_at, now()) where id = recommendation_id and household_id = cookbook_id;
    return found;
end $$;

-- Claims a refresh atomically: at most one per min_seconds per cookbook, and a
-- YouTube search at most once per youtube_seconds (only when one is wanted).
create function public.claim_recommendation_refresh(cookbook_id uuid, min_seconds integer, youtube_seconds integer, want_youtube boolean) returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.recommendation_refreshes; youtube boolean;
begin
    perform cookbook_private.require_cookbook(cookbook_id);
    insert into public.recommendation_refreshes (household_id, refreshed_at) values (cookbook_id, '-infinity') on conflict (household_id) do nothing;
    select * into strict r from public.recommendation_refreshes where household_id = cookbook_id for update;
    if r.refreshed_at > now() - make_interval(secs => greatest(coalesce(min_seconds, 0), 0)) then
        return jsonb_build_object('claimed', false, 'youtube', false, 'refreshedAt', r.refreshed_at);
    end if;
    youtube := coalesce(want_youtube, false) and (r.youtube_at is null or r.youtube_at <= now() - make_interval(secs => greatest(coalesce(youtube_seconds, 0), 0)));
    update public.recommendation_refreshes set refreshed_at = now(), youtube_at = case when youtube then now() else youtube_at end where household_id = cookbook_id;
    return jsonb_build_object('claimed', true, 'youtube', youtube);
end $$;

revoke all on all functions in schema cookbook_private from public, anon, authenticated;
revoke all on function public.list_recommendations(uuid,integer), public.add_recommendations(uuid,jsonb), public.dismiss_recommendation(uuid,uuid), public.claim_recommendation_refresh(uuid,integer,integer,boolean) from public, anon, authenticated;
grant execute on function public.list_recommendations(uuid,integer), public.add_recommendations(uuid,jsonb), public.dismiss_recommendation(uuid,uuid), public.claim_recommendation_refresh(uuid,integer,integer,boolean) to service_role;
commit;
