-- Staging only. Database rehearsal: no external transport, all changes rolled back.
begin;
do $$ begin if to_regclass('cron.job') is not null then raise exception 'Refusing reminder rehearsal on a scheduler-enabled database';end if;end $$;
insert into public.meetings(id,title,planned_at,status,closed_at,v3_scoped,v3_series,v3_department_ids,v3_facilitator_id) values
 ('42000000-0000-0000-0000-000000000101','V420 synthetic previous reminder meeting',now()-interval '7 days','closed',now()-interval '7 days',true,'V420 reminder rehearsal',array['10000000-0000-0000-0000-000000000001'::uuid],'20000000-0000-0000-0000-000000000001'),
 ('42000000-0000-0000-0000-000000000102','V420 synthetic upcoming reminder meeting',now()+interval '30 minutes','open',null,true,'V420 reminder rehearsal',array['10000000-0000-0000-0000-000000000001'::uuid],'20000000-0000-0000-0000-000000000001');
insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id)
select '42000000-0000-0000-0000-000000000101',id,display_name,department_id from public.team_members where id='20000000-0000-0000-0000-000000000002';
insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id)
select '42000000-0000-0000-0000-000000000102',id,display_name,department_id from public.team_members where id in ('20000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000003');
select set_config('request.jwt.claims',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000001'),true);
set local role authenticated;
select public.vaw410_save_member('20000000-0000-0000-0000-000000000002','Synthetic reminder member','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','level10'],array[]::text[],false,array[]::uuid[]);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000003','Synthetic new reminder member','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','level10'],array[]::text[],false,array[]::uuid[]);
reset role;
insert into public.vaw3_meeting_email_overrides(meeting_id,enabled,offsets_minutes) values('42000000-0000-0000-0000-000000000102',true,array[60]) on conflict(meeting_id) do update set enabled=true,offsets_minutes=array[60];
do $$ declare c int; begin
 select count(*) into c from public.vaw3_due_meeting_email_jobs(now()-interval '2 hours') where meeting_id='42000000-0000-0000-0000-000000000102';if c<>0 then raise exception 'Early reminder generated';end if;
 select count(*) into c from public.vaw3_due_meeting_email_jobs(now()) where meeting_id='42000000-0000-0000-0000-000000000102';if c<>2 then raise exception 'Expected two invited member reminder jobs, got %',c;end if;
 perform public.vaw3_queue_meeting_email_reminders();perform public.vaw3_queue_meeting_email_reminders();
 select count(*) into c from public.vaw21_outbox where meeting_id='42000000-0000-0000-0000-000000000102' and kind='meeting-reminder' and channel='email';if c<>2 then raise exception 'Duplicate or missing queued reminder';end if;
 if not exists(select 1 from public.vaw21_outbox where meeting_id='42000000-0000-0000-0000-000000000102' and member_id='20000000-0000-0000-0000-000000000002' and body like '%YOUR LAST MEETING TO-DO COMMITMENTS%' and body like '%YOUR BUSINESS ROCK POSITION%') then raise exception 'Prior member recap missing';end if;
 if not exists(select 1 from public.vaw21_outbox where meeting_id='42000000-0000-0000-0000-000000000102' and member_id='20000000-0000-0000-0000-000000000003' and body like '%Welcome to your first meeting%' and body not like '%YOUR LAST MEETING TO-DO COMMITMENTS%') then raise exception 'New member recap incorrect';end if;
end $$;
rollback;
select 'PASS: scheduled lead time, invited-only reminders, duplicate protection, returning member recap and first-time member welcome; no messages sent.' as result;
