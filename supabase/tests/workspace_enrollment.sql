-- Disposable fixture transaction. Operator grants are rolled back with the data.
do $$ begin execute format('grant hvac_enrollment_operator to %I', current_user); end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
select public.request_workspace_enrollment('e9100000-0000-4000-8000-000000000001','Enrollment fixture','Europe/Belgrade','tim');
do $$ begin
  begin
    perform public.request_workspace_enrollment('e9100000-0000-4000-8000-000000000002','Extra pending','Europe/Belgrade','solo');
    raise exception 'Second pending request accepted';
  exception when sqlstate 'PT409' then null; end;
  begin
    perform hvac_operator.decide_workspace_enrollment('e9100000-0000-4000-8000-000000000001','approved');
    raise exception 'Tenant owner decided enrollment';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from hvac_private.workspace_enrollments;
    raise exception 'Applicant accessed private enrollment table directly';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000103',true);
do $$ begin
  if exists(select 1 from public.my_workspace_enrollments()) then raise exception 'Cross-user enrollment read'; end if;
  begin
    perform public.request_workspace_enrollment('e9100000-0000-4000-8000-000000000001','Enrollment fixture','Europe/Belgrade','tim');
    raise exception 'Cross-user replay';
  exception when sqlstate 'PT409' then null; end;
end $$;
select public.request_workspace_enrollment('e9100000-0000-4000-8000-000000000003','Declined fixture','Europe/Belgrade','solo');
reset role;
set local role hvac_enrollment_operator;
do $$ declare result jsonb; again jsonb;
begin
  if not exists(select 1 from hvac_operator.pending_workspace_enrollments() where id='e9100000-0000-4000-8000-000000000001') then
    raise exception 'Pending request missing from operator inbox';
  end if;
  result:=hvac_operator.decide_workspace_enrollment('e9100000-0000-4000-8000-000000000001','approved');
  again:=hvac_operator.decide_workspace_enrollment('e9100000-0000-4000-8000-000000000001','approved');
  if result->>'organization_id' is null or result->>'organization_id' is distinct from again->>'organization_id'
    or again->>'replayed'<>'true' then raise exception 'Approval replay changed organization'; end if;
  result:=hvac_operator.decide_workspace_enrollment('e9100000-0000-4000-8000-000000000003','declined');
  if result->>'organization_id' is not null then raise exception 'Decline provisioned a company'; end if;
  begin
    perform hvac_operator.decide_workspace_enrollment('e9100000-0000-4000-8000-000000000003','approved');
    raise exception 'Decision overwritten';
  exception when sqlstate 'PT409' then null; end;
end $$;
reset role;
do $$ declare target uuid;
begin
  select organization_id into target from hvac_private.workspace_enrollments
    where id='e9100000-0000-4000-8000-000000000001' and decided_by=session_user and decided_at is not null;
  if target is null then raise exception 'Operator audit missing'; end if;
  if not exists(select 1 from hvac_private.workspace_plans where organization_id=target and plan='tim' and seat_limit=5) then
    raise exception 'Approved TIM plan missing';
  end if;
  if (select count(*) from public.memberships where organization_id=target and active and role='owner'
      and user_id='a1000000-0000-4000-8000-000000000101')<>1 then raise exception 'Incorrect first owner'; end if;
end $$;
