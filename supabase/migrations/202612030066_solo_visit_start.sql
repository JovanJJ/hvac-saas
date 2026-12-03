do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public,hvac_private to hvac_identity_executor;
set local role hvac_identity_executor;

-- Call after locking the organization and authenticating the actor.
create function hvac_private.solo_visit_members(target uuid, actor uuid) returns uuid[]
language plpgsql stable set search_path='' as $$
declare member_id uuid;
begin
  if not exists(select 1 from hvac_private.workspace_plans p where p.organization_id=target and p.plan='solo') then
    return null;
  end if;
  select m.id into member_id from public.memberships m
    where m.organization_id=target and m.user_id=actor and m.active and m.role='owner';
  if member_id is null then raise exception 'solo_owner_required' using errcode='42501'; end if;
  return array[member_id];
end $$;
revoke all on function hvac_private.solo_visit_members(uuid,uuid) from public,anon,authenticated,service_role;

create function public.start_solo_visit(p_organization_id uuid,p_operation_id uuid,p_data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=hvac_private.require_verified_actor();
  members uuid[];
  site_id uuid;
  zone text;
  systems uuid[];
  starts timestamptz;
  finishes timestamptz;
  previous jsonb;
  payload jsonb:=jsonb_build_object('kind','solo_start','data',p_data);
begin
  perform 1 from public.organizations where id=p_organization_id for update;
  members:=hvac_private.solo_visit_members(p_organization_id,actor);
  if members is null then raise exception 'solo_plan_required' using errcode='42501'; end if;
  if p_operation_id is null or jsonb_typeof(p_data) is distinct from 'object' or octet_length(p_data::text)>24000
    or p_data-array['siteId','systems','visitType','start','end','timeZone']<>'{}'
    or jsonb_typeof(p_data->'systems') is distinct from 'array'
    or coalesce(p_data->>'start','')!~'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$'
    or coalesce(p_data->>'end','')!~'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$' then
    raise exception 'invalid_schedule' using errcode='22023';
  end if;
  select r.payload into previous from hvac_private.operation_receipts r
    where r.organization_id=p_organization_id and r.actor_id=actor and r.operation_id=p_operation_id;
  if found then
    if previous<>payload then raise exception 'operation_conflict' using errcode='PT409'; end if;
    return p_operation_id;
  end if;

  site_id:=(p_data->>'siteId')::uuid;
  select s.time_zone into zone from public.sites s join public.customers c
    on c.organization_id=s.organization_id and c.id=s.customer_id
    where s.organization_id=p_organization_id and s.id=site_id
      and s.archived_at is null and c.archived_at is null;
  if zone is null then raise exception 'invalid_site' using errcode='22023'; end if;
  if p_data->>'timeZone' is distinct from zone then raise exception 'time_zone_changed' using errcode='PT409'; end if;
  starts:=(p_data->>'start')::timestamp at time zone zone;
  finishes:=(p_data->>'end')::timestamp at time zone zone;
  if to_char(starts at time zone zone,'YYYY-MM-DD"T"HH24:MI')<>p_data->>'start'
    or to_char(finishes at time zone zone,'YYYY-MM-DD"T"HH24:MI')<>p_data->>'end' then
    raise exception 'invalid_time' using errcode='22023';
  end if;
  if jsonb_array_length(p_data->'systems') not between 1 and 500 then
    raise exception 'invalid_selection' using errcode='22023';
  end if;
  select array_agg(distinct value::uuid) into systems from jsonb_array_elements_text(p_data->'systems');
  perform hvac_private.schedule_visit(p_organization_id,site_id,p_operation_id,starts,finishes,p_data->>'visitType',systems,members,actor);
  update public.visits set status='in_progress',started_at=clock_timestamp()
    where organization_id=p_organization_id and id=p_operation_id;
  insert into hvac_private.operation_receipts values(p_organization_id,actor,p_operation_id,payload);
  return p_operation_id;
end $$;
revoke all on function public.start_solo_visit(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.start_solo_visit(uuid,uuid,jsonb) to authenticated;

create or replace function public.save_operation(p_organization_id uuid,p_operation_id uuid,p_kind text,p_data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor(); previous jsonb; payload jsonb:=jsonb_build_object('kind',p_kind,'data',p_data); target uuid; zone text; starts timestamptz; finishes timestamptz; members uuid[]; systems uuid[];
begin
 perform 1 from public.organizations where id=p_organization_id for update;
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then raise exception 'operation_denied' using errcode='42501'; end if;
 if p_operation_id is null or p_data is null then raise exception 'invalid_operation' using errcode='22023'; end if;
 select r.payload into previous from hvac_private.operation_receipts r where organization_id=p_organization_id and actor_id=actor and operation_id=p_operation_id;
 if found then if previous<>payload then raise exception 'operation_conflict' using errcode='22023'; end if; return p_operation_id; end if;
 if p_kind in ('customer','site') and (length(trim(coalesce(p_data->>'name',''))) not between 1 and 120) then raise exception 'invalid_name' using errcode='22023'; end if;
 if octet_length(p_data::text)>20000 then raise exception 'invalid_size' using errcode='22023'; end if;
 if p_kind='customer' then
 insert into public.customers(id,organization_id,name,contact) values(p_operation_id,p_organization_id,trim(p_data->>'name'),coalesce(p_data->>'contact',''));
 elsif p_kind='site' then
 zone:=p_data->>'timeZone';
 if not exists(select 1 from pg_catalog.pg_timezone_names where name=zone) or length(trim(coalesce(p_data->>'code','')))=0 or length(trim(coalesce(p_data->>'address','')))=0 then raise exception 'invalid_site' using errcode='22023'; end if;
 insert into public.sites(id,organization_id,customer_id,code,name,address,time_zone,access_note) values(p_operation_id,p_organization_id,(p_data->>'customerId')::uuid,upper(trim(p_data->>'code')),trim(p_data->>'name'),trim(p_data->>'address'),zone,coalesce(p_data->>'accessNote',''));
 update public.sites set contact=coalesce(p_data->>'contact','') where organization_id=p_organization_id and id=p_operation_id;
 elsif p_kind='system' then
 if length(trim(coalesce(p_data->>'code','')))=0 or length(trim(coalesce(p_data->>'room','')))=0 then raise exception 'invalid_system' using errcode='22023'; end if;
 insert into public.systems(id,organization_id,site_id,code,room,model,serial) values(p_operation_id,p_organization_id,(p_data->>'siteId')::uuid,upper(trim(p_data->>'code')),trim(p_data->>'room'),coalesce(p_data->>'model',''),coalesce(p_data->>'serial',''));
 update public.systems set manufacturer=coalesce(p_data->>'manufacturer',''),system_type=coalesce(p_data->>'systemType','') where organization_id=p_organization_id and id=p_operation_id;
 elsif p_kind='visit' then
 target:=(p_data->>'siteId')::uuid;
 select time_zone into zone from public.sites where organization_id=p_organization_id and id=target;
 if zone is null then raise exception 'invalid_site' using errcode='22023'; end if;
 starts:=(p_data->>'start')::timestamp at time zone zone; finishes:=(p_data->>'end')::timestamp at time zone zone;
 if starts is null or finishes is null or finishes<=starts or to_char(starts at time zone zone,'YYYY-MM-DD"T"HH24:MI')<>p_data->>'start' then raise exception 'invalid_time' using errcode='22023'; end if;
 members:=hvac_private.solo_visit_members(p_organization_id,actor);
 if members is null then
  select array_agg(distinct value::uuid) into members from jsonb_array_elements_text(p_data->'members');
 end if;
 select array_agg(distinct value::uuid) into systems from jsonb_array_elements_text(p_data->'systems');
 if coalesce(cardinality(members),0)=0 or coalesce(cardinality(systems),0)=0 or exists(select 1 from unnest(members) m where not exists(select 1 from public.memberships where organization_id=p_organization_id and id=m and active)) or exists(select 1 from unnest(systems) s where not exists(select 1 from public.systems where organization_id=p_organization_id and site_id=target and id=s)) then raise exception 'invalid_selection' using errcode='22023'; end if;
 perform hvac_private.schedule_visit(p_organization_id,target,p_operation_id,starts,finishes,p_data->>'visitType',systems,members,actor);
 else raise exception 'invalid_kind' using errcode='22023'; end if;
 insert into hvac_private.operation_receipts values(p_organization_id,actor,p_operation_id,payload);
 return p_operation_id;
end $$;

create or replace function public.follow_up_command(p_organization_id uuid,p_action_id uuid,p_operation_id uuid,p_version integer,p_kind text,p_data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor();f public.follow_ups;v public.visits;i public.visit_items;
 previous hvac_private.follow_up_receipts;booking hvac_private.follow_up_bookings;before_value jsonb;after_value jsonb;
 payload jsonb:=jsonb_build_object('action',p_action_id,'version',p_version,'kind',p_kind,'data',p_data);result uuid;member_label text;owner uuid;booking_data jsonb;solo_members uuid[];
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
  solo_members:=hvac_private.solo_visit_members(p_organization_id,actor);
  if solo_members is not null then
   p_data:=jsonb_set(p_data,'{members}',to_jsonb(solo_members));
  end if;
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

create or replace function public.maintenance_plan_command(p_organization_id uuid,p_plan_id uuid,p_operation_id uuid,p_kind text,p_version integer,p_data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor();plan public.maintenance_plans;previous hvac_private.maintenance_events;expected jsonb:=jsonb_build_object('plan',p_plan_id,'kind',p_kind,'version',p_version,'data',p_data);before_data jsonb;after_data jsonb;validation jsonb;solo_members uuid[];
begin
 perform 1 from public.organizations where id=p_organization_id for update;
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then raise exception 'maintenance_denied' using errcode='42501';end if;
 if p_plan_id is null or p_operation_id is null or p_kind is null or p_kind not in ('create','edit','set_enabled') or p_version is null or p_version<0 or jsonb_typeof(p_data) is distinct from 'object' or octet_length(p_data::text)>80000 then raise exception 'invalid_plan_command' using errcode='22023';end if;
 select * into previous from hvac_private.maintenance_events where organization_id=p_organization_id and actor_id=actor and operation_id=p_operation_id;
 if found then if previous.payload<>expected then raise exception 'operation_conflict' using errcode='PT409';end if;return previous.plan_id;end if;
 select * into plan from public.maintenance_plans where organization_id=p_organization_id and id=p_plan_id for update;
 if p_kind='create' then
  if found or p_version<>0 then raise exception 'plan_conflict' using errcode='PT409';end if;
 else
  if not found then raise exception 'maintenance_denied' using errcode='42501';end if;
  if p_version<>plan.version then raise exception 'stale_plan' using errcode='PT409';end if;
  before_data:=to_jsonb(plan)||jsonb_build_object('systems',(select jsonb_agg(system_id order by system_id) from public.plan_systems where organization_id=p_organization_id and plan_id=p_plan_id),'members',(select jsonb_agg(membership_id order by membership_id) from public.maintenance_plan_assignees where organization_id=p_organization_id and plan_id=p_plan_id));
 end if;
 if p_kind in ('create','edit') then
  solo_members:=hvac_private.solo_visit_members(p_organization_id,actor);
  if solo_members is not null then
   p_data:=jsonb_set(p_data,'{members}',to_jsonb(solo_members));
  end if;
  perform hvac_private.validate_maintenance_plan(p_organization_id,p_data);
  if p_kind='edit' and (p_data->>'siteId')::uuid<>plan.site_id then raise exception 'plan_site_locked' using errcode='22023';end if;
  if p_kind='create' then
   insert into public.maintenance_plans(id,organization_id,site_id,name,anchor_date,anchor_time,time_zone,interval_months,duration_minutes,created_by,updated_by)
   values(p_plan_id,p_organization_id,(p_data->>'siteId')::uuid,btrim(p_data->>'name'),(p_data->>'anchorDate')::date,(p_data->>'anchorTime')::time,p_data->>'timeZone',(p_data->>'intervalMonths')::integer,(p_data->>'durationMinutes')::integer,actor,actor);
  else
   update public.maintenance_plans set name=btrim(p_data->>'name'),anchor_date=(p_data->>'anchorDate')::date,anchor_time=(p_data->>'anchorTime')::time,time_zone=p_data->>'timeZone',interval_months=(p_data->>'intervalMonths')::integer,duration_minutes=(p_data->>'durationMinutes')::integer,version=version+1,updated_at=now(),updated_by=actor where organization_id=p_organization_id and id=p_plan_id;
   delete from public.plan_systems where organization_id=p_organization_id and plan_id=p_plan_id;
   delete from public.maintenance_plan_assignees where organization_id=p_organization_id and plan_id=p_plan_id;
  end if;
  insert into public.plan_systems(organization_id,site_id,plan_id,system_id) select p_organization_id,(p_data->>'siteId')::uuid,p_plan_id,value::uuid from jsonb_array_elements_text(p_data->'systems');
  insert into public.maintenance_plan_assignees(organization_id,plan_id,membership_id) select p_organization_id,p_plan_id,value::uuid from jsonb_array_elements_text(p_data->'members');
 else
  if p_data-'enabled'<>'{}'::jsonb or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'invalid_enabled' using errcode='22023';end if;
  if (p_data->>'enabled')::boolean then
   validation:=jsonb_build_object('siteId',plan.site_id,'name',plan.name,'anchorDate',plan.anchor_date,'anchorTime',to_char(plan.anchor_date+plan.anchor_time,'HH24:MI'),'timeZone',plan.time_zone,'intervalMonths',plan.interval_months,'durationMinutes',plan.duration_minutes,'systems',before_data->'systems','members',before_data->'members');
   perform hvac_private.validate_maintenance_plan(p_organization_id,validation);
  end if;
  update public.maintenance_plans set enabled=(p_data->>'enabled')::boolean,version=version+1,updated_by=actor,updated_at=now() where organization_id=p_organization_id and id=p_plan_id;
 end if;
 select to_jsonb(p)||jsonb_build_object('systems',(select jsonb_agg(system_id order by system_id) from public.plan_systems where organization_id=p_organization_id and plan_id=p_plan_id),'members',(select jsonb_agg(membership_id order by membership_id) from public.maintenance_plan_assignees where organization_id=p_organization_id and plan_id=p_plan_id)) into after_data from public.maintenance_plans p where organization_id=p_organization_id and id=p_plan_id;
 insert into hvac_private.maintenance_events(organization_id,plan_id,actor_id,actor_label,operation_id,payload,before_data,after_data) values(p_organization_id,p_plan_id,actor,hvac_private.actor_email(),p_operation_id,expected,before_data,after_data);
 return p_plan_id;
end $$;
reset role;
revoke create on schema public,hvac_private from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;
