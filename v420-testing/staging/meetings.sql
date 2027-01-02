-- Additive V4.2.0 meeting and attendance integration. Apply only to verified staging first.
begin;
alter table public.meetings add column v420_attendance jsonb;
create function vaw420_private.meeting_right(p_mid uuid,p_right text) returns boolean language sql stable security definer set search_path='' as $$
select coalesce(vaw410_private.can_manage_meeting(p_mid) and exists(select 1 from public.meetings m where m.id=p_mid and (public.is_admin() or (case when cardinality(m.v3_department_ids)>0 then not exists(select 1 from unnest(m.v3_department_ids) d where not vaw420_private.can_act(p_right,d)) else vaw420_private.can_act(p_right,null) end))),false)
$$;
create function vaw420_private.attendance_start(m public.meetings) returns timestamptz language sql stable set search_path='' as $$
select case when m.v420_attendance->>'mode'='fixed' then (m.v420_attendance->>'open_at')::timestamptz else m.planned_at-make_interval(mins=>coalesce((m.v420_attendance->>'before_minutes')::integer,1440)) end
$$;
create function vaw420_private.attendance_end(m public.meetings) returns timestamptz language sql stable set search_path='' as $$
select case m.v420_attendance->>'close_mode' when 'fixed' then (m.v420_attendance->>'close_at')::timestamptz when 'duration' then m.planned_at+make_interval(mins=>(m.v420_attendance->>'after_minutes')::integer) else 'infinity'::timestamptz end
$$;
create function vaw420_private.attendance_open(m public.meetings) returns boolean language sql stable set search_path='' as $$
select m.status='open' and m.closed_at is null and m.deleted_at is null and now()>=vaw420_private.attendance_start(m) and now()<=vaw420_private.attendance_end(m)
$$;
create function vaw420_private.attendance_set(p_mid uuid,p_cfg jsonb) returns void language plpgsql security definer set search_path='' as $$
declare m public.meetings%rowtype; cfg jsonb; mode text; ending text; lead integer; duration integer; opening timestamptz; closing timestamptz;begin
 if not vaw420_private.meeting_right(p_mid,'attendance_window') then raise exception 'Attendance window permission required';end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for update;
 if not found or m.status<>'open' or m.closed_at is not null or m.timer is not null or m.planned_at<=now() then raise exception 'Attendance setting is locked after meeting start';end if;
 if jsonb_typeof(p_cfg) is distinct from 'object' then raise exception 'Invalid configuration';end if;
 mode:=p_cfg->>'mode';ending:=p_cfg->>'close_mode';lead:=coalesce((p_cfg->>'before_minutes')::integer,1440);duration:=coalesce((p_cfg->>'after_minutes')::integer,90);
 if mode is null or mode not in ('fixed','relative') or ending is null or ending not in ('fixed','duration','conclusion') or lead not between 0 and 10080 or duration not between 0 and 10080 then raise exception 'Invalid attendance time setting';end if;
 cfg:=jsonb_build_object('mode',mode,'before_minutes',lead,'open_at',case when mode='fixed' then (p_cfg->>'open_at')::timestamptz else null end,'close_mode',ending,'after_minutes',duration,'close_at',case when ending='fixed' then (p_cfg->>'close_at')::timestamptz else null end);
 m.v420_attendance:=cfg;opening:=vaw420_private.attendance_start(m);closing:=vaw420_private.attendance_end(m);
 if opening is null or closing is null or not isfinite(opening) or opening>m.planned_at or closing<opening or (ending='fixed' and not isfinite(closing)) then raise exception 'Choose a valid opening and closing window';end if;
 update public.meetings set v420_attendance=cfg where id=p_mid;
 perform public.vaw3_event('attendance',p_mid,'Attendance window configured',cfg);
end$$;
create function public.vaw420_attendance_set(p_mid uuid,p_cfg jsonb) returns void language sql set search_path='' as $$select vaw420_private.attendance_set(p_mid,p_cfg)$$;
create function vaw420_private.edit_series(p_mid uuid,p_series text) returns void language plpgsql security definer set search_path='' as $$
begin
 if not vaw420_private.meeting_right(p_mid,'meeting_edit') then raise exception 'Meeting edit permission required';end if;
 if length(trim(coalesce(p_series,''))) not between 1 and 150 then raise exception 'Enter meeting series';end if;
 update public.meetings set v3_series=trim(p_series) where id=p_mid and status='open' and closed_at is null and timer is null and planned_at>now() and deleted_at is null;
 if not found then raise exception 'Meeting already started or unavailable';end if;
 perform public.vaw3_event('meeting',p_mid,'Meeting series edited',jsonb_build_object('series',p_series));
end$$;
create function public.vaw420_edit_series(p_mid uuid,p_series text) returns void language sql set search_path='' as $$select vaw420_private.edit_series(p_mid,p_series)$$;
revoke all on function vaw420_private.meeting_right(uuid,text),vaw420_private.attendance_start(public.meetings),vaw420_private.attendance_end(public.meetings),vaw420_private.attendance_open(public.meetings),vaw420_private.attendance_set(uuid,jsonb),vaw420_private.edit_series(uuid,text),public.vaw420_attendance_set(uuid,jsonb),public.vaw420_edit_series(uuid,text) from public,anon,authenticated;
grant execute on function vaw420_private.attendance_set(uuid,jsonb),vaw420_private.edit_series(uuid,text),public.vaw420_attendance_set(uuid,jsonb),public.vaw420_edit_series(uuid,text) to authenticated;
CREATE OR REPLACE FUNCTION public.vaw3_attendance(p_mid uuid, p_member uuid, p_status text, p_reason text, p_correction boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid:=public.vaw2_member_id(); m public.meetings%rowtype; t public.team_members%rowtype; prior text;
begin
 if actor is null or not public.vaw21_visible_meeting(p_mid) then raise exception 'Meeting attendance access denied'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for share;
 if not found then raise exception 'Meeting not found'; end if;
 if p_status not in ('present','absent','excused','pending') or p_status is null then raise exception 'Invalid attendance status'; end if;
 if p_correction then
  if not vaw410_private.can_manage_meeting(p_mid) or trim(coalesce(p_reason,''))='' or now()<vaw420_private.attendance_start(m) then raise exception 'Authorized correction requires reason during/after attendance window'; end if;
 else
  if actor<>p_member or p_status<>'present' or not vaw420_private.attendance_open(m) then raise exception 'Self check-in is outside the configured attendance window'; end if;
 end if;
 select * into t from public.team_members where id=p_member;
 if not found then raise exception 'Employee not found'; end if;
 select status into prior from public.meeting_attendance where meeting_id=p_mid and member_id=p_member for update;
 if not found then
  if m.v3_scoped or not p_correction then raise exception 'Not on the meeting roster'; end if;
  insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id) values(m.id,t.id,t.display_name,t.department_id);
  prior:='pending';
 end if;
 if not p_correction and prior<>'pending' and prior<>'present' then raise exception 'Attendance already recorded; ask meeting management to correct it'; end if;
 if p_status<>'present' and exists(select 1 from public.ratings where meeting_id=p_mid and member_auth_id=t.auth_id) then raise exception 'Attendee has already rated the meeting'; end if;
 if p_status=prior and not p_correction then return; end if;
 update public.meeting_attendance set status=p_status,marked_at=now(),marked_by=auth.uid() where meeting_id=p_mid and member_id=p_member;
 perform public.vaw3_event('attendance',p_mid,case when p_correction then 'Management correction' else 'Self check-in' end,jsonb_build_object('member_id',p_member,'previous',prior,'status',p_status,'reason',p_reason,'early',now()<m.planned_at));
end; $function$;
CREATE OR REPLACE FUNCTION vaw410_private.scoped_attendance(p_mid uuid, p_member uuid, p_status text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare prior text; m public.meetings%rowtype; aid uuid;
begin
 if not vaw410_private.meeting_allowed(p_mid,true) or p_status is null or p_status not in ('present','absent','excused','pending') then raise exception 'Meeting or attendance status not permitted';end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for share;
 if not found or not vaw420_private.attendance_open(m) then raise exception 'Attendance is outside the configured window';end if;
 select a.status,t.auth_id into prior,aid from public.meeting_attendance a join public.team_members t on t.id=a.member_id where a.meeting_id=p_mid and a.member_id=p_member for update of a;
 if not found then raise exception 'Member not on roster';end if;
 if p_status<>'present' and exists(select 1 from public.ratings r where r.meeting_id=p_mid and r.member_auth_id=aid) then raise exception 'Attendee already rated the meeting';end if;
 update public.meeting_attendance set status=p_status,marked_at=now(),marked_by=auth.uid() where meeting_id=p_mid and member_id=p_member;
 perform public.vaw3_event('attendance',p_mid,'Scoped facilitator attendance',jsonb_build_object('member_id',p_member,'previous',prior,'status',p_status,'reason','Scoped facilitator live attendance','early',now()<m.planned_at));
end$function$;
CREATE OR REPLACE FUNCTION vaw410_private.scoped_detail(p_mid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.meetings%rowtype; managing boolean; actor uuid:=vaw410_private.me();
begin
 if not public.vaw21_visible_meeting(p_mid) then raise exception 'Meeting unavailable';end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null;
 if not found then raise exception 'Meeting unavailable';end if;
 managing:=vaw410_private.can_manage_meeting(p_mid);
 return jsonb_build_object('id',m.id,'title',m.title,'planned_at',m.planned_at,'facilitator',m.facilitator,'status',m.status,'durations',m.durations,'warnings',m.warnings,'timer',m.timer,'summary',m.summary,'next_meeting',m.next_meeting,'closed_at',m.closed_at,'cancel_reason',m.vaw311_cancel_reason,'departments',m.v3_department_ids,'series',m.v3_series,'official_number',(select meeting_number from public.vaw310_meeting_numbers where meeting_id=p_mid),'can_manage',managing,'v420_attendance',m.v420_attendance,'can_edit_schedule',vaw420_private.meeting_right(p_mid,'meeting_edit'),'can_edit_attendance',vaw420_private.meeting_right(p_mid,'attendance_window'),
  'people',public.vaw310_people(p_mid),
  'ratings',coalesce((select jsonb_agg(jsonb_build_object('member_id',a.member_id,'name',a.member_name,'rating',r.rating,'comment',r.comment) order by a.member_name) from public.meeting_attendance a join public.team_members t on t.id=a.member_id left join public.ratings r on r.meeting_id=a.meeting_id and r.member_auth_id=t.auth_id where a.meeting_id=p_mid and (managing or a.member_id=actor)),'[]'),
  'items',coalesce((select jsonb_agg(jsonb_build_object('id',w.id,'kind',w.kind,'title',w.title,'department_id',w.department_id,'owner',w.owner_name,'owner_id',w.assigned_member_id,'due_date',w.due_date,'status',w.status,'priority',w.priority,'resolution',w.resolution,'selected',w.selected_meeting_id=p_mid,'updated_at',w.updated_at) order by case w.priority when 'high' then 0 when 'normal' then 1 else 2 end,w.created_at) from public.work_items w left join public.meetings o on o.id=w.origin_meeting_id where m.status='open' and m.closed_at is null and w.deleted_at is null and w.kind in ('issue','todo') and w.department_id=any(m.v3_department_ids) and (o.id is null or o.id=p_mid or o.v3_series=m.v3_series) and (managing or w.assigned_member_id=actor) and (w.status not in ('done','closed','solved') or w.origin_meeting_id=p_mid or w.selected_meeting_id=p_mid)),'[]'));
end$function$;
CREATE OR REPLACE FUNCTION public.vaw21_edit_meeting(p_mid uuid, p_title text, p_at timestamp with time zone, p_facilitator text, p_durations jsonb, p_warnings jsonb, p_summary text, p_next date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; i integer; d integer; w integer;
begin
 if not vaw420_private.meeting_right(p_mid,'meeting_edit') then raise exception 'Meeting management only'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for update;
 if not found then raise exception 'Meeting not found'; end if;
 if p_title is null or trim(p_title)='' or length(p_title)>250 or p_at is null then raise exception 'Title and meeting time required'; end if;
 if jsonb_typeof(p_durations) is distinct from 'array' or jsonb_array_length(p_durations)<>7 or jsonb_typeof(p_warnings) is distinct from 'array' or jsonb_array_length(p_warnings)<>7 then raise exception 'Seven durations and warnings required'; end if;
 for i in 0..6 loop
  d=(p_durations->>i)::integer; w=(p_warnings->>i)::integer;
  if d is null or w is null or d not between 1 and 180 or w<0 or w>d then raise exception 'Warning must be between zero and segment duration'; end if;
 end loop;
 if (m.timer is not null or m.status='closed' or exists(select 1 from public.meeting_attendance where meeting_id=m.id and status<>'pending') or exists(select 1 from public.ratings where meeting_id=m.id)) and (p_at is distinct from m.planned_at or p_durations is distinct from m.durations) then raise exception 'Date, time and durations lock once attendance or timer activity begins'; end if;
 update public.meetings set title=trim(p_title),planned_at=p_at,facilitator=coalesce(p_facilitator,''),durations=p_durations,warnings=p_warnings,summary=coalesce(p_summary,''),next_meeting=p_next where id=m.id;
 if p_at is distinct from m.planned_at then update public.vaw21_outbox set status='skipped',last_error='Meeting rescheduled; queue invitations again',updated_at=now() where meeting_id=m.id and status='queued'; end if;
 perform public.vaw21_log('Meeting',m.id,m.id,'Details edited',jsonb_build_object('old_title',m.title,'title',p_title,'old_time',m.planned_at,'time',p_at),null);
end; $function$;
CREATE OR REPLACE FUNCTION public.vaw3_edit_roster(p_mid uuid, p_members uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; selected uuid[];
begin
 if not vaw420_private.meeting_right(p_mid,'meeting_edit') then raise exception 'Meeting management only'; end if;
 perform pg_advisory_xact_lock(300032);
 select * into m from public.meetings where id=p_mid and status='open' and deleted_at is null for update;
 if not found or not m.v3_scoped or m.planned_at<=now() or m.timer is not null or exists(select 1 from public.meeting_attendance where meeting_id=p_mid and status<>'pending') then raise exception 'Roster locked after check-in or meeting start'; end if;
 select array_agg(distinct x) into selected from unnest(coalesce(p_members,'{}')||array[m.v3_facilitator_id]) x;
 if exists(select 1 from unnest(selected) x where not exists(select 1 from public.team_members t where t.id=x and t.active and vaw410_private.member_level10(t.id) and (public.vaw21_can_conduct() or x=m.v3_facilitator_id or t.department_id=any(m.v3_department_ids)))) then raise exception 'Select active core staff'; end if;
 perform public.vaw3_check_conflict(p_mid,m.planned_at,public.vaw3_duration_minutes(m.durations),selected);
 -- Protect any entered scorecard data: do not remove an assigned KPI after results have been entered.
 if exists(select 1 from public.scorecards where meeting_id=p_mid and owner_member_id is not null and not(owner_member_id=any(selected)) and (actual is not null or notes<>'')) then raise exception 'Roster change would remove a scored KPI; retain the attendee'; end if;
 delete from public.scorecards where meeting_id=p_mid and owner_member_id is not null and not(owner_member_id=any(selected)) and actual is null and notes='';
 delete from public.meeting_attendance where meeting_id=p_mid and not(member_id=any(selected)) and status='pending';
 insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id) select p_mid,id,display_name,department_id from public.team_members where id=any(selected) on conflict do nothing;
 insert into public.scorecards(meeting_id,department_id,template_id,name,unit,target,direction,owner_member_id)
 select p_mid,department_id,id,name,unit,target,direction,owner_member_id from public.kpi_templates where active and department_id=any(m.v3_department_ids) and (owner_member_id is null or owner_member_id=any(selected)) on conflict(meeting_id,template_id) do nothing;
 update public.vaw21_outbox set status='skipped',last_error='Roster changed',updated_at=now() where meeting_id=p_mid and status='queued' and not(member_id=any(selected));
 perform public.vaw3_event('meeting',p_mid,'Roster edited',jsonb_build_object('invitees',cardinality(selected)));
end; $function$;
CREATE OR REPLACE FUNCTION vaw410_private.diary_create(p_owner uuid, p_title text, p_instructions text, p_start date, p_end date, p_time time without time zone, p_unit text, p_step integer, p_weekdays integer[], p_remarks boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d uuid; new_id uuid;
begin
 if not vaw410_private.has_menu('diary') then raise exception 'Diary access required';end if;
 select t.department_id into d from public.team_members t where t.id=p_owner and t.active and coalesce((select 'diary'=any(a.modules) from vaw410_private.access a where a.member_id=t.id),true);
 if not found or not(vaw410_private.diary_visible(p_owner,d,null)) or (p_owner<>vaw410_private.me() and not vaw420_private.can_act('diary_manage',d)) then raise exception 'Assignee outside your permitted departments';end if;
 if p_start is null or p_start<vaw410_private.today() or p_start>vaw410_private.today()+730 or (p_end is not null and p_end<p_start) then raise exception 'Choose valid start/end dates, starting today or later';end if;
 insert into vaw410_private.diary(owner_id,department_id,created_by,title,instructions,start_date,end_date,due_time,unit,step,weekdays,require_remarks)
 values(p_owner,d,vaw410_private.me(),trim(p_title),coalesce(p_instructions,''),p_start,p_end,coalesce(p_time,'10:00'),p_unit,p_step,coalesce(p_weekdays,'{}'),coalesce(p_remarks,false)) returning id into new_id;
 return new_id;
end$function$;
CREATE OR REPLACE FUNCTION vaw410_private.scoped_item(p_mid uuid, p_id uuid, p_kind text, p_department uuid, p_title text, p_owner uuid, p_due date, p_priority text, p_status text, p_resolution text, p_expected timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.meetings%rowtype; w public.work_items%rowtype; result uuid;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Meeting management only';end if;
 select * into m from public.meetings where id=p_mid and status='open' and closed_at is null and deleted_at is null for share;
 if not found then raise exception 'Open live meeting required';end if;
 if p_kind not in ('todo','issue') or p_department is null or not (p_department=any(m.v3_department_ids)) or not vaw410_private.facilitates('level10',p_department) then raise exception 'Permitted department required';end if;
 if p_kind='todo' and not vaw420_private.can_act('todo_manage',p_department) then raise exception 'To-do management right required';end if;
 if length(trim(coalesce(p_title,''))) not between 1 and 250 or p_priority not in ('normal','high','medium') or length(coalesce(p_resolution,''))>8000 then raise exception 'Invalid work item';end if;
 if (p_kind='todo' and p_status not in ('open','done')) or (p_kind='issue' and p_status not in ('open','discuss','closed')) or p_status is null then raise exception 'Invalid work status';end if;
 if p_owner is null or not exists(select 1 from public.meeting_attendance a join public.team_members t on t.id=a.member_id where a.meeting_id=p_mid and a.member_id=p_owner and t.active and (t.department_id=p_department or t.role='admin')) then raise exception 'Select an active attendee in this department';end if;
 if p_id is null then
  insert into public.work_items(kind,department_id,title,owner_name,assigned_member_id,due_date,status,progress,priority,resolution,origin_meeting_id,selected_meeting_id)
  values(p_kind,p_department,trim(p_title),'',p_owner,p_due,p_status,case when p_status='done' then 100 else 0 end,p_priority,coalesce(p_resolution,''),p_mid,case when p_kind='issue' then p_mid else null end) returning id into result;
 else
  select * into w from public.work_items where id=p_id and deleted_at is null and kind=p_kind and department_id=p_department for update;
  if not found or w.updated_at is distinct from p_expected or (w.origin_meeting_id is not null and not exists(select 1 from public.meetings o where o.id=w.origin_meeting_id and (o.id=p_mid or o.v3_series=m.v3_series))) then raise exception 'Work item unavailable or changed; reload';end if;
  -- Do not allow reassignment of historic work; only update permitted current status and IDS selection.
  if w.assigned_member_id is distinct from p_owner or w.title is distinct from trim(p_title) or w.due_date is distinct from p_due or w.priority is distinct from p_priority then raise exception 'Existing item identity and commitment unchanged; use existing work management';end if;
  update public.work_items set status=p_status,progress=case when p_status='done' then 100 when p_kind='todo' then 0 else progress end,resolution=coalesce(p_resolution,''),selected_meeting_id=case when p_kind='issue' then p_mid else selected_meeting_id end where id=w.id returning id into result;
 end if;
 return result;
end$function$;
commit;
