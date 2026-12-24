-- Run this ONCE in Supabase > SQL Editor (only if you already ran schema.sql before).
-- Adds the function that returns the total number of notes in each jar.
-- It returns counts only, never note content.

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

revoke all on function public.jar_counts() from public, anon;
grant execute on function public.jar_counts() to authenticated;
