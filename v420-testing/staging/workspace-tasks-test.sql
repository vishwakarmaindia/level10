begin;
select set_config('vaw.ceo',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000001'),true);
select set_config('vaw.fac',(select jsonb_build_object('sub',auth_id,'email',email,'role','authenticated')::text from public.team_members where id='20000000-0000-0000-0000-000000000002'),true);
set local role authenticated;select set_config('request.jwt.claims',current_setting('vaw.ceo'),true);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000002','Synthetic task facilitator','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['tasks'],array['tasks'],false,array['10000000-0000-0000-0000-000000000001'::uuid]);
select public.vaw410_save_member('20000000-0000-0000-0000-000000000003','Synthetic task employee','ignored@example.invalid','10000000-0000-0000-0000-000000000001',true,array['tasks'],array[]::text[],false,array[]::uuid[]);
select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array['task_manage']);
select set_config('vaw.task',public.vaw3_task_create('Synthetic task','Synthetic description','20000000-0000-0000-0000-000000000003',now()+interval '2 days','normal',true,'none')::text,true);
select set_config('request.jwt.claims',current_setting('vaw.fac'),true);
do $$declare t jsonb;begin
 select x into t from jsonb_array_elements(public.vaw420_workspace_tasks('20000000-0000-0000-0000-000000000003')) x where x->>'id'=current_setting('vaw.task');
 if t is null then raise exception 'Task not visible';end if;
 perform public.vaw420_workspace_task_edit((t->>'id')::uuid,'Synthetic corrected title','Corrected',now()+interval '3 days','high',(t->>'updated_at')::timestamptz);
 begin perform public.vaw420_workspace_tasks('20000000-0000-0000-0000-000000000007');raise exception 'Cross department access';exception when others then if sqlerrm<>'Task workspace not permitted' then raise;end if;end;
end$$;
select set_config('request.jwt.claims',current_setting('vaw.ceo'),true);select public.vaw420_rights_save('20000000-0000-0000-0000-000000000002',array[]::text[]);
select set_config('request.jwt.claims',current_setting('vaw.fac'),true);
do $$begin begin perform public.vaw420_workspace_tasks('20000000-0000-0000-0000-000000000003');raise exception 'Revocation bypass';exception when others then if sqlerrm<>'Task workspace not permitted' then raise;end if;end;end$$;
rollback;select 'PASS: scoped task visibility, edit, cross-department block and revocation' result;