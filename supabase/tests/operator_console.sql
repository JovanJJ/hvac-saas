insert into hvac_private.operator_console_accounts(user_id)
values('a1000000-0000-4000-8000-000000000104');
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
do $$ begin
  if public.operator_console_access()<>'denied' then raise exception 'Tenant owner passed console guard'; end if;
  begin
    perform public.operator_console_directory('accounts','hvac.example.invalid');
    raise exception 'Tenant owner enumerated console data';
  exception when insufficient_privilege then null; end;
  begin
    perform public.operator_console_decide(gen_random_uuid(),'approved',true,'fixture@example.invalid','Fixture','tim');
    raise exception 'Tenant owner reached operator decision';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000104',true);
do $$ begin
  if public.operator_console_access()<>'mfa_required' then raise exception 'Provisioning bypassed MFA'; end if;
  begin
    perform 1 from public.operator_console_requests('history');
    raise exception 'Pre-MFA session accessed decision history';
  exception when insufficient_privilege then null; end;
  begin
    perform hvac_operator.decide_workspace_enrollment(gen_random_uuid(),'approved');
    raise exception 'Web operator bypassed MFA through CLI function';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claims',
  '{"sub":"a1000000-0000-4000-8000-000000000104","aal":"aal2","session_id":"00000000-0000-0000-0000-000000000001"}',true);
do $$ begin
  if public.operator_console_access()<>'mfa_required' then raise exception 'Missing session allowed'; end if;
end $$;
reset role;
