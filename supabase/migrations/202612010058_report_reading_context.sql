-- Select the new rendering behavior only when freezing a new revision.
create function hvac_private.mark_report_reading_context() returns trigger
language plpgsql set search_path='' as $$
begin
 new.snapshot := new.snapshot || '{"readingContextVersion":1}'::jsonb;
 return new;
end $$;

revoke all on function hvac_private.mark_report_reading_context() from public,anon,authenticated,service_role;
create trigger mark_report_reading_context
before insert on public.report_revisions
for each row execute function hvac_private.mark_report_reading_context();
