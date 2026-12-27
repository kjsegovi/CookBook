\o /dev/null
-- Runs after 20261228000000_exercise.sql, on both the migrated and the fresh database.
create function pg_temp.check_true(condition boolean, message text) returns void language plpgsql as $$ begin if condition is distinct from true then raise exception 'Assertion failed: %', message; end if; end $$;
create function pg_temp.expect_error(statement text, expected_state text) returns void language plpgsql as $$
declare actual_state text;
begin
  begin execute statement; exception when others then get stacked diagnostics actual_state = returned_sqlstate; end;
  if actual_state is distinct from expected_state then raise exception 'Expected %, received % for %', expected_state, actual_state, statement; end if;
end $$;
create function pg_temp.food(id text, at timestamptz, name text default 'Soup', extra jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('id',id,'kind','food','day','2027-01-14','changedAt',at,'data',jsonb_build_object('name',name,'meal','lunch','amounts',jsonb_build_object('calories',540))) || extra) $$;

-- Earlier checks end the first person's session. Everyone starts signed in here.
insert into auth.sessions(id,user_id) select id,id from auth.users on conflict (id) do nothing;

-- Nobody reaches the tables, and only signed-in people reach the function.
set role anon;
select pg_temp.expect_error('select * from public.health_entries','42501');
select pg_temp.expect_error('select public.sync_health_log()','42501');
set role service_role;
select pg_temp.expect_error('select * from public.health_entries','42501');
select pg_temp.expect_error('select public.sync_health_log()','42501');
set role authenticated;
select pg_temp.expect_error('select public.sync_health_log()','42501');
set request.jwt.claim.sub = '00000000-0000-4000-8000-000000000004';
select pg_temp.expect_error('select public.sync_health_log()','42501');

-- The first person logs lunch, and reads it back.
set request.jwt.claim.sub = '00000000-0000-4000-8000-000000000001';
select pg_temp.expect_error('select * from public.health_entries','42501');
select pg_temp.expect_error('select * from public.health_profiles','42501');
select pg_temp.expect_error('insert into public.health_profiles(user_id) values (auth.uid())','42501');
select pg_temp.expect_error('select cookbook_private.health_amounts_ok(''{}'')','42501');
select pg_temp.check_true(public.sync_health_log() = '{"revision":0,"more":false,"entries":[]}', 'a new log is empty');
select pg_temp.check_true((public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000001',now() - interval '1 hour')))->'entries'->0->'data'->>'name' = 'Soup', 'an entry is saved');
select pg_temp.check_true(jsonb_array_length((public.sync_health_log('[]',null,1))->'entries') = 0, 'nothing newer is repeated');
-- A newer edit wins, an older one is ignored, and a repeat changes nothing visible.
select pg_temp.check_true((public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000001',now() - interval '30 minutes','Better soup'),null,1))->'entries'->0->'data'->>'name' = 'Better soup', 'a newer edit wins');
select pg_temp.check_true((public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000001',now() - interval '2 hours','Old soup')))->'entries'->0->'data'->>'name' = 'Better soup', 'an older edit is ignored');
-- A fast clock can't lock an entry.
select public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000002',now() + interval '1 year','Tomorrow'));
select pg_temp.check_true((select e->'data'->>'name' from jsonb_array_elements((public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000002',now(),'Today')))->'entries') e where e->>'id' like '%2') = 'Today', 'a future time is capped');

-- The other person sees none of it, even using the same id.
set request.jwt.claim.sub = '00000000-0000-4000-8000-000000000002';
select pg_temp.check_true(jsonb_array_length((public.sync_health_log())->'entries') = 0, 'another person sees nothing');
select public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000001',now(),'Someone else’s lunch'));
select public.sync_health_log('[{"id":"a0000000-0000-4000-8000-000000000002","kind":"food","day":"2027-01-14","changedAt":"2027-01-14T12:00:00Z","deleted":true}]');
set request.jwt.claim.sub = '00000000-0000-4000-8000-000000000001';
select pg_temp.check_true((select count(*) from jsonb_array_elements((public.sync_health_log())->'entries') e where not (e->>'deleted')::boolean and e->'data'->>'name' in ('Better soup','Today')) = 2, 'another person can’t change or remove entries');

-- Removing keeps only the id, and an old phone can't bring the entry back.
select pg_temp.check_true((select e->'data' = '{}' and (e->>'deleted')::boolean from jsonb_array_elements((public.sync_health_log(jsonb_build_array(jsonb_build_object('id','a0000000-0000-4000-8000-000000000001','kind','food','day','2027-01-14','changedAt',now(),'deleted',true,'data',jsonb_build_object('name','Secret')))))->'entries') e where e->>'id' like '%1'), 'a removed entry keeps no details');
select pg_temp.check_true((select (e->>'deleted')::boolean from jsonb_array_elements((public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000001',now())))->'entries') e where e->>'id' like '%1'), 'a removed entry stays removed');
-- A phone that is already up to date, and whose change loses, still hears what was kept.
create temporary table seen as select (public.sync_health_log()->>'revision')::bigint revision;
select pg_temp.check_true((select (e->>'deleted')::boolean from jsonb_array_elements((public.sync_health_log(pg_temp.food('a0000000-0000-4000-8000-000000000001',now()),null,(select revision from seen)))->'entries') e), 'a phone learns that its entry was removed elsewhere');

-- Drinks and weight.
select public.sync_health_log('[{"id":"a0000000-0000-4000-8000-000000000003","kind":"drink","day":"2027-01-14","changedAt":"2026-01-01T00:00:00Z","data":{"name":"Coffee","milliliters":355,"countsAsWater":true,"amounts":{"caffeine":145}}},{"id":"a0000000-0000-4000-8000-000000000004","kind":"weight","day":"2027-01-14","changedAt":"2026-01-01T00:00:00Z","data":{"kilograms":68.2}}]');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.food('not-an-id',now())),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.food('a0000000-0000-4000-8000-000000000009',now(),'')),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.food('a0000000-0000-4000-8000-000000000009',now(),'Soup','{"kind":"mood"}')),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.food('a0000000-0000-4000-8000-000000000009',now(),'Soup','{"data":{"name":"Soup","meal":"lunch","amounts":{"calories":-1}}}')),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.food('a0000000-0000-4000-8000-000000000009',now(),'Soup','{"data":{"name":"Soup","meal":"lunch","amounts":{"calories":"many"}}}')),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.food('a0000000-0000-4000-8000-000000000009',now(),'Soup','{"data":{"name":"Soup","meal":"lunch"}}')),'22023');
select pg_temp.expect_error('select public.sync_health_log(''[{"id":"a0000000-0000-4000-8000-000000000009","kind":"drink","day":"2027-01-14","changedAt":"2026-01-01T00:00:00Z","data":{"name":"Water","countsAsWater":true,"amounts":{}}}]'')','22023');
select pg_temp.expect_error('select public.sync_health_log(''{}'')','22023');
-- Exercise needs a name and a length; its calories may be unknown.
create function pg_temp.exercise(data jsonb) returns jsonb language sql as $$ select jsonb_build_array(jsonb_build_object('id','a0000000-0000-4000-8000-000000000005','kind','exercise','day','2027-01-14','changedAt',now(),'data',data)) $$;
select pg_temp.check_true((select e->'data'->>'minutes' from jsonb_array_elements((public.sync_health_log(pg_temp.exercise('{"name":"Yoga","minutes":45,"calories":120}')))->'entries') e where e->>'id' like '%5') = '45', 'exercise is saved');
select public.sync_health_log(pg_temp.exercise('{"name":"Yoga","minutes":30}'));
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.exercise('{"name":"Yoga"}')),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.exercise('{"name":"Yoga","minutes":0}')),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.exercise('{"name":"Yoga","minutes":1500}')),'22023');
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.exercise('{"name":"Yoga","minutes":30,"calories":"many"}')),'22023');
select pg_temp.expect_error('select cookbook_private.sync_health(''00000000-0000-4000-8000-000000000002'',''[]'',null,0)','42501');
-- One bad entry saves none of its batch.
select pg_temp.expect_error(format('select public.sync_health_log(%L)',pg_temp.food('a0000000-0000-4000-8000-00000000000a',now()) || pg_temp.food('bad',now())),'22023');
select pg_temp.check_true(not exists (select 1 from jsonb_array_elements((public.sync_health_log())->'entries') e where e->>'id' like '%00a'), 'a batch is saved whole or not at all');

-- Goals: newest wins, and an unset goal is simply absent.
select pg_temp.check_true((public.sync_health_log('[]','{"changedAt":"2026-06-01T00:00:00Z","values":{"calories":2100,"water":1893}}'))->'goals'->'values'->>'calories' = '2100', 'goals are saved');
select pg_temp.check_true((public.sync_health_log('[]','{"changedAt":"2026-05-01T00:00:00Z","values":{"calories":1}}'))->'goals'->'values'->>'calories' = '2100', 'older goals are ignored');
select pg_temp.check_true((public.sync_health_log('[]','{"changedAt":"2026-05-01T00:00:00Z","values":{"calories":1}}',(public.sync_health_log()->>'revision')::bigint))->'goals'->'values'->>'calories' = '2100', 'a phone whose goals lose hears the newer ones');
select pg_temp.expect_error('select public.sync_health_log(''[]'',''{"changedAt":"2026-06-01T00:00:00Z","values":{"calories":-5}}'')','22023');
select pg_temp.check_true(not ((public.sync_health_log('[]',null,(public.sync_health_log()->>'revision')::bigint)) ? 'goals'), 'unchanged goals are not repeated');

-- Long histories arrive in pages with nothing skipped.
do $$ declare n int; at bigint := 0; seen int := 0; reply jsonb; begin
  for n in 1..6 loop perform public.sync_health_log((select jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'kind','weight','day','2027-01-15','changedAt',now(),'data','{"kilograms":68}'::jsonb)) from generate_series(1,200))); end loop;
  loop reply := public.sync_health_log('[]',null,at); at := (reply->>'revision')::bigint; seen := seen + jsonb_array_length(reply->'entries'); exit when not (reply->>'more')::boolean; end loop;
  if seen <> 1205 then raise exception 'Assertion failed: pages returned % entries', seen; end if;
end $$;
reset role;
-- Deleting a login deletes its log.
insert into auth.users(id,email,email_confirmed_at) values ('00000000-0000-4000-8000-0000000000ff','leaving@example.test',now());
insert into public.health_profiles(user_id) values ('00000000-0000-4000-8000-0000000000ff');
delete from auth.users where id = '00000000-0000-4000-8000-0000000000ff';
select pg_temp.check_true(not exists (select 1 from public.health_profiles where user_id = '00000000-0000-4000-8000-0000000000ff'), 'the log goes with the login');
delete from public.health_profiles;
