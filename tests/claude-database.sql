\o /dev/null
-- Runs after health-database.sql and 20261229000000_claude_access.sql.
create function pg_temp.check_true(condition boolean, message text) returns void language plpgsql as $$ begin if condition is distinct from true then raise exception 'Assertion failed: %', message; end if; end $$;
create function pg_temp.expect_error(statement text, expected_state text) returns void language plpgsql as $$
declare actual_state text;
begin
  begin execute statement; exception when others then get stacked diagnostics actual_state = returned_sqlstate; end;
  if actual_state is distinct from expected_state then raise exception 'Expected %, received % for %', expected_state, actual_state, statement; end if;
end $$;
create function pg_temp.soup(name text, id text default 'b0000000-0000-4000-8000-000000000001') returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('id',id,'kind','food','day','2027-01-14','data',jsonb_build_object('name',name,'meal','lunch','amounts',jsonb_build_object('calories',540)))) $$;
create function pg_temp.names(reply jsonb) returns text language sql as $$ select string_agg(e->'data'->>'name', ',' order by e->'data'->>'name') from jsonb_array_elements(reply->'entries') e $$;
\set one '''00000000-0000-4000-8000-000000000001'''
\set two '''00000000-0000-4000-8000-000000000002'''

-- Only the server's own role reaches Claude's functions, and it can't make the person's choices.
set role anon;
select pg_temp.expect_error('select public.read_claude_access()','42501');
select pg_temp.expect_error('select public.claude_read_health(gen_random_uuid(),current_date,current_date)','42501');
set role service_role;
select pg_temp.expect_error('select public.set_claude_access(true,true)','42501');
select pg_temp.expect_error('select * from public.claude_changes','42501');
select pg_temp.expect_error('select * from public.health_movement','42501');
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-4000-8000-000000000001';
select pg_temp.expect_error('select public.claude_read_health(auth.uid(),current_date,current_date)','42501');
select pg_temp.expect_error('select public.claude_write_health(auth.uid(),''operation-1'',''x'')','42501');
select pg_temp.expect_error('select public.claude_undo_health(auth.uid(),gen_random_uuid())','42501');
select pg_temp.expect_error('select * from public.claude_changes','42501');

-- Off to start, and nothing is read or written while it is off.
select pg_temp.check_true(public.read_claude_access() = '{"health":false,"movement":false}', 'access starts off');
select pg_temp.expect_error('select public.save_movement(''[{"day":"2027-01-14","steps":5000}]'')','22023');
set role service_role;
select pg_temp.check_true(public.claude_read_health(:one,'2027-01-01','2027-01-31') = '{"allowed":false}', 'nothing is read while access is off');
select pg_temp.check_true(public.claude_write_health(:one,'operation-0','Added soup',pg_temp.soup('Soup')) = '{"allowed":false}', 'nothing is written while access is off');

-- A connected app can't turn it on or go around it, even with the person's own session.
set role authenticated;
set request.jwt.claim.client_id = 'a-connected-app';
select pg_temp.expect_error('select public.set_claude_access(true,true)','42501');
select pg_temp.expect_error('select public.sync_health_log()','42501');
select pg_temp.expect_error('select public.list_claude_changes()','42501');
set request.jwt.claim.client_id = '';
select pg_temp.check_true(public.set_claude_access(false,true) = '{"health":false,"movement":false}', 'steps can’t be shared without the log');
select pg_temp.check_true(public.set_claude_access(true,false) = '{"health":true,"movement":false}', 'the person turns it on');

-- Claude adds, once, and only for that person.
set role service_role;
create temporary table step as select public.claude_write_health(:one,'operation-1','Added soup',pg_temp.soup('Soup')) reply;
select pg_temp.check_true((select not (reply->>'duplicate')::boolean from step), 'an entry is added');
select pg_temp.check_true((public.claude_write_health(:one,'operation-1','Added soup',pg_temp.soup('Other')))->>'duplicate' = 'true', 'a retry is recognised');
select pg_temp.check_true(pg_temp.names(public.claude_read_health(:one,'2027-01-14','2027-01-14')) = 'Soup', 'a retry changes nothing');
select pg_temp.check_true(public.claude_read_health(:two,'2027-01-14','2027-01-14') = '{"allowed":false}', 'the other person’s log stays closed');
select pg_temp.expect_error('select public.claude_read_health(''00000000-0000-4000-8000-000000000001'',''2025-01-01'',''2027-01-31'')','22023');
select pg_temp.expect_error($$ select public.claude_write_health('00000000-0000-4000-8000-000000000001','operation-x','Bad','[{"id":"b0000000-0000-4000-8000-000000000009","kind":"food","day":"2027-01-14","data":{}}]') $$,'22023');

-- Changing, then undoing, then being too late to undo.
create temporary table edit as select (public.claude_write_health(:one,'operation-2','Changed soup',pg_temp.soup('Better soup'))->>'changeId')::uuid id;
select public.claude_undo_health(:one,(select id from edit));
select pg_temp.check_true(pg_temp.names(public.claude_read_health(:one,'2027-01-14','2027-01-14')) = 'Soup', 'a change is undone');
select pg_temp.expect_error(format('select public.claude_undo_health(%L,%L)','00000000-0000-4000-8000-000000000001',(select (reply->>'changeId') from step)),'40001');

-- Removing keeps nothing in the log itself, and undo brings the entry back once.
create temporary table gone as select (public.claude_write_health(:one,'operation-3','Removed soup','[{"id":"b0000000-0000-4000-8000-000000000001","kind":"food","day":"2027-01-14","deleted":true}]')->>'changeId')::uuid id;
select pg_temp.check_true(pg_temp.names(public.claude_read_health(:one,'2027-01-14','2027-01-14')) is null, 'an entry is removed');
select pg_temp.expect_error(format('select public.claude_undo_health(%L,%L)','00000000-0000-4000-8000-000000000002',(select id from gone)),'40001');
select public.claude_undo_health(:one,(select id from gone)); select public.claude_undo_health(:one,(select id from gone));
select pg_temp.check_true(pg_temp.names(public.claude_read_health(:one,'2027-01-14','2027-01-14')) = 'Soup', 'a removed entry comes back once');
select pg_temp.expect_error($$ select public.claude_write_health('00000000-0000-4000-8000-000000000001','operation-4','Changed soup',pg_temp.soup('Ghost')) $$,'40001');

-- One goal changes and the others stay.
create temporary table goal as select (public.claude_write_health(:one,'operation-5','Set protein','[]','{"protein":130}')->>'changeId')::uuid id;
select pg_temp.check_true((public.claude_read_health(:one,'2027-01-14','2027-01-14'))->'goals' @> '{"protein":130}', 'a goal is set');
select public.claude_undo_health(:one,(select id from goal));
select pg_temp.check_true(not ((public.claude_read_health(:one,'2027-01-14','2027-01-14'))->'goals') ? 'protein', 'a goal is put back');

-- Changes at home show for both people; health changes only for their owner.
select public.claude_record_change(:one,'operation-6','Removed the recipe “Soup”','{"records":[]}');
select pg_temp.check_true(jsonb_array_length(public.claude_changes_for(:two)) = 1, 'the other person sees only shared changes');
select pg_temp.check_true(public.claude_find_change(:two,(select id from goal)) is null, 'the other person can’t open a health change');
set role authenticated;
select pg_temp.check_true(jsonb_array_length(public.list_claude_changes()) = 5, 'the person sees everything Claude changed');

-- Steps only with the second choice, and gone when it is turned off.
select public.set_claude_access(true,true);
select public.save_movement('[{"day":"2027-01-14","steps":5000,"workouts":[{"name":"Run","minutes":30}]}]');
set role service_role;
select pg_temp.check_true((public.claude_read_health(:one,'2027-01-14','2027-01-14'))->'movement'->0->>'steps' = '5000', 'shared steps can be read');
set role authenticated;
select public.set_claude_access(true,false); select public.set_claude_access(true,true);
set role service_role;
select pg_temp.check_true((public.claude_read_health(:one,'2027-01-14','2027-01-14'))->'movement' = '[]', 'turning sharing off deletes the copy');
reset role;
delete from public.claude_changes; delete from public.health_profiles;
