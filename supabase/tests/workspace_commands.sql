set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
select public.request_workspace_enrollment('b1000000-0000-4000-8000-000000000001','M1b test workspace','Europe/Belgrade','tim');
reset role;
select hvac_operator.decide_workspace_enrollment('b1000000-0000-4000-8000-000000000001','approved');
update hvac_private.workspace_plans set plan='tim',seat_limit=5
where organization_id='a1000000-0000-4000-8000-000000000001';
set local role authenticated;
do $$ declare target uuid; again uuid; invitation uuid; member_id uuid; member_version integer;
begin
  select organization_id into target from public.my_workspace_enrollments()
    where id='b1000000-0000-4000-8000-000000000001';
  again:=public.request_workspace_enrollment('b1000000-0000-4000-8000-000000000001','M1b test workspace','Europe/Belgrade','tim');
  if target is null or again<>'b1000000-0000-4000-8000-000000000001' then raise exception 'Enrollment replay failed'; end if;
  begin
    perform public.request_workspace_enrollment('b1000000-0000-4000-8000-000000000001','Changed payload','Europe/Belgrade','tim');
    raise exception 'Changed operation payload accepted';
  exception when sqlstate 'PT409' then null; end;
  begin
    perform public.create_workspace('b1000000-0000-4000-8000-000000000001','Legacy replay','Europe/Belgrade');
    raise exception 'Legacy provisioning is still writable';
  exception when insufficient_privilege then null; end;
  select id,version into member_id,member_version from public.memberships where organization_id=target;
  begin
    perform public.update_workspace_member(target,member_id,'technician',true,member_version);
    raise exception 'Last owner demoted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.update_workspace_member(target,member_id,'owner',false,member_version);
    raise exception 'Last owner revoked';
  exception when invalid_parameter_value then null; end;
  invitation:=public.create_workspace_invitation(target,'b1000000-0000-4000-8000-000000000002','unassigned@hvac.example.invalid','technician',repeat('a',64));
  again:=public.create_workspace_invitation(target,'b1000000-0000-4000-8000-000000000002','unassigned@hvac.example.invalid','technician',repeat('a',64));
  if invitation<>again then raise exception 'Invitation retry duplicated link'; end if;
  if (select count(*) from public.workspace_invitations(target))<>1 then raise exception 'Duplicate invitation'; end if;
  begin
    perform public.accept_workspace_invitation(repeat('a',64));
    raise exception 'Mismatched email accepted';
  exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000104',true);
  if public.accept_workspace_invitation(repeat('a',64))<>target then raise exception 'Wrong accepted organization'; end if;
  perform public.accept_workspace_invitation(repeat('a',64));
  if (select count(*) from public.memberships where organization_id=target)<>1 then raise exception 'Wrong self membership after retry'; end if;
  begin
    perform public.create_workspace_invitation(target,'b1000000-0000-4000-8000-000000000003','owner.b@hvac.example.invalid','owner',repeat('b',64));
    raise exception 'Technician issued invitation';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from public.workspace_roster(target);
    raise exception 'Technician accessed roster';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
  select r.membership_id,r.version into member_id,member_version from public.workspace_roster(target) r where r.email='unassigned@hvac.example.invalid';
  perform public.update_workspace_member(target,member_id,'coordinator',true,member_version);
  begin
    perform public.update_workspace_member(target,member_id,'owner',true,member_version);
    raise exception 'Stale version accepted';
  exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000104',true);
  if (select count(*) from public.workspace_roster(target))<>2 then raise exception 'Coordinator cannot read active roster'; end if;
  begin
    perform public.update_workspace_member(target,member_id,'owner',true,member_version+1);
    raise exception 'Coordinator escalated role';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000103',true);
  begin
    perform 1 from public.workspace_roster(target);
    raise exception 'Other organization accessed roster';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
  perform public.update_workspace_member(target,member_id,'coordinator',false,member_version+1);
  perform public.create_workspace_invitation(target,'b1000000-0000-4000-8000-000000000003','owner.b@hvac.example.invalid','technician',repeat('b',64));
  perform public.revoke_workspace_invitation(target,'b1000000-0000-4000-8000-000000000003');
  if exists(select 1 from public.lookup_workspace_invitation(repeat('b',64))) then raise exception 'Revoked link preview leaked'; end if;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000104',true);
  begin
    perform public.accept_workspace_invitation(repeat('a',64));
    raise exception 'Accepted link restored revoked membership';
  exception when insufficient_privilege then null; end;
  if exists(select 1 from public.organizations where id=target) then raise exception 'Revoked member retained RLS access'; end if;
  perform set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000105',true);
  begin
    perform public.request_workspace_enrollment('b1000000-0000-4000-8000-000000000005','Unconfirmed owner','Europe/Belgrade','solo');
    raise exception 'Unconfirmed actor created workspace';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
-- Expiry is checked independently at acceptance, not merely in the UI.
update hvac_private.invitations set revoked_at=null,expires_at=now()+interval '1 day' where id='b1000000-0000-4000-8000-000000000003';
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
do $$ declare target uuid; begin
  select id into target from public.organizations where display_name='M1b test workspace';
  if (select reserved_count from public.workspace_seats(target))<>1 then
    raise exception 'Live invitation did not reserve a seat';
  end if;
end $$;
reset role;
update hvac_private.invitations set revoked_at=null,expires_at=now()-interval '1 minute' where id='b1000000-0000-4000-8000-000000000003';
set local role authenticated;
do $$ declare target uuid; begin
  select id into target from public.organizations where display_name='M1b test workspace';
  if (select reserved_count from public.workspace_seats(target))<>0 then
    raise exception 'Expired invitation retained a seat';
  end if;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000103',true);
do $$ begin
  if exists(select 1 from public.lookup_workspace_invitation(repeat('b',64))) then raise exception 'Expired preview leaked'; end if;
  begin
    perform public.accept_workspace_invitation(repeat('b',64));
    raise exception 'Expired invitation accepted';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
set local role anon;
do $$ begin
  begin
    perform public.request_workspace_enrollment('b1000000-0000-4000-8000-000000000007','Anonymous owner','Europe/Belgrade','solo');
    raise exception 'Anonymous command allowed';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- Seed a pending owner invitation as it existed before M7.3.
insert into hvac_private.invitations(id,organization_id,email,role,token_hash,created_by)
values(gen_random_uuid(),'a1000000-0000-4000-8000-000000000001','owner.b@hvac.example.invalid','owner',repeat('c',64),'a1000000-0000-4000-8000-000000000101');
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
do $$ begin
  if not exists(select 1 from public.workspace_invitations('a1000000-0000-4000-8000-000000000001') where role='owner') then
    raise exception 'Issuer cannot see blocked legacy invitation';
  end if;
  perform public.promote_workspace_owner(r.org, r.membership_id, r.version, true)
  from (
    select 'a1000000-0000-4000-8000-000000000001'::uuid as org, membership_id, version
    from public.workspace_roster('a1000000-0000-4000-8000-000000000001')
    where user_id='a1000000-0000-4000-8000-000000000102'
  ) r;
end $$;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000102',true);
do $$ begin
  if exists(select 1 from public.workspace_invitations('a1000000-0000-4000-8000-000000000001') where role='owner') then
    raise exception 'Blocked invitation was shown to a different owner';
  end if;
end $$;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000103',true);
do $$ begin
  if exists(select 1 from public.lookup_workspace_invitation(repeat('c',64))) then
    raise exception 'Legacy owner invitation still previews';
  end if;
  begin
    perform public.accept_workspace_invitation(repeat('c',64));
    raise exception 'Legacy owner invitation granted ownership';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;

-- A legacy copied staff link cannot bypass Solo.
update hvac_private.workspace_plans set plan='solo',seat_limit=1
where organization_id='a1000000-0000-4000-8000-000000000002';
insert into hvac_private.invitations(id,organization_id,email,role,token_hash,created_by)
values(gen_random_uuid(),'a1000000-0000-4000-8000-000000000002','owner.a@hvac.example.invalid','technician',repeat('d',64),'a1000000-0000-4000-8000-000000000103');
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000101',true);
do $$ begin
  if exists(select 1 from public.lookup_workspace_invitation(repeat('d',64))) then
    raise exception 'Solo invite still previews';
  end if;
  begin
    perform public.accept_workspace_invitation(repeat('d',64));
    raise exception 'Solo accepted a copied link';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
