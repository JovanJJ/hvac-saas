-- Track the office's record of sending and accepting a quote.
alter table public.follow_ups
 add column quote_sent_at timestamptz,
 add column quote_accepted_at timestamptz,
 add constraint follow_up_quote_progress check (
  (quote_sent_at is null or kind='quote') and
  (quote_accepted_at is null or (quote_sent_at is not null and quote_accepted_at>=quote_sent_at))
 );

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public,hvac_private to hvac_identity_executor;
set local role hvac_identity_executor;

create or replace function public.follow_up_list(p_organization_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform hvac_private.require_verified_actor();
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then raise exception 'action_denied' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'id',f.id,'version',f.version,'kind',f.kind,'state',f.state,'ownerId',f.owner_id,'owner',coalesce(st.email,f.owner_label,''),
  'dueDate',f.due_date,'customerAction',f.customer_action,'completedAt',f.completed_at,'completedBy',f.completed_by_label,'completionNote',f.completion_note,
  'quoteSentAt',f.quote_sent_at,'quoteAcceptedAt',f.quote_accepted_at,'quoteAcceptanceNote',(select e.after_value->>'quote_acceptance_note' from hvac_private.follow_up_events e
   where e.organization_id=f.organization_id and e.action_id=f.id and e.kind='quote_accepted' limit 1),
  'returnVisitId',f.return_visit_id,'returnStart',rv.scheduled_at,'returnEnd',rv.ends_at,
  'visitId',v.id,'itemId',i.id,'systemId',i.system_id,'code',sys.code,'room',sys.room,'site',s.name,'customer',c.name,'timeZone',s.time_zone,
  'finding',i.finding,'work',i.work,'noAccessReason',i.no_access_reason,'outcome',i.outcome,'sourceStart',v.scheduled_at
 ) order by f.state desc,f.due_date,f.id)
 from public.follow_ups f join public.visit_items i on i.organization_id=f.organization_id and i.id=f.item_id
 join public.visits v on v.organization_id=i.organization_id and v.id=i.visit_id
 join public.systems sys on sys.organization_id=i.organization_id and sys.id=i.system_id
 join public.sites s on s.organization_id=v.organization_id and s.id=v.site_id
 join public.customers c on c.organization_id=s.organization_id and c.id=s.customer_id
 left join lateral hvac_private.visit_staff(p_organization_id,v.id) st on st.id=f.owner_id
 left join public.visits rv on rv.organization_id=f.organization_id and rv.id=f.return_visit_id
 where f.organization_id=p_organization_id and v.status in ('submitted','issued')),'[]'::jsonb);
end $$;

create or replace function public.follow_up_command(p_organization_id uuid,p_action_id uuid,p_operation_id uuid,p_version integer,p_kind text,p_data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor();f public.follow_ups;v public.visits;i public.visit_items;
 previous hvac_private.follow_up_receipts;booking hvac_private.follow_up_bookings;before_value jsonb;after_value jsonb;
 payload jsonb:=jsonb_build_object('action',p_action_id,'version',p_version,'kind',p_kind,'data',p_data);result uuid;member_label text;owner uuid;booking_data jsonb;
begin
 perform 1 from public.organizations where id=p_organization_id for update;
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then raise exception 'action_denied' using errcode='42501';end if;
 select vi.* into i from public.visit_items vi join public.follow_ups fu on fu.organization_id=vi.organization_id and fu.item_id=vi.id where fu.organization_id=p_organization_id and fu.id=p_action_id;
 if not found then raise exception 'action_denied' using errcode='42501';end if;
 select * into v from public.visits where organization_id=p_organization_id and id=i.visit_id for update;
 select * into f from public.follow_ups where organization_id=p_organization_id and id=p_action_id for update;
 if v.status not in ('submitted','issued') then raise exception 'source_not_submitted' using errcode='22023';end if;
 if p_operation_id is null or p_version is null or p_version<1 or jsonb_typeof(p_data) is distinct from 'object' or octet_length(p_data::text)>20000 then raise exception 'invalid_action' using errcode='22023';end if;
 select * into previous from hvac_private.follow_up_receipts where organization_id=p_organization_id and actor_id=actor and operation_id=p_operation_id;
 if found then
  if previous.payload<>payload then raise exception 'operation_conflict' using errcode='PT409';end if;
  return previous.result;
 end if;
 -- Even different operations converge on the one source-action booking. Reject changed proposals.
 if p_kind='book' then
  if f.kind='quote' and f.quote_accepted_at is null then
   raise exception 'quote_acceptance_required' using errcode='PT409';
  end if;
  if p_data-array['start','end','members']<>'{}'::jsonb or jsonb_typeof(p_data->'start') is distinct from 'string' or jsonb_typeof(p_data->'end') is distinct from 'string' or jsonb_typeof(p_data->'members') is distinct from 'array' or jsonb_array_length(p_data->'members') not between 1 and 100 then raise exception 'invalid_booking' using errcode='22023';end if;
  booking_data:=jsonb_build_object('siteId',v.site_id,'visitType',case when f.kind in ('repair','quote') then 'repair' else v.visit_type end,
   'systems',jsonb_build_array(i.system_id),'start',p_data->'start','end',p_data->'end','members',(select jsonb_agg(m order by m) from (select distinct value as m from jsonb_array_elements_text(p_data->'members')) selected));
  select * into booking from hvac_private.follow_up_bookings where organization_id=p_organization_id and action_id=f.id;
  if found then
   if booking.payload<>booking_data then raise exception 'booking_conflict' using errcode='PT409';end if;
   insert into hvac_private.follow_up_receipts values(p_organization_id,actor,p_operation_id,payload,booking.visit_id);
   return booking.visit_id;
  end if;
 end if;
 if f.version<>p_version then raise exception 'stale_action' using errcode='PT409';end if;
 if f.state<>'open' then raise exception 'action_completed' using errcode='PT409';end if;
 before_value:=to_jsonb(f);result:=f.id;
 if p_kind='assign' then
  if p_data-array['ownerId','dueDate']<>'{}'::jsonb or coalesce(p_data->>'dueDate','') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'invalid_action' using errcode='22023';end if;
  owner:=(p_data->>'ownerId')::uuid;
  select email into member_label from hvac_private.visit_staff(p_organization_id,v.id) where id=owner;
  if member_label is null then raise exception 'invalid_owner' using errcode='22023';end if;
  update public.follow_ups set owner_id=owner,owner_label=member_label,due_date=(p_data->>'dueDate')::date,managed_at=coalesce(managed_at,clock_timestamp()),version=version+1 where organization_id=p_organization_id and id=f.id;
 elsif p_kind='quote_sent' then
  if f.kind<>'quote' or f.quote_sent_at is not null or p_data<>'{}'::jsonb then
   raise exception 'invalid_quote_transition' using errcode='PT409';
  end if;
  update public.follow_ups set quote_sent_at=clock_timestamp(),managed_at=coalesce(managed_at,clock_timestamp()),version=version+1
   where organization_id=p_organization_id and id=f.id;
 elsif p_kind='quote_accepted' then
  if f.kind<>'quote' or f.quote_sent_at is null or f.quote_accepted_at is not null then
   raise exception 'invalid_quote_transition' using errcode='PT409';
  end if;
  if p_data-array['note']<>'{}'::jsonb or jsonb_typeof(p_data->'note') is distinct from 'string' or length(trim(p_data->>'note')) not between 1 and 2000 then
   raise exception 'quote_acceptance_note_required' using errcode='22023';
  end if;
  update public.follow_ups set quote_accepted_at=clock_timestamp(),version=version+1
   where organization_id=p_organization_id and id=f.id;
 elsif p_kind='complete' then
  if p_data-array['note']<>'{}'::jsonb or jsonb_typeof(p_data->'note') is distinct from 'string' or length(trim(p_data->>'note')) not between 1 and 2000 then raise exception 'completion_note_required' using errcode='22023';end if;
  select email into member_label from hvac_private.visit_staff(p_organization_id,v.id) where id=f.owner_id;
  if member_label is null or f.due_date is null then raise exception 'invalid_owner' using errcode='22023';end if;
  update public.follow_ups set state='completed',owner_label=member_label,completed_at=clock_timestamp(),completed_by=actor,completed_by_label=hvac_private.actor_email(),completion_note=trim(p_data->>'note'),managed_at=coalesce(managed_at,clock_timestamp()),version=version+1 where organization_id=p_organization_id and id=f.id;
 elsif p_kind='book' then
  result:=public.save_operation(p_organization_id,gen_random_uuid(),'visit',booking_data);
  insert into hvac_private.follow_up_bookings values(f.id,p_organization_id,result,booking_data);
  update public.follow_ups set return_visit_id=result,managed_at=coalesce(managed_at,clock_timestamp()),version=version+1 where organization_id=p_organization_id and id=f.id;
 else raise exception 'invalid_command' using errcode='22023';end if;
 update public.visit_items set version=version+1 where organization_id=p_organization_id and id=i.id;
 update public.visits set version=version+1 where organization_id=p_organization_id and id=v.id;
 select to_jsonb(fu) into after_value from public.follow_ups fu where organization_id=p_organization_id and id=f.id;
 if p_kind='quote_accepted' then
  after_value:=after_value||jsonb_build_object('quote_acceptance_note',trim(p_data->>'note'));
 end if;
 insert into hvac_private.follow_up_events(organization_id,action_id,actor_id,kind,before_value,after_value) values(p_organization_id,f.id,actor,p_kind,before_value,after_value);
 insert into hvac_private.follow_up_receipts values(p_organization_id,actor,p_operation_id,payload,result);
 return result;
end $$;

create or replace function hvac_private.office_work_rows(p_org uuid,p_queue text) returns table(row_data jsonb,site_id uuid,owners uuid[],state text,due_date date,local_today date,unfinished boolean)
language sql stable set search_path='' as $$
 select jsonb_build_object('id',f.id,'kind',f.kind,'state',f.state,'siteId',s.id,'site',s.name,'customer',c.name,
 'owner',coalesce(f.owner_label,''),'ownerId',f.owner_id,'dueDate',f.due_date,'timeZone',s.time_zone,
 'code',sys.code,'room',sys.room,'finding',i.finding,'work',i.work,'noAccessReason',i.no_access_reason,'customerAction',f.customer_action,
 'visitId',v.id,'itemId',i.id,'systemId',sys.id,'returnVisitId',rv.id,'returnStart',rv.scheduled_at,'returnState',rv.status,
 'bookingState',case when rv.id is not null then 'booked' when (f.kind in ('repair','revisit') or f.quote_accepted_at is not null) and f.state='open' then 'proposed' else 'none' end),
 s.id,array[f.owner_id],f.state,f.due_date,(now() at time zone s.time_zone)::date,f.state='open'
 from public.follow_ups f
 join public.visit_items i on i.organization_id=f.organization_id and i.id=f.item_id
 join public.visits v on v.organization_id=i.organization_id and v.id=i.visit_id
 join public.systems sys on sys.organization_id=i.organization_id and sys.id=i.system_id
 join public.sites s on s.organization_id=v.organization_id and s.id=v.site_id
 join public.customers c on c.organization_id=s.organization_id and c.id=s.customer_id
 left join public.visits rv on rv.organization_id=f.organization_id and rv.id=f.return_visit_id
 where p_queue='actions' and f.organization_id=p_org and v.status in ('submitted','issued')
 union all
 select jsonb_build_object('id',o.visit_id,'kind','maintenance','state',v.status,'siteId',s.id,'site',s.name,'customer',c.name,
 'planId',p.id,'planName',p.name,'planEnabled',p.enabled,'dueDate',(v.scheduled_at at time zone s.time_zone)::date,'intendedDate',o.intended_date,
 'start',v.scheduled_at,'timeZone',s.time_zone,'visitId',v.id,'bookingState','booked',
 'owner',coalesce((select string_agg(u.email,', ' order by u.email) from public.visit_assignees a join public.memberships m on m.organization_id=a.organization_id and m.id=a.membership_id join hvac_private.workspace_emails(p_org) u on u.user_id=m.user_id where a.organization_id=p_org and a.visit_id=v.id),'')),
 s.id,array(select a.membership_id from public.visit_assignees a where a.organization_id=p_org and a.visit_id=v.id),v.status,
 (v.scheduled_at at time zone s.time_zone)::date,(now() at time zone s.time_zone)::date,v.status in ('scheduled','in_progress')
 from public.maintenance_occurrences o
 join public.maintenance_plans p on p.organization_id=o.organization_id and p.id=o.plan_id
 join public.visits v on v.organization_id=o.organization_id and v.id=o.visit_id
 join public.sites s on s.organization_id=p.organization_id and s.id=p.site_id
 join public.customers c on c.organization_id=s.organization_id and c.id=s.customer_id
 where p_queue='maintenance' and o.organization_id=p_org
 union all
 -- One next ungenerated proposal per plan, among its next twelve occurrences.
 select jsonb_build_object('id',p.id,'kind','maintenance','state',case when p.enabled then 'proposed' else 'paused' end,
 'siteId',s.id,'site',s.name,'customer',c.name,'planId',p.id,'planName',p.name,'planEnabled',p.enabled,
 'dueDate',next.value->>'intendedDate','intendedDate',next.value->>'intendedDate','start',next.value->>'startsAt','timeZone',p.time_zone,
 'bookingState','proposed','owner',coalesce((select string_agg(u.email,', ' order by u.email) from public.maintenance_plan_assignees a join public.memberships m on m.organization_id=a.organization_id and m.id=a.membership_id join hvac_private.workspace_emails(p_org) u on u.user_id=m.user_id where a.organization_id=p_org and a.plan_id=p.id),'')),
 s.id,array(select a.membership_id from public.maintenance_plan_assignees a where a.organization_id=p_org and a.plan_id=p.id),case when p.enabled then 'proposed' else 'paused' end,
 (next.value->>'intendedDate')::date,(now() at time zone p.time_zone)::date,p.enabled
 from public.maintenance_plans p
 join public.sites s on s.organization_id=p.organization_id and s.id=p.site_id
 join public.customers c on c.organization_id=s.organization_id and c.id=s.customer_id
 cross join lateral (
  select e.value from jsonb_array_elements(hvac_private.maintenance_occurrences(p.anchor_date,p.anchor_time,p.interval_months,p.time_zone,p.duration_minutes,(now() at time zone p.time_zone)::date,12)) with ordinality e(value,n)
  where not exists(select 1 from public.maintenance_occurrences o where o.organization_id=p.organization_id and o.plan_id=p.id and o.intended_date=(e.value->>'intendedDate')::date)
  order by e.n limit 1
 ) next
 where p_queue='maintenance' and p.organization_id=p_org;
$$;

reset role;
revoke create on schema public,hvac_private from hvac_identity_executor;
