-- =====================================================================
-- Update: after a draw is approved and the note is shown to both users, the FIRST
-- person to answer decides what happens to it:
--   * Accept      -> the note is deleted from the jar it was drawn from.
--   * Put back    -> the note stays in the jar and is never deleted.
--
-- Run this ONCE in Supabase > SQL Editor (on the database you already set up).
-- Do NOT run schema.sql again.
-- =====================================================================

-- 1) New columns and statuses on the draws table
alter table public.draws
  add column if not exists note_id   uuid references public.notes(id) on delete set null,
  add column if not exists decided_by uuid references auth.users(id) on delete set null;

alter table public.draws drop constraint if exists draws_status_check;
alter table public.draws
  add constraint draws_status_check
  check (status in ('pending', 'approved', 'kept', 'returned', 'declined'));

-- A draw finished under the OLD behaviour (note already deleted) counts as accepted.
update public.draws set status = 'kept' where status = 'approved' and note_id is null;

-- 2) Approving a draw now only PICKS the note; nothing is deleted yet.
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

-- 3) Either user accepts (p_keep = true) or puts the note back (p_keep = false).
--    The first answer decides. Returns 'kept' or 'returned'.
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

revoke all on function public.decide_draw(uuid, boolean) from public, anon;
grant execute on function public.decide_draw(uuid, boolean) to authenticated;
