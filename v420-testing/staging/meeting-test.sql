begin;
select set_config('vaw.test_ceo',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000001'),true);
select set_config('vaw.test_member',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000003'),true);
select set_config('vaw.test_staff',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000002'),true);
insert into public.meetings(id,title,planned_at,status,v3_scoped,v3_department_ids,v3_facilitator_id) values ('42000000-0000-0000-0000-000000000201','Synthetic attendance test',now()+interval '30 minutes','open',true,array['10000000-0000-0000-0000-000000000001'::uuid],'20000000-0000-0000-0000-000000000001');
insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id) select '42000000-0000-0000-0000-000000000201',id,display_name,department_id from public.team_members where id in ('20000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000003');
set local role authenticated;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo'),true);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000003','Synthetic employee','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','level10'],array[]::text[],false,array[]::uuid[]);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000002','Synthetic facilitator','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','level10'],array['level10'],false,array['10000000-0000-0000-0000-000000000001'::uuid]);
select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['meeting_edit']);
select public.vaw420_attendance_set('42000000-0000-0000-0000-000000000201','{"mode":"relative","before_minutes":10,"close_mode":"conclusion"}');
select set_config('request.jwt.claims',current_setting('vaw.test_staff'),true);
do $$begin
begin perform public.vaw420_attendance_set('42000000-0000-0000-0000-000000000201','{"mode":"relative","before_minutes":60,"close_mode":"conclusion"}');raise exception 'Unexpected permission';exception when others then if sqlerrm<>'Attendance window permission required' then raise;end if;end;
perform public.vaw420_edit_series('42000000-0000-0000-0000-000000000201','Synthetic changed series');
end$$;
select set_config('request.jwt.claims',current_setting('vaw.test_member'),true);
do $$begin
begin perform public.vaw3_attendance('42000000-0000-0000-0000-000000000201','20000000-0000-0000-0000-000000000003','present',null,false);raise exception 'Early checkin unexpectedly permitted';exception when others then if sqlerrm<>'Self check-in is outside the configured attendance window' then raise;end if;end;
end$$;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo'),true);
select public.vaw420_attendance_set('42000000-0000-0000-0000-000000000201','{"mode":"relative","before_minutes":60,"close_mode":"conclusion"}');
select set_config('request.jwt.claims',current_setting('vaw.test_member'),true);
select public.vaw3_attendance('42000000-0000-0000-0000-000000000201','20000000-0000-0000-0000-000000000003','present',null,false);
reset role;
do $$begin if not exists(select 1 from public.meeting_attendance where meeting_id='42000000-0000-0000-0000-000000000201' and member_id='20000000-0000-0000-0000-000000000003' and status='present') then raise exception 'Attendance not saved';end if;if not exists(select 1 from public.meetings where id='42000000-0000-0000-0000-000000000201' and v3_series='Synthetic changed series') then raise exception 'Series not saved';end if;end$$;
rollback;select 'PASS: custom attendance time, early block, self check-in, facilitator scoped meeting edit and denied attendance setting; fixtures rolled back' result;