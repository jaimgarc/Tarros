-- =====================================================================
-- Tarros de notas  -  database schema for Supabase (PostgreSQL)
-- Run this ONCE in: Supabase dashboard > SQL Editor > New query > Run
-- =====================================================================

-- ---------- Tables ----------------------------------------------------

-- One row per note. The text is stored ENCRYPTED (ciphertext) - the
-- database and its owner never see the readable text.
create table public.notes (
  id          uuid primary key default gen_random_uuid(),
  owner       uuid not null default auth.uid()
                references auth.users(id) on delete cascade,
  ciphertext  text not null check (length(ciphertext) < 6000),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- Which jar(s) a note is in. jar 1 = "Día", jar 2 = "Tarde/Noche".
-- A note in both jars has two rows here but is still ONE note.
create table public.note_jars (
  note_id  uuid not null references public.notes(id) on delete cascade,
  jar      smallint not null check (jar in (1, 2)),
  primary key (note_id, jar)
);

-- The (single) draw in progress. A row exists from the moment someone
-- requests a draw until it is finished/dismissed, so there is no history.
create table public.draws (
  id                 uuid primary key default gen_random_uuid(),
  jar                smallint not null check (jar in (1, 2)),
  requested_by       uuid not null references auth.users(id) on delete cascade,
  requested_by_name  text not null,
  status             text not null default 'pending'
                       constraint draws_status_check
                       check (status in ('pending', 'approved', 'kept', 'returned', 'declined')),
  note_id            uuid references public.notes(id) on delete set null,  -- the drawn note
  note_ciphertext    text,                      -- filled in when approved
  decided_by         uuid references auth.users(id) on delete set null,  -- who answered first
  dismissed_by       uuid[] not null default '{}',
  created_at         timestamptz not null default now(),
  resolved_at        timestamptz
);

-- Only ONE draw can exist at any time (enforced by the database itself).
create unique index draws_only_one on public.draws ((true));

-- Small table used to check that both phones typed the same shared
-- passphrase (it stores an encrypted constant, never the passphrase).
create table public.keycheck (
  id          int primary key default 1 check (id = 1),
  ciphertext  text not null
);

-- ---------- Row Level Security ---------------------------------------

alter table public.notes     enable row level security;
alter table public.note_jars enable row level security;
alter table public.draws     enable row level security;
alter table public.keycheck  enable row level security;

-- ---------- Table permissions ----------------------------------------
-- Explicit grants, so the app works whatever you chose for "Grant API access
-- to new tables automatically" when creating the project. Row Level Security
-- (below) still decides which ROWS each person may touch.
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.notes     to authenticated;
grant select, insert, update, delete on public.note_jars to authenticated;
grant select                         on public.draws     to authenticated;
grant select, insert                 on public.keycheck  to authenticated;

-- Notes: you can only see and change YOUR OWN notes.
create policy notes_own on public.notes
  for all to authenticated
  using (owner = auth.uid())
  with check (owner = auth.uid());

-- Jar links: only for your own notes.
create policy note_jars_own on public.note_jars
  for all to authenticated
  using (exists (select 1 from public.notes n
                 where n.id = note_id and n.owner = auth.uid()))
  with check (exists (select 1 from public.notes n
                      where n.id = note_id and n.owner = auth.uid()));

-- Draws: both users can read the current draw, but cannot write it directly.
-- All changes go through the functions below.
create policy draws_read on public.draws
  for select to authenticated using (true);

-- Key check: readable by both; it can be created once and never changed.
create policy keycheck_read on public.keycheck
  for select to authenticated using (true);
create policy keycheck_insert on public.keycheck
  for insert to authenticated with check (true);

-- ---------- Draw functions -------------------------------------------
-- These run with elevated rights (security definer) because the draw has
-- to pick a random note among BOTH users' notes, including notes the
-- caller is not allowed to read. The caller only ever gets back the one
-- drawn (still encrypted) note, and only after the other user approved.

-- 1) Ask to draw a note from a jar.
create or replace function public.request_draw(p_jar smallint)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id   uuid;
  v_name text;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if p_jar not in (1, 2) then raise exception 'invalid_jar'; end if;
  if exists (select 1 from public.draws) then raise exception 'draw_in_progress'; end if;
  if not exists (select 1 from public.note_jars where jar = p_jar) then
    raise exception 'jar_empty';
  end if;

  select initcap(split_part(email, '@', 1)) into v_name
    from auth.users where id = auth.uid();

  insert into public.draws (jar, requested_by, requested_by_name)
  values (p_jar, auth.uid(), coalesce(v_name, '?'))
  returning id into v_id;

  return v_id;
end;
$$;

-- 2) The OTHER user approves or declines. Approving only PICKS the note;
--    nothing is deleted yet. Returns 'approved', 'declined' or 'empty'.
create or replace function public.respond_draw(p_id uuid, p_approve boolean)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  d        public.draws%rowtype;
  v_note   uuid;
  v_cipher text;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into d from public.draws where id = p_id for update;
  if not found then raise exception 'draw_not_found'; end if;
  if d.status <> 'pending' then raise exception 'draw_not_pending'; end if;
  if d.requested_by = auth.uid() then raise exception 'cannot_respond_own_request'; end if;

  if not p_approve then
    update public.draws set status = 'declined', resolved_at = now() where id = p_id;
    return 'declined';
  end if;

  -- Pick one note at random from the jar; every note has the same chance.
  select nj.note_id into v_note
    from public.note_jars nj
   where nj.jar = d.jar
   order by random()
   limit 1;

  if v_note is null then
    delete from public.draws where id = p_id;     -- jar became empty
    return 'empty';
  end if;

  select ciphertext into v_cipher from public.notes where id = v_note;

  update public.draws
     set status = 'approved', note_id = v_note, note_ciphertext = v_cipher, resolved_at = now()
   where id = p_id;

  return 'approved';
end;
$$;

-- 3) (below) decide_draw: the first user to answer accepts or puts the note back.
-- The requester can cancel a request that is still pending:
create or replace function public.cancel_draw(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  delete from public.draws
   where id = p_id and requested_by = auth.uid() and status = 'pending';
end;
$$;

create or replace function public.decide_draw(p_id uuid, p_keep boolean)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  d public.draws%rowtype;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into d from public.draws where id = p_id for update;
  if not found then raise exception 'draw_not_found'; end if;
  -- The FIRST answer decides; if the other person already answered, this fails.
  if d.status <> 'approved' then raise exception 'draw_not_approved'; end if;

  if p_keep then
    -- Accepted: remove the note ONLY from the jar it was drawn from, and delete
    -- the note itself only if it is in no other jar.
    delete from public.note_jars where note_id = d.note_id and jar = d.jar;
    if d.note_id is not null
       and not exists (select 1 from public.note_jars where note_id = d.note_id) then
      delete from public.notes where id = d.note_id;
    end if;
    update public.draws set status = 'kept', decided_by = auth.uid() where id = p_id;
    return 'kept';
  end if;

  -- Put back: the note stays in its jar and is never deleted.
  update public.draws set status = 'returned', decided_by = auth.uid() where id = p_id;
  return 'returned';
end;
$$;

-- 4) Closing the result. Only possible once the draw is settled
--    (declined, kept or returned). Deleted for good when both closed it.
create or replace function public.dismiss_draw(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  d public.draws%rowtype;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;

  select * into d from public.draws where id = p_id for update;
  if not found then return; end if;

  if d.status = 'pending' then
    raise exception 'draw_pending';
  elsif d.status = 'approved' then
    raise exception 'draw_undecided';
  elsif d.status = 'declined' then
    if d.requested_by = auth.uid() then
      delete from public.draws where id = p_id;
    end if;
  else  -- kept / returned
    if not (auth.uid() = any (d.dismissed_by)) then
      update public.draws
         set dismissed_by = array_append(dismissed_by, auth.uid())
       where id = p_id
       returning * into d;
    end if;
    if cardinality(d.dismissed_by) >= 2 then
      delete from public.draws where id = p_id;
    end if;
  end if;
end;
$$;

-- 5) Total number of notes in each jar (both people's notes together).
--    Returns only counts, never any note content.
create or replace function public.jar_counts()
returns table (jar smallint, total bigint)
language sql
stable
security definer
set search_path = public
as $$
  select j.jar::smallint, count(nj.note_id)
    from (values (1), (2)) as j(jar)
    left join public.note_jars nj on nj.jar = j.jar
   group by j.jar
   order by j.jar;
$$;

-- Only logged-in users may call these functions.
revoke all on function public.request_draw(smallint)  from public, anon;
revoke all on function public.respond_draw(uuid, boolean) from public, anon;
revoke all on function public.cancel_draw(uuid)       from public, anon;
revoke all on function public.decide_draw(uuid, boolean) from public, anon;
revoke all on function public.dismiss_draw(uuid)      from public, anon;
grant execute on function public.request_draw(smallint)      to authenticated;
grant execute on function public.respond_draw(uuid, boolean) to authenticated;
grant execute on function public.cancel_draw(uuid)           to authenticated;
grant execute on function public.decide_draw(uuid, boolean)  to authenticated;
grant execute on function public.dismiss_draw(uuid)          to authenticated;
revoke all on function public.jar_counts() from public, anon;
grant execute on function public.jar_counts() to authenticated;

-- ---------- Realtime --------------------------------------------------
-- So the other phone is told immediately when a draw is requested/answered.
alter publication supabase_realtime add table public.draws;
