-- Run after the event archive migration, on staging/test only. All fixture data rolls back.
begin;
do $$
declare
  actor uuid;
  event_id uuid := gen_random_uuid();
begin
  select id into actor from public.profiles limit 1;
  if actor is null then raise exception 'Test requires a fixture profile'; end if;
  insert into public.community_events(id, organizer_id, title, summary, overview,
    starts_at, ends_at, venue, address, city, status, archived_at, archived_by)
  values(event_id, actor, 'Archive test', 'Summary', 'Overview', now(), now() + interval '1 day',
    'Venue', 'Address', 'City', 'published', now(), actor);
  if not exists(select 1 from public.community_events where id = event_id and archived_at is not null)
    then raise exception 'Archive fields were not persisted'; end if;
  update public.community_events set archived_at = null, archived_by = null, games = '[]'::jsonb where id = event_id;
  if not exists(select 1 from public.community_events where id = event_id and archived_at is null and games = '[]'::jsonb)
    then raise exception 'Restore did not preserve the event'; end if;
  if has_schema_privilege('anon', 'event_archive_private', 'USAGE')
    or has_schema_privilege('authenticated', 'event_archive_private', 'USAGE')
    then raise exception 'Private metadata schema exposed'; end if;
  if has_table_privilege('authenticated', 'public.community_events', 'UPDATE')
    then raise exception 'Unexpected browser write permission'; end if;
end $$;
rollback;
