-- Run with fictional seed identities in a transaction.
insert into public.memberships(organization_id,user_id,role,active)
values('a1000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000101','technician',false);
insert into hvac_private.workspace_enrollments(id,applicant_id,name,time_zone,plan)
values('e9200000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000104','Fiktivan servis','Europe/Belgrade','tim');
insert into hvac_private.invitations(id,organization_id,email,role,token_hash,created_by)
values(gen_random_uuid(),'a1000000-0000-4000-8000-000000000001','unassigned@hvac.example.invalid','technician',repeat('9',64),'a1000000-0000-4000-8000-000000000101');
insert into auth.users(id,email)
select gen_random_uuid(),'m92-directory-'||n||'@hvac.example.invalid' from generate_series(1,27) n;
select set_config('hvac_test.directory_worker',coalesce((select user_id::text from hvac_private.pdf_worker_identity),''),true);
do $$ begin execute format('grant hvac_enrollment_operator to %I', current_user); end $$;

set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
do $$ begin
  begin
    perform 1 from hvac_operator.directory_accounts('hvac.example.invalid');
    raise exception 'Tenant owner enumerated accounts';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from hvac_operator.directory_workspaces('Primer');
    raise exception 'Tenant owner enumerated companies';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

set local role hvac_enrollment_operator;
do $$ declare row_data record; cursor_id uuid; worker text:=current_setting('hvac_test.directory_worker');
begin
  select * into strict row_data from hvac_operator.directory_accounts('UNCONFIRMED@HVAC.EXAMPLE.INVALID');
  if row_data.email_confirmed_at is not null or row_data.memberships<>'[]'::jsonb then
    raise exception 'Unconfirmed applicant projection incorrect';
  end if;
  select * into strict row_data from hvac_operator.directory_accounts('unassigned@hvac.example.invalid');
  if row_data.email_confirmed_at is null or row_data.memberships<>'[]'::jsonb
    or row_data.enrollment->>'state'<>'pending' then
    raise exception 'Unassigned verified applicant projection incorrect';
  end if;
  select * into strict row_data from hvac_operator.directory_accounts('a1000000-0000-4000-8000-000000000101');
  if not (row_data.memberships @> '[{"role":"owner","active":true},{"role":"technician","active":false}]') then
    raise exception 'Cross-workspace role projection incorrect';
  end if;
  select * into strict row_data from hvac_operator.directory_workspaces('a1000000-0000-4000-8000-000000000001');
  if row_data.entitlement->>'used_seats'<>'2' or row_data.entitlement->>'reserved_seats'<>'1' then
    raise exception 'Company seat projection incorrect';
  end if;
  if worker<>'' and exists(select 1 from hvac_operator.directory_accounts(worker)) then
    raise exception 'Worker account included';
  end if;
  if (select count(*) from hvac_operator.directory_accounts('m92-directory-'))<>26 then
    raise exception 'Directory page bound incorrect';
  end if;
  select id into cursor_id from hvac_operator.directory_accounts('m92-directory-') order by id offset 24 limit 1;
  if (select count(*) from hvac_operator.directory_accounts('m92-directory-',cursor_id))<>2 then
    raise exception 'Directory cursor incorrect';
  end if;
  begin
    perform 1 from auth.users;
    raise exception 'Operator can read raw Auth records';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from public.visits;
    raise exception 'Operator can read operational records';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
