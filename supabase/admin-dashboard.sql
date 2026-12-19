-- Uplore admin dashboard: the numbers behind getuplore.github.io/admin/
-- Run once in Supabase: SQL Editor → New query → paste all of this → Run. Safe to run again.
-- Needs the Maths tables (maths/supabase/setup.sql) and the English tables (english/supabase/setup.sql) first.
--
-- Totals only: no names, emails or learner ids leave the database.
-- Everything is worked out from what the apps already save for each learner:
--   data.progress  per lesson: a = recent first-try answers [right (1/0), day], mastered = when it was mastered
--   data.sessions  each finished practice: id (lesson), t (when), ms (how long)

create or replace function "Math_schema".admin_dashboard(days int default 7, tz text default 'UTC') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  d      int    := least(greatest(coalesce(days, 7), 1), 365);
  z      text   := coalesce((select name from pg_catalog.pg_timezone_names where name = tz limit 1), 'UTC');
  now_ms bigint := (extract(epoch from now()) * 1000)::bigint;
  since  bigint := now_ms - d::bigint * 86400000;
  prev   bigint := now_ms - 2 * d::bigint * 86400000;
  m30    bigint := now_ms - 30::bigint * 86400000;
  result jsonb;
begin
  if not "Math_schema".is_admin() then raise exception 'Only the owner can see this' using errcode = '42501'; end if;

  with
  -- Every learner in each subject (Maths keeps progress on the learner; English in its own table).
  lrn as (
    select 'maths'::text subj, l.family_id, l.id learner_id, l.data from "Math_schema".learners l where not l.deleted
    union all
    select 'english', p.family_id, p.learner_id, p.data from "English_schema".progress p
  ),
  -- Families per subject, with when they started that subject.
  fam as (
    select 'maths'::text subj, f.id family_id, f.created_at from "Math_schema".families f
    union all
    select 'english', p.family_id, min(p.created_at) from "English_schema".progress p group by p.family_id
  ),
  -- Each finished practice session.
  ses as (
    select lrn.subj, lrn.family_id, lrn.learner_id, (x->>'t')::bigint t,
           case when (x->>'ms') ~ '^[0-9]{1,12}$' then least((x->>'ms')::bigint, 3600000) else 0 end ms
    from lrn, jsonb_array_elements(case when jsonb_typeof(lrn.data->'sessions') = 'array' then lrn.data->'sessions' else '[]'::jsonb end) x
    where jsonb_typeof(x) = 'object' and (x->>'t') ~ '^[0-9]{1,15}$'
  ),
  -- Each learner's record for each lesson they have started.
  rec as (
    select lrn.subj, e.key id, e.value v,
           case when (e.value->>'mastered') ~ '^[0-9]{1,15}$' then (e.value->>'mastered')::bigint else 0 end mastered_at
    from lrn, jsonb_each(case when jsonb_typeof(lrn.data->'progress') = 'object' then lrn.data->'progress' else '{}'::jsonb end) e
    where jsonb_typeof(e.value) = 'object'
  ),
  -- First-try answers per lesson (the last 40 each learner gave).
  ans as (
    select rec.subj, rec.id, count(*) tries, count(*) filter (where a->>0 = '1') rgt
    from rec, jsonb_array_elements(case when jsonb_typeof(rec.v->'a') = 'array' then rec.v->'a' else '[]'::jsonb end) a
    where jsonb_typeof(a) = 'array'
    group by 1, 2
  ),
  subjects as (select * from (values ('all'), ('maths'), ('english')) v(subj))
  select jsonb_object_agg(s.subj, jsonb_build_object(
    -- "all" counts every Uplore family and learner once (they all live in the Maths tables).
    'families',      (select count(*) from fam where fam.subj = case s.subj when 'all' then 'maths' else s.subj end),
    'newFamilies',   (select count(*) from fam where fam.subj = case s.subj when 'all' then 'maths' else s.subj end and fam.created_at > to_timestamp(since / 1000.0)),
    'newFamiliesPrev', (select count(*) from fam where fam.subj = case s.subj when 'all' then 'maths' else s.subj end and fam.created_at > to_timestamp(prev / 1000.0) and fam.created_at <= to_timestamp(since / 1000.0)),
    'learners',      (select count(distinct (lrn.family_id, lrn.learner_id)) from lrn where s.subj in ('all', lrn.subj)),
    'active',        (select count(distinct (ses.family_id, ses.learner_id)) from ses where s.subj in ('all', ses.subj) and ses.t > since),
    'activePrev',    (select count(distinct (ses.family_id, ses.learner_id)) from ses where s.subj in ('all', ses.subj) and ses.t > prev and ses.t <= since),
    'mastered',      (select count(*) from rec where s.subj in ('all', rec.subj) and rec.mastered_at > since),
    'masteredPrev',  (select count(*) from rec where s.subj in ('all', rec.subj) and rec.mastered_at > prev and rec.mastered_at <= since),
    'practiceMs',    (select coalesce(sum(ses.ms), 0) from ses where s.subj in ('all', ses.subj) and ses.t > since),
    'practiceMsPrev',(select coalesce(sum(ses.ms), 0) from ses where s.subj in ('all', ses.subj) and ses.t > prev and ses.t <= since),
    -- Learners who practised on each of the last 30 days, by the admin's own calendar day.
    'daily',         (select coalesce(jsonb_object_agg(dd, n), '{}'::jsonb) from (
                        select to_char(to_timestamp(ses.t / 1000.0) at time zone z, 'YYYY-MM-DD') dd, count(distinct (ses.family_id, ses.learner_id)) n
                        from ses where s.subj in ('all', ses.subj) and ses.t > m30 group by 1) x),
    'byMode',        (select coalesce(jsonb_object_agg(m, n), '{}'::jsonb) from (
                        select coalesce(l.data->>'mode', 'unknown') m, count(*) n
                        from lrn left join "Math_schema".learners l on l.family_id = lrn.family_id and l.id = lrn.learner_id
                        where lrn.subj = case s.subj when 'all' then 'maths' else s.subj end group by 1) x),
    'byCountry',     (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb) from (
                        select coalesce(f.settings->>'region', 'unknown') c, count(*) n
                        from fam left join "Math_schema".families f on f.id = fam.family_id
                        where fam.subj = case s.subj when 'all' then 'maths' else s.subj end group by 1) x),
    -- Per lesson: learners who started it, learners who mastered it, first-try answers right and given.
    'lessons',       case when s.subj = 'all' then '{}'::jsonb else (select coalesce(jsonb_object_agg(x.id, jsonb_build_object('started', x.started, 'mastered', x.mastered, 'right', coalesce(ans.rgt, 0), 'tries', coalesce(ans.tries, 0))), '{}'::jsonb) from (
                        select rec.id, count(*) started, count(*) filter (where rec.mastered_at > 0) mastered
                        from rec where rec.subj = s.subj group by 1) x
                        left join ans on ans.subj = s.subj and ans.id = x.id) end
  ))
  into result from subjects s;
  return result || jsonb_build_object('days', d, 'tz', z, 'at', now());
end $$;

revoke execute on function "Math_schema".admin_dashboard(int, text) from public, anon;
grant  execute on function "Math_schema".admin_dashboard(int, text) to authenticated;
