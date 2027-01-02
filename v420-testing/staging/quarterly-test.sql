-- Rollback-only test, synthetic staging data. Never execute on production.
begin;
-- Test actors are existing synthetic staging accounts.
select set_config('vaw.test_ceo',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000001'),true);
select set_config('vaw.test_staff',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000002'),true);
select set_config('vaw.test_member',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000003'),true);
select set_config('vaw.test_outside',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000007'),true);
-- Fixture-only historical data, inserted as database owner before testing authenticated operations.
insert into public.meetings(id,title,planned_at,status,closed_at,v3_scoped,v3_department_ids,v3_facilitator_id) values
 ('42000000-0000-0000-0000-000000000001','V420 synthetic prior quarter',(vaw410_private.qstart(vaw410_private.today())-10)::timestamp at time zone 'Asia/Kolkata','closed',now()-interval '25 days',true,array['10000000-0000-0000-0000-000000000001'::uuid],'20000000-0000-0000-0000-000000000001'),
 ('42000000-0000-0000-0000-000000000002','V420 synthetic next meeting',now()+interval '2 minutes','open',null,true,array['10000000-0000-0000-0000-000000000001'::uuid],'20000000-0000-0000-0000-000000000001'),
 ('42000000-0000-0000-0000-000000000003','V420 synthetic later meeting',now()+interval '2 days','open',null,true,array['10000000-0000-0000-0000-000000000001'::uuid],'20000000-0000-0000-0000-000000000001');
insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id)
select m.id,t.id,t.display_name,t.department_id from public.meetings m cross join public.team_members t where m.id in ('42000000-0000-0000-0000-000000000001','42000000-0000-0000-0000-000000000002','42000000-0000-0000-0000-000000000003') and t.id in ('20000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000003');
insert into public.report_updates(meeting_id,department_id) values('42000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001'),('42000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001');
alter table public.scorecards disable trigger vaw420_score_insert;
insert into public.scorecards(id,meeting_id,department_id,owner_member_id,name,unit,target,actual,direction,notes) values
 ('42000000-0000-0000-0000-000000000011','42000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003','Synthetic old dealer calls','calls',12,10,'gte','Historical result'),
 ('42000000-0000-0000-0000-000000000012','42000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003','Synthetic old enquiries','count',6,8,'gte','Historical result');
alter table public.scorecards enable trigger vaw420_score_insert;
select set_config('vaw.history_hash',(select md5(string_agg(to_jsonb(s)::text,'|' order by id)) from public.scorecards s where id in ('42000000-0000-0000-0000-000000000011','42000000-0000-0000-0000-000000000012')),true);
set local role authenticated;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo'),true);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000002','Synthetic test facilitator','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','level10','org','diary'],array['core','level10','org','diary'],false,array['10000000-0000-0000-0000-000000000001'::uuid]);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000003','Synthetic test employee','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','level10','org'],array[]::text[],false,array[]::uuid[]);
select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['kpi_manage','kpi_carry','kpi_entry']);
select set_config('request.jwt.claims',current_setting('vaw.test_staff'),true);
do $test$ declare ids jsonb; def uuid; listing jsonb; row1 jsonb; row2 jsonb; q date:=date_trunc('quarter',now() at time zone 'Asia/Kolkata')::date;
begin
 ids:=public.vaw420_kpi_carry('[{"id":"42000000-0000-0000-0000-000000000011","kind":"score","target":15},{"id":"42000000-0000-0000-0000-000000000012","kind":"score","target":9}]',q);
 if jsonb_array_length(ids)<>2 then raise exception 'Multi carry failed';end if;
 perform set_config('vaw.copy1',ids->>0,true);
 listing:=public.vaw420_kpi_list();
 if not exists(select 1 from jsonb_array_elements(listing->'definitions') x where x->>'id'=ids->>0 and (x->>'target')::numeric=15) or not exists(select 1 from jsonb_array_elements(listing->'history') x where x->>'id'='42000000-0000-0000-0000-000000000011' and (x->>'target')::numeric=12 and (x->>'actual')::numeric=10) then raise exception 'Copied target or history mismatch';end if;
 begin perform public.vaw420_kpi_carry('[{"id":"42000000-0000-0000-0000-000000000011","kind":"score","target":16}]',q);raise exception 'duplicate accepted';exception when others then if SQLERRM<>'KPI already in destination quarter' then raise;end if;end;
 def:=public.vaw420_kpi_save(null,'20000000-0000-0000-0000-000000000003',q,'Synthetic new KPI','count',20,'gte');
 begin perform public.vaw420_kpi_save(null,'20000000-0000-0000-0000-000000000007',q,'Scope attack','count',20,'gte');raise exception 'cross-dept write accepted';exception when others then if SQLERRM<>'KPI management right or quarter invalid' then raise;end if;end;
 begin perform public.vaw420_kpi_delete((ids->>0)::uuid);raise exception 'facilitator delete accepted';exception when others then if SQLERRM<>'Only CEO/Admin may delete KPI' then raise;end if;end;
 listing:=public.vaw420_kpi_list();
 select x into row1 from jsonb_array_elements(listing->'upcoming') x where x->>'template_id'=ids->>0;
 if row1 is null or row1->>'meeting_id'<>'42000000-0000-0000-0000-000000000002' then raise exception 'Next meeting not listed';end if;
 perform public.vaw420_kpi_actuals(jsonb_build_array(jsonb_build_object('id',row1->>'id','expected',row1->>'updated_at','actual',17,'notes','Synthetic completed entry')));
 perform set_config('vaw.entered',row1->>'id',true);
end $test$;
reset role;
do $test$ declare later uuid; stamp timestamptz;begin
 select id,updated_at into later,stamp from public.scorecards where meeting_id='42000000-0000-0000-0000-000000000003' and template_id=current_setting('vaw.copy1')::uuid;
 if later is null then raise exception 'Later snapshot missing';end if;
 perform set_config('vaw.later',later::text,true);perform set_config('vaw.laterstamp',stamp::text,true);
end $test$;
set local role authenticated;
select set_config('request.jwt.claims',current_setting('vaw.test_member'),true);
do $test$ declare q date:=date_trunc('quarter',now() at time zone 'Asia/Kolkata')::date; begin
 perform public.vaw420_kpi_save(null,'20000000-0000-0000-0000-000000000003',q,'Synthetic member self KPI','count',2,'gte');
 begin perform public.vaw420_kpi_actuals(jsonb_build_array(jsonb_build_object('id',current_setting('vaw.later'),'expected',current_setting('vaw.laterstamp'),'actual',99,'notes','invalid later')));raise exception 'later entry accepted';exception when others then if SQLERRM<>'Upcoming scorecard permission or version changed' then raise;end if;end;
 begin perform public.vaw420_kpi_delete(current_setting('vaw.copy1')::uuid);raise exception 'member deletion accepted';exception when others then if SQLERRM<>'Only CEO/Admin may delete KPI' then raise;end if;end;
end $test$;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo'),true);
select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['kpi_entry']);
select set_config('request.jwt.claims',current_setting('vaw.test_staff'),true);
do $test$ declare q date:=date_trunc('quarter',now() at time zone 'Asia/Kolkata')::date;begin
 begin perform public.vaw420_kpi_save(null,'20000000-0000-0000-0000-000000000003',q,'Revoked right','count',1,'gte');raise exception 'revocation bypass';exception when others then if SQLERRM<>'KPI management right or quarter invalid' then raise;end if;end;
end $test$;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo'),true);
select public.vaw420_kpi_delete(current_setting('vaw.copy1')::uuid);
reset role;
do $test$ begin
 if not exists(select 1 from public.scorecards where id=current_setting('vaw.entered')::uuid and actual=17 and target=15) then raise exception 'Recorded score deleted or changed';end if;
 if exists(select 1 from public.scorecards where id=current_setting('vaw.later')::uuid) then raise exception 'Blank future score not removed';end if;
 if (select md5(string_agg(to_jsonb(s)::text,'|' order by id)) from public.scorecards s where id in ('42000000-0000-0000-0000-000000000011','42000000-0000-0000-0000-000000000012'))<>current_setting('vaw.history_hash') then raise exception 'Historical records changed';end if;
end $test$;
rollback;
select 'PASS: historical freeze, multiple carry-forward revised targets, duplicate prevention, upcoming-only actuals, self-service, scoped facilitator rights, revocation, CEO-only retirement and retained recorded results. All fixtures rolled back.' as result;
