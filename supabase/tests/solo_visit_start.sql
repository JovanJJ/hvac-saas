-- The runner rolls back both fictional organizations and their work.
select set_config('hvac_test.solo',gen_random_uuid()::text,true);
select set_config('hvac_test.tim',gen_random_uuid()::text,true);
insert into public.organizations(id,display_name)
values (current_setting('hvac_test.solo')::uuid,'Fiktivni Solo M10.1'),
       (current_setting('hvac_test.tim')::uuid,'Fiktivni TIM M10.1');
update hvac_private.workspace_plans set plan='tim',seat_limit=5 where organization_id=current_setting('hvac_test.tim')::uuid;
insert into public.memberships(organization_id,user_id,role)
values (current_setting('hvac_test.solo')::uuid,'a1000000-0000-4000-8000-000000000101','owner'),
       (current_setting('hvac_test.tim')::uuid,'a1000000-0000-4000-8000-000000000101','owner'),
       (current_setting('hvac_test.tim')::uuid,'a1000000-0000-4000-8000-000000000104','technician');

set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
do $$
declare
  solo uuid:=current_setting('hvac_test.solo')::uuid;
  tim uuid:=current_setting('hvac_test.tim')::uuid;
  customer uuid:=gen_random_uuid();
  site uuid:=gen_random_uuid();
  system_id uuid:=gen_random_uuid();
  visit uuid:=gen_random_uuid();
  plan uuid:=gen_random_uuid();
  open_action uuid;
  item uuid;
  revisit uuid;
  tim_customer uuid:=gen_random_uuid();
  tim_site uuid:=gen_random_uuid();
  tim_system uuid:=gen_random_uuid();
  dispatch uuid:=gen_random_uuid();
  owner_member uuid;
  technician_member uuid;
  plan_data jsonb;
  start_data jsonb;
begin
  select membership_id into owner_member from public.workspace_roster(solo)
    where user_id='a1000000-0000-4000-8000-000000000101';
  select membership_id into technician_member from public.workspace_roster(tim)
    where user_id='a1000000-0000-4000-8000-000000000104';
  perform public.save_operation(solo,customer,'customer','{"name":"Fiktivni klijent"}');
  perform public.save_operation(solo,site,'site',jsonb_build_object('customerId',customer,'code','M101','name','Lokacija','address','Primer','timeZone','Europe/Belgrade'));
  perform public.save_operation(solo,system_id,'system',jsonb_build_object('siteId',site,'code','M101','room','Recepcija'));
  start_data:=jsonb_build_object('siteId',site,'systems',jsonb_build_array(system_id),'timeZone','Europe/Belgrade','visitType','maintenance','start','2028-01-15T08:00','end','2028-01-15T09:00');
  begin
    perform public.start_solo_visit(tim,visit,start_data);
    raise exception 'TIM owner started a Solo visit';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000104',true);
  begin
    perform public.start_solo_visit(solo,visit,start_data);
    raise exception 'Unassigned technician accessed the Solo start';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
  perform public.start_solo_visit(solo,visit,start_data);
  begin
    perform public.start_solo_visit(solo,visit,start_data||'{"end":"2028-01-15T10:00"}');
    raise exception 'Changed start replay created work';
  exception when sqlstate 'PT409' then null;
  end;
  item:=(public.visit_bundle(solo,visit)->'items'->0->>'id')::uuid;
  perform public.visit_command(solo,visit,gen_random_uuid(),'save',1,
    jsonb_build_object('itemId',item,'outcome','repair_needed','work','Provereno','finding','Potrebna popravka','readings','[]'::jsonb,'parts','[]'::jsonb,
    'followUp',jsonb_build_object('kind','repair','ownerId',owner_member,'dueDate','2028-01-16')));
  perform public.visit_command(solo,visit,gen_random_uuid(),'submit',2,'{}');
  select id into open_action from public.follow_ups where organization_id=solo and item_id=item;
  revisit:=public.follow_up_command(solo,open_action,gen_random_uuid(),1,'book','{"start":"2028-01-16T08:00","end":"2028-01-16T09:00"}');
  if not exists(select 1 from public.visit_assignees where organization_id=solo and visit_id=revisit and membership_id=owner_member) then
    raise exception 'Return visit was not assigned to the Solo owner';
  end if;
  plan_data:=jsonb_build_object('siteId',site,'systems',jsonb_build_array(system_id),'timeZone','Europe/Belgrade','name','M10.1 održavanje','anchorDate','2028-01-20','anchorTime','08:00','intervalMonths',6,'durationMinutes',60);
  perform public.maintenance_plan_command(solo,plan,gen_random_uuid(),'create',0,plan_data);
  perform public.maintenance_plan_command(solo,plan,gen_random_uuid(),'edit',1,plan_data||jsonb_build_object('members',jsonb_build_array(technician_member)));
  if public.maintenance_detail(solo,plan)->'members' is distinct from jsonb_build_array(owner_member) then
    raise exception 'Recurring plan was not assigned to the Solo owner';
  end if;

  perform public.save_operation(tim,tim_customer,'customer','{"name":"Fiktivni TIM klijent"}');
  perform public.save_operation(tim,tim_site,'site',jsonb_build_object('customerId',tim_customer,'code','M101','name','TIM lokacija','address','Primer','timeZone','Europe/Belgrade'));
  perform public.save_operation(tim,tim_system,'system',jsonb_build_object('siteId',tim_site,'code','M101','room','Recepcija'));
  perform public.save_operation(tim,dispatch,'visit',start_data - 'timeZone' ||
    jsonb_build_object('siteId',tim_site,'systems',jsonb_build_array(tim_system),'members',jsonb_build_array(technician_member)));
  if not exists(select 1 from public.visit_assignees where organization_id=tim and visit_id=dispatch and membership_id=technician_member) then
    raise exception 'TIM dispatch did not preserve the selected technician';
  end if;
end $$;
reset role;
