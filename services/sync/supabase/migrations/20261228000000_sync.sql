-- Folio sync, server side. It stores sealed records and sealed file parts and can read neither.
-- Clients reach it only through the functions below. The tables have row level security and no policy, and no role
-- a client can hold has any right on them, so a mistake in one layer does not open the other.
-- Design: docs/13-ACCOUNT-SYNC.md

create schema folio;
revoke all on schema folio from public;

create table folio.libraries (
  user_id uuid primary key references auth.users (id) on delete cascade,
  -- A new value after a reset tells every device that what it knew about the server is void.
  library uuid not null unique default gen_random_uuid(),
  key_id text not null check (key_id ~ '^[0-9a-f]{16}$'),
  wrapped_key text not null check (length(wrapped_key) <= 200),
  -- Highest version given out. Raised under a row lock, so versions become visible in order and no pull skips one.
  version bigint not null default 0,
  record_count integer not null default 0,
  record_bytes bigint not null default 0,
  created_at timestamptz not null default now()
);

create table folio.records (
  user_id uuid not null references folio.libraries (user_id) on delete cascade,
  key text not null check (key ~ '^[0-9a-f]{64}$'),
  version bigint not null,
  body text not null check (length(body) <= 1500000),
  primary key (user_id, key)
);
create unique index records_by_version on folio.records (user_id, version);

alter table folio.libraries enable row level security;
alter table folio.records enable row level security;
revoke all on all tables in schema folio from public, anon, authenticated;

create function folio.me() returns uuid language plpgsql stable set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'not signed in' using errcode = '28000'; end if;
  return auth.uid();
end $$;

-- Null when this account has no library yet, that is, when sync was never turned on.
create function public.sync_open() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('library', library, 'keyId', key_id, 'wrappedKey', wrapped_key, 'version', version,
                            'records', record_count, 'bytes', record_bytes)
  from folio.libraries where user_id = folio.me()
$$;

-- The first device wins; a second one that tries at the same moment gets the first one's key back.
create function public.sync_create(p_key_id text, p_wrapped_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  insert into folio.libraries (user_id, key_id, wrapped_key) values (folio.me(), p_key_id, p_wrapped_key)
  on conflict (user_id) do nothing;
  return public.sync_open();
end $$;

-- A new recovery code for the same library key.
create function public.sync_rewrap(p_library uuid, p_wrapped_key text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update folio.libraries set wrapped_key = p_wrapped_key where user_id = folio.me() and library = p_library;
  if not found then raise exception 'library changed' using errcode = 'PT409'; end if;
end $$;

-- p_changes: [{key, base, body}]. A change is accepted when `base` is the version it was made from (0: new record).
-- Each change succeeds or fails alone. Sending an accepted change again is harmless.
create function public.sync_push(p_library uuid, p_changes jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := folio.me();
  lib folio.libraries;
  change jsonb;
  old folio.records;
  results jsonb := '[]';
begin
  if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes) > 500 then
    raise exception 'at most 500 changes' using errcode = 'PT413';
  end if;
  select * into lib from folio.libraries where user_id = me and library = p_library for update;
  if not found then raise exception 'library changed' using errcode = 'PT409'; end if;

  for change in select value from jsonb_array_elements(p_changes) loop
    old := null;
    select * into old from folio.records where user_id = me and key = change ->> 'key';
    if old.body is not null and old.body = change ->> 'body' then
      results := results || jsonb_build_object('key', old.key, 'ok', true, 'version', old.version);
    elsif coalesce(old.version, 0) <> (change ->> 'base')::bigint then
      results := results || jsonb_build_object('key', change ->> 'key', 'ok', false, 'version', coalesce(old.version, 0));
    else
      lib.version := lib.version + 1;
      lib.record_count := lib.record_count + case when old.key is null then 1 else 0 end;
      lib.record_bytes := lib.record_bytes + length(change ->> 'body') - coalesce(length(old.body), 0);
      insert into folio.records (user_id, key, version, body) values (me, change ->> 'key', lib.version, change ->> 'body')
      on conflict (user_id, key) do update set version = excluded.version, body = excluded.body;
      results := results || jsonb_build_object('key', change ->> 'key', 'ok', true, 'version', lib.version);
    end if;
  end loop;

  -- Proposed limits, see the decisions in docs/13-ACCOUNT-SYNC.md.
  if lib.record_count > 200000 or lib.record_bytes > 200 * 1024 * 1024 then
    raise exception 'library full' using errcode = 'PT507';
  end if;
  update folio.libraries set version = lib.version, record_count = lib.record_count, record_bytes = lib.record_bytes
  where user_id = me;
  return results;
end $$;

-- Newest state of every record changed after `p_after`, in order, at most about 4 MB at a time.
create function public.sync_pull(p_library uuid, p_after bigint, p_limit integer default 500) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := folio.me();
  lib folio.libraries;
  items jsonb;
  last bigint;
begin
  select * into lib from folio.libraries where user_id = me and library = p_library;
  if not found then raise exception 'library changed' using errcode = 'PT409'; end if;
  select jsonb_agg(jsonb_build_object('key', key, 'version', version, 'body', body) order by version), max(version)
  into items, last
  from (
    select key, version, body, sum(length(body)) over (order by version) as total, row_number() over (order by version) as n
    from (
      select r.key, r.version, r.body from folio.records r where r.user_id = me and r.version > p_after
      order by r.version limit least(greatest(p_limit, 1), 500)
    ) page
  ) sized
  where n = 1 or total <= 4000000;
  return jsonb_build_object(
    'items', coalesce(items, '[]'), 'version', lib.version,
    'more', exists (select 1 from folio.records r where r.user_id = me and r.version > coalesce(last, p_after)));
end $$;

-- Files. Name: <user id>/<hidden name, 64 hex>/<part>. A part never changes, so there is no update policy.
insert into storage.buckets (id, name, public, file_size_limit) values ('library', 'library', false, 4 * 1024 * 1024 + 28);

create function folio.is_my_file(p_bucket text, p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_bucket = 'library' and auth.uid() is not null
     and p_name ~ ('^' || auth.uid()::text || '/[0-9a-f]{64}/[0-9]{1,5}$')
$$;
create function folio.has_room() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from folio.libraries where user_id = auth.uid())
     and coalesce((select sum((metadata ->> 'size')::bigint) from storage.objects
                   where bucket_id = 'library' and name like auth.uid()::text || '/%'), 0) < 5::bigint * 1024 * 1024 * 1024
$$;

create policy "own book files: read" on storage.objects for select to authenticated
  using ((select auth.uid()) is not null and folio.is_my_file(bucket_id, name));
create policy "own book files: add" on storage.objects for insert to authenticated
  with check (folio.is_my_file(bucket_id, name) and folio.has_room());
create policy "own book files: delete" on storage.objects for delete to authenticated
  using ((select auth.uid()) is not null and folio.is_my_file(bucket_id, name));

create function folio.refuse_while_files_remain(me uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if exists (select 1 from storage.objects where bucket_id = 'library' and name like me::text || '/%') then
    raise exception 'files remain' using errcode = 'PT409';
  end if;
end $$;

-- Forgotten code, or "remove my library from the cloud". Files go first, through the storage API: deleting their rows
-- here would leave the bytes behind.
create function public.sync_reset(p_library uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform folio.refuse_while_files_remain(folio.me());
  delete from folio.libraries where user_id = folio.me() and library = p_library;
end $$;

-- Removes the account and, by cascade, everything that belongs to it.
create function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform folio.refuse_while_files_remain(folio.me());
  delete from auth.users where id = folio.me();
end $$;

revoke all on all functions in schema folio from public, anon, authenticated;
grant usage on schema folio to authenticated;
grant execute on function folio.is_my_file(text, text), folio.has_room() to authenticated;
revoke all on function public.sync_open(), public.sync_create(text, text), public.sync_rewrap(uuid, text), public.sync_push(uuid, jsonb),
  public.sync_pull(uuid, bigint, integer), public.sync_reset(uuid), public.delete_account() from public, anon;
grant execute on function public.sync_open(), public.sync_create(text, text), public.sync_rewrap(uuid, text), public.sync_push(uuid, jsonb),
  public.sync_pull(uuid, bigint, integer), public.sync_reset(uuid), public.delete_account() to authenticated;
