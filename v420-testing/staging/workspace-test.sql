begin;
select set_config('vaw.test_ceo',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000001'),true);
select set_config('vaw.test_staff',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000002'),true);
set local role authenticated;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo'),true);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000002','Synthetic workspace facilitator','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','org','diary'],array['core','org','diary'],false,array['10000000-0000-0000-0000-000000000001'::uuid]);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000003','Synthetic workspace employee','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['core','org','diary'],array[]::text[],false,array[]::uuid[]);
select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['rock_manage','profile_edit','diary_manage']);
select set_config('request.jwt.claims',current_setting('vaw.test_staff'),true);
do $$declare r uuid; q date:=date_trunc('quarter',now() at time zone 'Asia/Kolkata')::date;begin
 perform public.vaw420_workspace_profile_save('20000000-0000-0000-0000-000000000003','Synthetic designation','Synthetic duties');
 r:=public.vaw410_save_rock(null,q,'20000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','Synthetic delegated rock','professional',q,1,'[{"week":1,"action":"Synthetic action","done":false}]','', 'ontrack',null,null,null);
 if r is null then raise exception 'Rock creation failed';end if;
 perform public.vaw410_diary_create('20000000-0000-0000-0000-000000000003','Synthetic diary','', (now() at time zone 'Asia/Kolkata')::date,null,'10:00','day',1,'{}',false);
 begin perform public.vaw420_workspace_profile_save('20000000-0000-0000-0000-000000000007','Outside department','Invalid');raise exception 'Cross-scope write accepted';exception when others then if sqlerrm<>'Profile editing right not granted' then raise;end if;end;
end$$;
select set_config('request.jwt.claims',current_setting('vaw.test_ceo'),true);
select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array[]::text[]);
select set_config('request.jwt.claims',current_setting('vaw.test_staff'),true);
do $$begin
begin perform public.vaw420_workspace_profile_save('20000000-0000-0000-0000-000000000003','Denied change','');raise exception 'Revocation bypass';exception when others then if sqlerrm<>'Profile editing right not granted' then raise;end if;end;
begin perform public.vaw410_diary_create('20000000-0000-0000-0000-000000000003','Denied diary','',(now() at time zone 'Asia/Kolkata')::date,null,'10:00','day',1,'{}',false);raise exception 'Revocation bypass';exception when others then if sqlerrm<>'Assignee outside your permitted departments' then raise;end if;end;
end$$;
rollback;select 'PASS: delegated profile, business Rock, and Diary creation with department scope and permission revocation; rollback only' result;