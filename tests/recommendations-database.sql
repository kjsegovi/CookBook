\o /dev/null
-- Runs after 20261207000000_recommendations.sql, on both the migrated and the fresh database.
create function pg_temp.check_true(condition boolean, message text) returns void language plpgsql as $$ begin if condition is distinct from true then raise exception 'Assertion failed: %', message; end if; end $$;
create function pg_temp.expect_error(statement text, expected_state text) returns void language plpgsql as $$
declare actual_state text;
begin
  begin execute statement; exception when others then get stacked diagnostics actual_state = returned_sqlstate; end;
  if actual_state is distinct from expected_state then raise exception 'Expected %, received % for %', expected_state, actual_state, statement; end if;
end $$;
select set_config('test.cookbook',(select household_id::text from public.cookbook_meta),false);

-- Browsers never touch the table or the functions directly.
set role anon;
select pg_temp.expect_error('select * from public.recommendations','42501');
select pg_temp.expect_error('select public.list_recommendations(current_setting(''test.cookbook'')::uuid)','42501');
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-4000-8000-000000000001';
select pg_temp.expect_error('select * from public.recommendations','42501');
select pg_temp.expect_error('insert into public.recommendations(household_id,source,url,title) values (current_setting(''test.cookbook'')::uuid,''site'',''https://example.com/a'',''A'')','42501');
select pg_temp.expect_error('select public.list_recommendations(current_setting(''test.cookbook'')::uuid)','42501');
select pg_temp.expect_error('select public.add_recommendations(current_setting(''test.cookbook'')::uuid,''[]'')','42501');
select pg_temp.expect_error('select public.dismiss_recommendation(current_setting(''test.cookbook'')::uuid,gen_random_uuid())','42501');
select pg_temp.expect_error('select public.claim_recommendation_refresh(current_setting(''test.cookbook'')::uuid,0,0,true)','42501');
reset role;

set role service_role;
select pg_temp.check_true(public.add_recommendations(current_setting('test.cookbook')::uuid,'[{"source":"site","url":"https://example.com/soup","title":"Soup","reason":"New from Example"},{"source":"youtube","url":"https://www.youtube.com/watch?v=abcdefghijk","title":"Stew","image":"https://i.ytimg.com/vi/abcdefghijk/hq.jpg","author":"Chef"}]') = 2, 'new picks are added');
select pg_temp.check_true(public.add_recommendations(current_setting('test.cookbook')::uuid,'[{"source":"site","url":"https://example.com/soup","title":"Soup again"}]') = 0, 'a known link is skipped');
select pg_temp.check_true(jsonb_array_length(public.list_recommendations(current_setting('test.cookbook')::uuid)) = 2, 'current picks are listed');
select pg_temp.check_true(public.list_recommendations(current_setting('test.cookbook')::uuid,1)->0->>'title' in ('Soup','Stew'), 'the list respects its cap');
select pg_temp.check_true(public.dismiss_recommendation(current_setting('test.cookbook')::uuid,(select id from public.recommendations where url = 'https://example.com/soup')), 'a pick can be dismissed');
select pg_temp.check_true(not public.dismiss_recommendation(current_setting('test.cookbook')::uuid,gen_random_uuid()), 'an unknown pick is not dismissed');
select pg_temp.check_true(jsonb_array_length(public.list_recommendations(current_setting('test.cookbook')::uuid)) = 1, 'dismissed picks leave the shelf');
select pg_temp.check_true(public.add_recommendations(current_setting('test.cookbook')::uuid,'[{"source":"site","url":"https://example.com/soup","title":"Soup"}]') = 0, 'a dismissed link is remembered');
select pg_temp.expect_error('select public.add_recommendations(current_setting(''test.cookbook'')::uuid,''[{"source":"site","url":"http://example.com/plain","title":"Plain"}]'')','23514');
select pg_temp.expect_error('select public.add_recommendations(current_setting(''test.cookbook'')::uuid,''[{"source":"blog","url":"https://example.com/b","title":"B"}]'')','23514');
select pg_temp.expect_error('select public.add_recommendations(current_setting(''test.cookbook'')::uuid,''[{"source":"site","url":"https://example.com/c","title":"C","image":"javascript:alert(1)"}]'')','23514');
select pg_temp.expect_error('select public.add_recommendations(current_setting(''test.cookbook'')::uuid,''{}'')','22023');
select pg_temp.expect_error('select public.list_recommendations(gen_random_uuid())','42501');
select pg_temp.expect_error('select public.add_recommendations(gen_random_uuid(),''[]'')','42501');
select pg_temp.check_true(public.claim_recommendation_refresh(current_setting('test.cookbook')::uuid,21600,72000,true) = '{"claimed":true,"youtube":true}', 'the first refresh is claimed with a YouTube search');
select pg_temp.check_true((public.claim_recommendation_refresh(current_setting('test.cookbook')::uuid,21600,72000,true)->>'claimed')::boolean = false, 'refreshes are rate limited');
reset role;
update public.recommendation_refreshes set refreshed_at = now() - interval '7 hours';
set role service_role;
select pg_temp.check_true(public.claim_recommendation_refresh(current_setting('test.cookbook')::uuid,21600,72000,true) = '{"claimed":true,"youtube":false}', 'YouTube is searched at most daily');
reset role;
-- Leave the shelf empty for later checks.
delete from public.recommendations; delete from public.recommendation_refreshes;
