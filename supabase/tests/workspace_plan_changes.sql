-- Run inside the disposable fixture transaction.
do $$ begin execute format('grant hvac_plan_operator to %I', current_user); end $$;
select set_config('hvac_test.plan_org','a1000000-0000-4000-8000-000000000001',true);
update hvac_private.workspace_plans set plan='solo',seat_limit=1,version=1
where organization_id=current_setting('hvac_test.plan_org')::uuid;
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
do $$ begin
  begin
    perform hvac_operator.change_workspace_plan(current_setting('hvac_test.plan_org')::uuid,1,'tim',5,gen_random_uuid(),true,false);
    raise exception 'tenant owner executed operator command';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

set local role hvac_plan_operator;
do $$ declare org uuid:=current_setting('hvac_test.plan_org')::uuid; result jsonb; op uuid:=gen_random_uuid();
begin
  result:=hvac_operator.change_workspace_plan(org,1,'tim',7,op,true,false);
  if result->>'state'<>'applied' then raise exception 'TIM upgrade failed'; end if;
  result:=hvac_operator.change_workspace_plan(org,1,'tim',7,op,true,false);
  if result->>'state'<>'replayed' then raise exception 'operation replay failed'; end if;
  begin
    perform hvac_operator.change_workspace_plan(org,1,'tim',8,op,true,false);
    raise exception 'different operation payload replayed';
  exception when sqlstate 'PT409' then null; end;
  begin
    perform 1 from hvac_private.workspace_plan_events;
    raise exception 'operator role read private audit table directly';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

insert into public.customers(id,organization_id,name)
values('e8300000-0000-4000-8000-000000000001',current_setting('hvac_test.plan_org')::uuid,'M8.3 customer');
insert into public.sites(id,organization_id,customer_id,code,name,address,time_zone)
values('e8300000-0000-4000-8000-000000000002',current_setting('hvac_test.plan_org')::uuid,
 'e8300000-0000-4000-8000-000000000001','M83','M8.3 site','Primer','Europe/Belgrade');
insert into public.visits(id,organization_id,site_id,visit_type,scheduled_at,ends_at,created_by)
values('e8300000-0000-4000-8000-000000000003',current_setting('hvac_test.plan_org')::uuid,
 'e8300000-0000-4000-8000-000000000002','maintenance',now(),now()+interval '1 hour','a1000000-0000-4000-8000-000000000101');
insert into public.visit_assignees(organization_id,visit_id,membership_id)
select organization_id,'e8300000-0000-4000-8000-000000000003',id from public.memberships
where organization_id=current_setting('hvac_test.plan_org')::uuid and role='technician';
insert into public.maintenance_plans(id,organization_id,site_id,name,anchor_date,anchor_time,time_zone,interval_months,duration_minutes,created_by,updated_by)
values('e8300000-0000-4000-8000-000000000004',current_setting('hvac_test.plan_org')::uuid,
 'e8300000-0000-4000-8000-000000000002','M8.3 plan',current_date,'09:00','Europe/Belgrade',6,60,
 'a1000000-0000-4000-8000-000000000101','a1000000-0000-4000-8000-000000000101');
insert into public.maintenance_plan_assignees(organization_id,plan_id,membership_id)
select organization_id,'e8300000-0000-4000-8000-000000000004',id from public.memberships
where organization_id=current_setting('hvac_test.plan_org')::uuid and role='technician';

set local role authenticated;
select public.create_workspace_invitation(current_setting('hvac_test.plan_org')::uuid,
 'e8300000-0000-4000-8000-000000000005','m83@hvac.example.invalid','technician',repeat('e',64));
reset role;

do $$ declare org uuid:=current_setting('hvac_test.plan_org')::uuid; result jsonb; member uuid;
begin
  result:=hvac_operator.change_workspace_plan(org,2,'solo',1,gen_random_uuid(),false,false);
  if not (result->'blockers' @> '["active_members_and_reservations_exceed_capacity","solo_requires_one_active_owner","revoke_live_invitations","resolve_outstanding_visit_assignments","resolve_enabled_maintenance_assignments","review_offline_work_with_owner"]') then
    raise exception 'incomplete downgrade blockers';
  end if;
  select id into member from public.memberships where organization_id=org and role='technician';
  perform public.update_workspace_member(org,member,'technician',false,(select version from public.memberships where id=member));
  perform public.revoke_workspace_invitation(org,'e8300000-0000-4000-8000-000000000005');
  result:=hvac_operator.change_workspace_plan(org,2,'tim',5,gen_random_uuid(),true,true);
  if not (result->'blockers' @> '["resolve_outstanding_visit_assignments","resolve_enabled_maintenance_assignments"]') then
    raise exception 'TIM reduction missed inactive assignments';
  end if;

  -- Fixture represents the owner resolving the schedule and pausing the old plan.
  update public.visit_assignees set membership_id=(select id from public.memberships where organization_id=org and role='owner')
    where organization_id=org and visit_id='e8300000-0000-4000-8000-000000000003';
  update public.maintenance_plans set enabled=false where id='e8300000-0000-4000-8000-000000000004';
  result:=hvac_operator.change_workspace_plan(org,2,'tim',5,gen_random_uuid(),true,true);
  if result->>'state'<>'applied' then raise exception 'TIM reduction failed after resolution'; end if;
  result:=hvac_operator.change_workspace_plan(org,3,'solo',1,gen_random_uuid(),true,true);
  if result->>'state'<>'applied' or result->'current'->>'version'<>'4' then raise exception 'Solo downgrade failed'; end if;
  if (select count(*) from hvac_private.workspace_plan_events where organization_id=org)<>3 then
    raise exception 'audit did not record only committed changes';
  end if;
end $$;
