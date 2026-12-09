create table hvac_private.visit_dispatch_mail (
 operation_id uuid primary key,
 organization_id uuid not null references public.organizations(id),
 visit_id uuid not null,
 membership_id uuid not null,
 actor_id uuid not null references auth.users(id),
 state text not null default 'queued' check (state in ('queued','sending','accepted','failed','unknown','expired')),
 created_at timestamptz not null default now(),
 lease uuid,
 lease_until timestamptz,
 finished_at timestamptz,
 provider_reference text,
 foreign key (organization_id,visit_id) references public.visits(organization_id,id) on delete cascade,
 foreign key (organization_id,membership_id) references public.memberships(organization_id,id)
);
alter table hvac_private.visit_dispatch_mail enable row level security;
revoke all on hvac_private.visit_dispatch_mail from public,anon,authenticated,service_role;
grant select,insert on hvac_private.visit_dispatch_mail to hvac_identity_executor;
create policy executor_access on hvac_private.visit_dispatch_mail to hvac_identity_executor using(true) with check(true);
create index visit_dispatch_mail_queue on hvac_private.visit_dispatch_mail(created_at,operation_id) where state='queued';
create index visit_dispatch_mail_recent on hvac_private.visit_dispatch_mail(organization_id,created_at desc);
create index visit_dispatch_mail_target on hvac_private.visit_dispatch_mail(organization_id,visit_id,membership_id);

create function hvac_private.dispatch_recipient(org uuid,visit uuid,member uuid)
returns table(email text,company text) language sql stable security definer set search_path='' as $$
 select u.email::text,o.display_name
 from public.visit_assignees a
 join public.visits v on v.organization_id=a.organization_id and v.id=a.visit_id
 join public.organizations o on o.id=a.organization_id
 join hvac_private.workspace_plans p on p.organization_id=o.id and p.plan='tim'
 join public.memberships m on m.organization_id=a.organization_id and m.id=a.membership_id
 join auth.users u on u.id=m.user_id
 where a.organization_id=org and a.visit_id=visit and a.membership_id=member
   and v.status in ('scheduled','in_progress') and m.active
   and u.email_confirmed_at is not null and u.deleted_at is null
   and (u.banned_until is null or u.banned_until<=now())
   and u.email ~ '^[^[:space:]@<>]+@[^[:space:]@<>]+\.[^[:space:]@<>]+$';
$$;
revoke all on function hvac_private.dispatch_recipient(uuid,uuid,uuid) from public,anon,authenticated,service_role;

grant execute on function hvac_private.dispatch_recipient(uuid,uuid,uuid) to hvac_identity_executor;

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public to hvac_identity_executor;
set local role hvac_identity_executor;

create function public.queue_visit_dispatch(p_organization_id uuid,p_visit_id uuid,p_membership_id uuid,p_operation_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor(); prior hvac_private.visit_dispatch_mail;
begin
 perform 1 from public.organizations where id=p_organization_id for update;
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then
   raise exception 'dispatch_denied' using errcode='42501';
 end if;
 perform hvac_private.require_tim(p_organization_id);
 if p_operation_id is null or not exists(
   select 1 from hvac_private.dispatch_recipient(p_organization_id,p_visit_id,p_membership_id)
 ) then raise exception 'dispatch_recipient_unavailable' using errcode='22023'; end if;

 select * into prior from hvac_private.visit_dispatch_mail where operation_id=p_operation_id;
 if found then
   if (prior.organization_id,prior.visit_id,prior.membership_id,prior.actor_id)
      is distinct from (p_organization_id,p_visit_id,p_membership_id,actor) then
     raise exception 'operation_payload_conflict' using errcode='PT409';
   end if;
   return prior.operation_id;
 end if;
 if exists(select 1 from hvac_private.visit_dispatch_mail where organization_id=p_organization_id
   and visit_id=p_visit_id and membership_id=p_membership_id and created_at>now()-interval '60 seconds')
   or (select count(*) from hvac_private.visit_dispatch_mail where organization_id=p_organization_id
     and actor_id=actor and created_at>now()-interval '60 seconds')>=5
   or (select count(*) from hvac_private.visit_dispatch_mail where organization_id=p_organization_id
     and created_at>now()-interval '60 seconds')>=10 then
   raise exception 'dispatch_cooldown' using errcode='PT409';
 end if;
 insert into hvac_private.visit_dispatch_mail(operation_id,organization_id,visit_id,membership_id,actor_id)
 values(p_operation_id,p_organization_id,p_visit_id,p_membership_id,actor);
 return p_operation_id;
end $$;

create function public.assigned_dispatch_workspace(p_visit_id uuid) returns uuid
language sql stable security definer set search_path='' as $$
 select d.organization_id
 from hvac_private.visit_dispatch_mail d
 join public.memberships m on m.organization_id=d.organization_id and m.id=d.membership_id
 cross join lateral hvac_private.dispatch_recipient(d.organization_id,d.visit_id,d.membership_id)
 where d.visit_id=p_visit_id and m.user_id=hvac_private.require_verified_actor()
   and d.state in ('sending','accepted','unknown')
 limit 1;
$$;

create function public.visit_dispatch_recipients(p_organization_id uuid,p_visit_id uuid)
returns table(membership_id uuid,email text) language plpgsql stable security definer set search_path='' as $$
begin
 perform hvac_private.require_verified_actor();
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then
   raise exception 'dispatch_denied' using errcode='42501';
 end if;
 return query select a.membership_id,r.email from public.visit_assignees a
 cross join lateral hvac_private.dispatch_recipient(p_organization_id,p_visit_id,a.membership_id) r
 where a.organization_id=p_organization_id and a.visit_id=p_visit_id order by r.email;
end $$;
revoke all on function public.visit_dispatch_recipients(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.visit_dispatch_recipients(uuid,uuid) to authenticated;

revoke all on function public.queue_visit_dispatch(uuid,uuid,uuid,uuid),public.assigned_dispatch_workspace(uuid) from public,anon,authenticated,service_role;
grant execute on function public.queue_visit_dispatch(uuid,uuid,uuid,uuid),public.assigned_dispatch_workspace(uuid) to authenticated;
reset role;
revoke create on schema public from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;

create function hvac_mail.claim_visit_dispatch() returns jsonb
language plpgsql security definer set search_path='' as $$
declare job hvac_private.visit_dispatch_mail;
begin
 update hvac_private.visit_dispatch_mail set state='unknown',lease=null,lease_until=null,finished_at=clock_timestamp()
 where state='sending' and lease_until<=clock_timestamp();
 update hvac_private.visit_dispatch_mail set state='expired',finished_at=clock_timestamp()
 where state='queued' and created_at<=clock_timestamp()-interval '30 minutes';
 select * into job from hvac_private.visit_dispatch_mail
 where state='queued' order by created_at,operation_id limit 1 for update skip locked;
 if not found then return null; end if;
 update hvac_private.visit_dispatch_mail set state='sending',lease=gen_random_uuid(),
   lease_until=clock_timestamp()+interval '2 minutes'
 where operation_id=job.operation_id returning lease into job.lease;
 return jsonb_build_object('id',job.operation_id,'lease',job.lease);
end $$;

create function hvac_mail.prepare_visit_dispatch(target uuid,claim uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare org uuid; result jsonb;
begin
 select organization_id into org from hvac_private.visit_dispatch_mail where operation_id=target and lease=claim and state='sending';
 if not found then return null; end if;
 perform 1 from public.organizations where id=org for update;
 select jsonb_build_object('email',r.email,'company',r.company,'visitId',d.visit_id)
 into result from hvac_private.visit_dispatch_mail d
 cross join lateral hvac_private.dispatch_recipient(org,d.visit_id,d.membership_id) r
 where d.operation_id=target and d.lease=claim and d.state='sending'
   and d.lease_until>clock_timestamp() and d.created_at>clock_timestamp()-interval '30 minutes'
 for update of d;
 if result is null then
   update hvac_private.visit_dispatch_mail set state='expired',lease=null,lease_until=null,finished_at=clock_timestamp()
   where operation_id=target and lease=claim and state='sending' and lease_until>clock_timestamp();
 end if;
 return result;
end $$;

create function hvac_mail.finish_visit_dispatch(target uuid,claim uuid,outcome text,reference text) returns text
language plpgsql security definer set search_path='' as $$
begin
 if outcome is null or outcome not in ('accepted','failed','unknown') then
   raise exception 'invalid_mail_outcome' using errcode='22023';
 end if;
 update hvac_private.visit_dispatch_mail set state=outcome,lease=null,lease_until=null,finished_at=clock_timestamp(),
   provider_reference=case when outcome='accepted' then left(reference,255) end
 where operation_id=target and lease=claim and state='sending' and lease_until>clock_timestamp();
 return case when found then outcome else 'lease_lost' end;
end $$;

revoke all on function hvac_mail.claim_visit_dispatch(),hvac_mail.prepare_visit_dispatch(uuid,uuid),hvac_mail.finish_visit_dispatch(uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function hvac_mail.claim_visit_dispatch(),hvac_mail.prepare_visit_dispatch(uuid,uuid),hvac_mail.finish_visit_dispatch(uuid,uuid,text,text) to hvac_invitation_sender;
