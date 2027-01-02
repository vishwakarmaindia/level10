begin;
select set_config('vaw.test_ceo_claim',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000001'),true);
select set_config('vaw.test_staff_claim',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000002'),true);
set local role authenticated;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo_claim'),true);
do $test$ begin
 if not public.is_admin() then raise exception 'CEO fixture not authorised'; end if;
 perform public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['meeting_edit','diary_manage']);
 if (public.vaw420_rights_get('20000000-0000-0000-0000-000000000002')->'rights')<> '["meeting_edit","diary_manage"]'::jsonb then raise exception 'save failed';end if;
 begin perform public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['kpi_manage']); raise exception 'unexpected invalid right accepted'; exception when others then if SQLERRM<>'Select only valid rights within assigned facilitator modules' then raise;end if;end;
end $test$;
select set_config('request.jwt.claims',current_setting('vaw.test_staff_claim'),true);
do $test$ begin
 if not public.vaw420_can_act('meeting_edit','10000000-0000-0000-0000-000000000001') then raise exception 'allowed meeting denied';end if;
 if public.vaw420_can_act('meeting_edit','10000000-0000-0000-0000-000000000002') or public.vaw420_can_act('attendance_window','10000000-0000-0000-0000-000000000001') or public.vaw420_can_act('kpi_manage','10000000-0000-0000-0000-000000000001') then raise exception 'unauthorised right allowed'; end if;
 begin perform public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['attendance_window']);raise exception 'self escalation accepted';exception when others then if SQLERRM<>'Only CEO/Admin may assign facilitator rights' then raise;end if;end;
 begin perform public.vaw420_rights_get('20000000-0000-0000-0000-000000000003');raise exception 'other rights visible';exception when others then if SQLERRM<>'Permission denied' then raise;end if;end;
end $test$;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo_claim'),true);
select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002','{}');
select set_config('request.jwt.claims',current_setting('vaw.test_staff_claim'),true);
do $test$ begin if public.vaw420_can_act('meeting_edit','10000000-0000-0000-0000-000000000001') then raise exception 'revocation failed';end if;end $test$;
reset role;
do $test$ begin if has_function_privilege('anon','public.vaw420_rights_save(uuid,text[])','execute') or has_table_privilege('authenticated','vaw420_private.facilitator_rights','update') then raise exception 'bypass grant';end if;end $test$;
rollback;
select 'PASS: CEO assignment, same-department grant, cross-department denial, unselected right denial, self-escalation denial, invalid menu denial, privacy, revocation, no direct-table bypass; rolled back' as result;