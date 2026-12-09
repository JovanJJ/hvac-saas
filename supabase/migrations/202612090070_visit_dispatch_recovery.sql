create table hvac_private.visit_dispatch_pilots (
 organization_id uuid primary key references public.organizations(id) on delete cascade
);
alter table hvac_private.visit_dispatch_pilots enable row level security;
revoke all on hvac_private.visit_dispatch_pilots from public,anon,authenticated,service_role;
grant select on hvac_private.visit_dispatch_pilots to hvac_identity_executor;
create policy executor_read on hvac_private.visit_dispatch_pilots for select to hvac_identity_executor using(true);

alter table hvac_private.visit_dispatch_mail
 add column attempts integer not null default 0,
 add column available_at timestamptz not null default now(),
 add column retry_of uuid unique references hvac_private.visit_dispatch_mail(operation_id);
update hvac_private.visit_dispatch_mail set attempts=1 where state in ('sending','accepted','failed','unknown');
create index visit_dispatch_mail_available on hvac_private.visit_dispatch_mail(available_at,created_at) where state='queued';

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public,hvac_private to hvac_identity_executor;
set local role hvac_identity_executor;

create function hvac_private.enqueue_visit_dispatch(p_organization_id uuid,p_visit_id uuid,p_membership_id uuid,p_operation_id uuid,p_source_id uuid,p_confirm_unknown boolean)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor(); prior hvac_private.visit_dispatch_mail; latest hvac_private.visit_dispatch_mail;
begin
 perform 1 from public.organizations where id=p_organization_id for update;
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then
   raise exception 'dispatch_denied' using errcode='42501';
 end if;
 perform hvac_private.require_tim(p_organization_id);
 if not exists(select 1 from hvac_private.visit_dispatch_pilots where organization_id=p_organization_id) then
   raise exception 'dispatch_pilot_disabled' using errcode='42501';
 end if;
 if p_operation_id is null or not exists(
   select 1 from hvac_private.dispatch_recipient(p_organization_id,p_visit_id,p_membership_id)
 ) then raise exception 'dispatch_recipient_unavailable' using errcode='22023'; end if;

 select * into prior from hvac_private.visit_dispatch_mail where operation_id=p_operation_id;
 if found then
   if (prior.organization_id,prior.visit_id,prior.membership_id,prior.actor_id,prior.retry_of)
      is distinct from (p_organization_id,p_visit_id,p_membership_id,actor,p_source_id) then
     raise exception 'operation_payload_conflict' using errcode='PT409';
   end if;
   return prior.operation_id;
 end if;
 select * into latest from hvac_private.visit_dispatch_mail where organization_id=p_organization_id
   and visit_id=p_visit_id and membership_id=p_membership_id
 order by created_at desc,operation_id desc limit 1;
 if p_source_id is not null then
   if latest.operation_id is distinct from p_source_id or not (
     latest.state in ('failed','unknown') or (latest.state='sending' and latest.lease_until<=clock_timestamp())
   ) then raise exception 'dispatch_retry_unavailable' using errcode='PT409'; end if;
   if (latest.state='unknown' or latest.state='sending') and p_confirm_unknown is distinct from true then
     raise exception 'dispatch_confirmation_required' using errcode='PT409';
   end if;
 elsif latest.state in ('failed','unknown','queued','sending') then
   raise exception 'dispatch_use_existing_status' using errcode='PT409';
 end if;
 if exists(select 1 from hvac_private.visit_dispatch_mail where organization_id=p_organization_id
   and visit_id=p_visit_id and membership_id=p_membership_id and created_at>now()-interval '60 seconds')
   or (select count(*) from hvac_private.visit_dispatch_mail where organization_id=p_organization_id
     and actor_id=actor and created_at>now()-interval '60 seconds')>=5
   or (select count(*) from hvac_private.visit_dispatch_mail where organization_id=p_organization_id
     and created_at>now()-interval '60 seconds')>=10 then
   raise exception 'dispatch_cooldown' using errcode='PT409';
 end if;
 insert into hvac_private.visit_dispatch_mail(operation_id,organization_id,visit_id,membership_id,actor_id,retry_of)
 values(p_operation_id,p_organization_id,p_visit_id,p_membership_id,actor,p_source_id);
 return p_operation_id;
end $$;

create or replace function public.queue_visit_dispatch(p_organization_id uuid,p_visit_id uuid,p_membership_id uuid,p_operation_id uuid)
returns uuid language sql security definer set search_path='' as $$
 select hvac_private.enqueue_visit_dispatch(p_organization_id,p_visit_id,p_membership_id,p_operation_id,null,false);
$$;

create function public.retry_visit_dispatch(p_organization_id uuid,p_visit_id uuid,p_membership_id uuid,p_operation_id uuid,p_source_id uuid,p_confirm_unknown boolean)
returns uuid language plpgsql security definer set search_path='' as $$
begin
 if p_source_id is null then raise exception 'dispatch_retry_unavailable' using errcode='22023'; end if;
 return hvac_private.enqueue_visit_dispatch(p_organization_id,p_visit_id,p_membership_id,p_operation_id,p_source_id,p_confirm_unknown);
end $$;

create function public.visit_dispatch_status(p_organization_id uuid,p_visit_id uuid)
returns table(operation_id uuid,membership_id uuid,state text,attempts integer,created_at timestamptz,retry_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
begin
 perform hvac_private.require_verified_actor();
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then
   raise exception 'dispatch_denied' using errcode='42501';
 end if;
 return query
 select distinct on (d.membership_id) d.operation_id,d.membership_id,
  case when d.state='sending' and d.lease_until<=now() then 'unknown'
    when d.state='queued' and (d.created_at<=now()-interval '30 minutes'
      or not exists(select 1 from hvac_private.visit_dispatch_pilots p where p.organization_id=d.organization_id)
      or not exists(select 1 from hvac_private.dispatch_recipient(d.organization_id,d.visit_id,d.membership_id))) then 'expired'
    else d.state end,
  d.attempts,d.created_at,
  case when d.state='queued' and d.attempts>0 then d.available_at end
 from hvac_private.visit_dispatch_mail d
 where d.organization_id=p_organization_id and d.visit_id=p_visit_id
 order by d.membership_id,d.created_at desc,d.operation_id desc;
end $$;

create or replace function public.visit_dispatch_recipients(p_organization_id uuid,p_visit_id uuid)
returns table(membership_id uuid,email text) language plpgsql stable security definer set search_path='' as $$
begin
 perform hvac_private.require_verified_actor();
 if not hvac_private.has_workspace_role(p_organization_id,array['owner','coordinator']) then
   raise exception 'dispatch_denied' using errcode='42501';
 end if;
 return query select a.membership_id,r.email from public.visit_assignees a
 cross join lateral hvac_private.dispatch_recipient(p_organization_id,p_visit_id,a.membership_id) r
 where a.organization_id=p_organization_id and a.visit_id=p_visit_id and exists(select 1 from hvac_private.visit_dispatch_pilots where organization_id=p_organization_id) order by r.email;
end $$;

revoke all on function hvac_private.enqueue_visit_dispatch(uuid,uuid,uuid,uuid,uuid,boolean),
 public.retry_visit_dispatch(uuid,uuid,uuid,uuid,uuid,boolean), public.visit_dispatch_status(uuid,uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.retry_visit_dispatch(uuid,uuid,uuid,uuid,uuid,boolean),public.visit_dispatch_status(uuid,uuid) to authenticated;
reset role;
revoke create on schema public,hvac_private from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;

create or replace function hvac_mail.claim_visit_dispatch() returns jsonb
language plpgsql security definer set search_path='' as $$
declare job hvac_private.visit_dispatch_mail;
begin
 update hvac_private.visit_dispatch_mail set state='unknown',lease=null,lease_until=null,finished_at=clock_timestamp()
 where state='sending' and lease_until<=clock_timestamp();
 update hvac_private.visit_dispatch_mail set state='expired',finished_at=clock_timestamp()
 where state='queued' and (created_at<=clock_timestamp()-interval '30 minutes'
   or not exists(select 1 from hvac_private.visit_dispatch_pilots p where p.organization_id=visit_dispatch_mail.organization_id)
   or not exists(select 1 from hvac_private.dispatch_recipient(organization_id,visit_id,membership_id)));
 select * into job from hvac_private.visit_dispatch_mail
 where state='queued' and available_at<=clock_timestamp() and attempts<3 order by available_at,created_at,operation_id limit 1 for update skip locked;
 if not found then return null; end if;
 update hvac_private.visit_dispatch_mail set state='sending',lease=gen_random_uuid(),
   lease_until=clock_timestamp()+interval '2 minutes',attempts=attempts+1
 where operation_id=job.operation_id returning lease into job.lease;
 return jsonb_build_object('id',job.operation_id,'lease',job.lease);
end $$;

create or replace function hvac_mail.prepare_visit_dispatch(target uuid,claim uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare org uuid; result jsonb;
begin
 select organization_id into org from hvac_private.visit_dispatch_mail where operation_id=target and lease=claim and state='sending';
 if not found then return null; end if;
 perform 1 from public.organizations where id=org for update;
 select jsonb_build_object('email',r.email,'company',r.company,'visitId',d.visit_id)
 into result from hvac_private.visit_dispatch_mail d
 cross join lateral hvac_private.dispatch_recipient(org,d.visit_id,d.membership_id) r
 join hvac_private.visit_dispatch_pilots p on p.organization_id=d.organization_id
 where d.operation_id=target and d.lease=claim and d.state='sending'
   and d.lease_until>clock_timestamp() and d.created_at>clock_timestamp()-interval '30 minutes'
 for update of d;
 if result is null then
   update hvac_private.visit_dispatch_mail set state='expired',lease=null,lease_until=null,finished_at=clock_timestamp()
   where operation_id=target and lease=claim and state='sending' and lease_until>clock_timestamp();
 end if;
 return result;
end $$;

create or replace function hvac_mail.finish_visit_dispatch(target uuid,claim uuid,outcome text,reference text) returns text
language plpgsql security definer set search_path='' as $$
declare job hvac_private.visit_dispatch_mail; next_attempt timestamptz;
begin
 if outcome is null or outcome not in ('accepted','failed','unknown','retry') then
   raise exception 'invalid_mail_outcome' using errcode='22023';
 end if;
 select * into job from hvac_private.visit_dispatch_mail
 where operation_id=target and state='sending' and lease=claim and lease_until>clock_timestamp() for update;
 if not found then return 'lease_lost'; end if;
 if outcome='retry' then
   next_attempt:=clock_timestamp()+make_interval(secs=>10*job.attempts);
   if not exists(select 1 from hvac_private.dispatch_recipient(job.organization_id,job.visit_id,job.membership_id))
      or not exists(select 1 from hvac_private.visit_dispatch_pilots where organization_id=job.organization_id) then
     outcome:='expired';
   elsif job.attempts<3 and next_attempt<job.created_at+interval '30 minutes' then
     update hvac_private.visit_dispatch_mail set state='queued',available_at=next_attempt,lease=null,lease_until=null
     where operation_id=target;
     return 'queued';
   else
     outcome:='failed';
   end if;
 end if;
 update hvac_private.visit_dispatch_mail set state=outcome,lease=null,lease_until=null,finished_at=clock_timestamp(),
   provider_reference=case when outcome='accepted' then left(reference,255) end
 where operation_id=target;
 return outcome;
end $$;

create function hvac_private.stop_stale_visit_dispatch() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='visits' then
   update hvac_private.visit_dispatch_mail set state='expired',finished_at=clock_timestamp()
   where organization_id=new.organization_id and visit_id=new.id and state='queued';
 elsif not exists(select 1 from public.visit_assignees a where a.organization_id=old.organization_id
   and a.visit_id=old.visit_id and a.membership_id=old.membership_id) then
   update hvac_private.visit_dispatch_mail set state='expired',finished_at=clock_timestamp()
   where organization_id=old.organization_id and visit_id=old.visit_id and membership_id=old.membership_id and state='queued';
 end if;
 return null;
end $$;
revoke all on function hvac_private.stop_stale_visit_dispatch() from public,anon,authenticated,service_role;
create trigger stop_cancelled_visit_dispatch after update of status on public.visits
 for each row when (new.status='cancelled' and old.status is distinct from new.status)
 execute function hvac_private.stop_stale_visit_dispatch();
-- Reassignment replaces the entire set in one transaction. Check the final set.
create constraint trigger stop_removed_assignee_dispatch after delete on public.visit_assignees
 deferrable initially deferred for each row execute function hvac_private.stop_stale_visit_dispatch();
