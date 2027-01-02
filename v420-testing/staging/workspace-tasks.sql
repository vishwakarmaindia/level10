begin;
create function vaw420_private.workspace_tasks(p_member uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare dep uuid;begin
 select department_id into dep from public.team_members where id=p_member and active;
 if not found or not vaw410_private.has_menu('tasks') or not (p_member=vaw410_private.me() or vaw420_private.can_act('task_manage',dep)) then raise exception 'Task workspace not permitted';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',id,'title',title,'description',description,'due_at',due_at,'priority',priority,'status',status,'updated_at',updated_at) order by due_at) from public.vaw3_tasks where owner_id=p_member and deleted_at is null),'[]');
end$$;
create function vaw420_private.workspace_task_edit(p_id uuid,p_title text,p_description text,p_due timestamptz,p_priority text,p_expected timestamptz) returns void language plpgsql security definer set search_path='' as $$
declare t public.vaw3_tasks%rowtype; dep uuid;begin
 select * into t from public.vaw3_tasks where id=p_id and deleted_at is null for update;
 if not found then raise exception 'Task unavailable';end if;
 select department_id into dep from public.team_members where id=t.owner_id and active;
 if not found or not vaw420_private.can_act('task_manage',dep) then raise exception 'Task editing right not granted';end if;
 if t.status in ('completed','cancelled') or t.updated_at is distinct from p_expected then raise exception 'Task closed or changed; reload';end if;
 if length(trim(coalesce(p_title,''))) not between 1 and 250 or length(coalesce(p_description,''))>8000 or p_due is null or p_priority not in ('low','normal','high','urgent') then raise exception 'Check task details';end if;
 update public.vaw3_tasks set title=trim(p_title),description=coalesce(p_description,''),due_at=p_due,priority=p_priority,updated_at=clock_timestamp() where id=p_id;
 perform public.vaw3_event('task',p_id,'Delegated task details corrected','{}');
end$$;
create function public.vaw420_workspace_tasks(p_member uuid) returns jsonb language sql stable set search_path='' as $$select vaw420_private.workspace_tasks(p_member)$$;
create function public.vaw420_workspace_task_edit(p_id uuid,p_title text,p_description text,p_due timestamptz,p_priority text,p_expected timestamptz) returns void language sql set search_path='' as $$select vaw420_private.workspace_task_edit(p_id,p_title,p_description,p_due,p_priority,p_expected)$$;
revoke all on function vaw420_private.workspace_tasks(uuid),vaw420_private.workspace_task_edit(uuid,text,text,timestamptz,text,timestamptz),public.vaw420_workspace_tasks(uuid),public.vaw420_workspace_task_edit(uuid,text,text,timestamptz,text,timestamptz) from public,anon,authenticated;
grant execute on function vaw420_private.workspace_tasks(uuid),vaw420_private.workspace_task_edit(uuid,text,text,timestamptz,text,timestamptz),public.vaw420_workspace_tasks(uuid),public.vaw420_workspace_task_edit(uuid,text,text,timestamptz,text,timestamptz) to authenticated;
commit;
