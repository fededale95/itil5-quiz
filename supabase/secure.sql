-- ITIL 5 quiz: server-side checking (step 1 of 3, run after setup.sql).
--
-- The pages no longer contain the answers. They live in quiz_private.keys, which the browser cannot read.
-- The quiz and the caso call three functions:
--   quiz_start(p_quiz, p_name, p_pin)        -> { attempt }            starts an attempt (event PIN required if set)
--   quiz_answer(p_attempt, p_q, p_answer)    -> { ok, correct, ... }   checks ONE answer, once per attempt and question
--   quiz_finish(p_attempt, p_shuffled)       -> { score, total, pct }  computes the score and writes quiz_results
-- Only these functions can write quiz_results (see lockdown.sql), so scores cannot be forged.
--
-- Step 2: supabase/private/answer_keys.sql (kept on your PC, never in the repo).
-- Step 3: supabase/lockdown.sql, once the new pages are online.

create schema if not exists quiz_private;
revoke all on schema quiz_private from public, anon, authenticated;

create table if not exists quiz_private.settings (
  id                    boolean primary key default true check (id),
  pin                   text,              -- event PIN shown on the slide; null or '' = no PIN
  max_attempts_per_hour int not null default 300,
  max_pin_errors_10min  int not null default 60
);
insert into quiz_private.settings (id) values (true) on conflict do nothing;

create table if not exists quiz_private.keys (
  quiz_id     text not null,
  qkey        text not null,
  ord         int  not null,
  kind        text not null check (kind in ('pick', 'order', 'match')),
  mission     text,
  q           text not null,
  options     jsonb not null,   -- pick: option texts; order: step texts as shown; match: {labels, cards as shown}
  correct     jsonb not null,   -- pick: index; order: shown indexes in the right sequence; match: card index for each label
  explanation text,
  points      int  not null check (points > 0),
  primary key (quiz_id, qkey)
);

create table if not exists quiz_private.attempts (
  id          uuid primary key default gen_random_uuid(),
  quiz_id     text not null,
  name        text not null,
  created_at  timestamptz not null default now(),
  finished_at timestamptz,
  result_id   bigint
);
create index if not exists attempts_created_idx on quiz_private.attempts (created_at);

create table if not exists quiz_private.answers (
  attempt_id uuid not null references quiz_private.attempts (id) on delete cascade,
  qkey       text not null,
  answer     jsonb not null,
  points     int not null,
  ok         boolean not null,
  created_at timestamptz not null default now(),
  primary key (attempt_id, qkey)
);

create table if not exists quiz_private.pin_errors (at timestamptz not null default now());
create index if not exists pin_errors_at_idx on quiz_private.pin_errors (at);

revoke all on all tables in schema quiz_private from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- quiz_start
-- ---------------------------------------------------------------------------
create or replace function public.quiz_start(p_quiz text, p_name text, p_pin text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  s quiz_private.settings;
  v_id uuid;
begin
  if not exists (select 1 from quiz_private.keys k where k.quiz_id = p_quiz) then
    return jsonb_build_object('error', 'Quiz sconosciuto.');
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 80 then
    return jsonb_build_object('error', 'Scrivi il tuo nome (da 2 a 80 caratteri).');
  end if;
  select * into s from quiz_private.settings where id;
  if coalesce(s.pin, '') <> '' then
    if (select count(*) from quiz_private.pin_errors e where e.at > now() - interval '10 minutes') >= s.max_pin_errors_10min then
      return jsonb_build_object('error', 'Troppi PIN sbagliati: riprova tra qualche minuto.');
    end if;
    if upper(btrim(coalesce(p_pin, ''))) <> upper(btrim(s.pin)) then
      insert into quiz_private.pin_errors default values;
      return jsonb_build_object('error', 'PIN dell''evento non corretto: lo trovi sulla slide.', 'code', 'pin');
    end if;
  end if;
  if (select count(*) from quiz_private.attempts a where a.created_at > now() - interval '1 hour') >= s.max_attempts_per_hour then
    return jsonb_build_object('error', 'Troppi tentativi in questo momento: riprova tra poco.');
  end if;
  insert into quiz_private.attempts (quiz_id, name) values (p_quiz, v_name) returning id into v_id;
  return jsonb_build_object('attempt', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- quiz_answer: checks one answer. A question can be answered only once per attempt;
-- asking again returns the stored result, so nobody can try every option.
-- ---------------------------------------------------------------------------
create or replace function public.quiz_answer(p_attempt uuid, p_q text, p_answer jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  a quiz_private.attempts;
  k quiz_private.keys;
  prev quiz_private.answers;
  n int;
  v_pts int;
  v_ok boolean;
begin
  select * into a from quiz_private.attempts where id = p_attempt;
  if not found then return jsonb_build_object('error', 'Tentativo non trovato: ricomincia.', 'code', 'attempt'); end if;
  if a.finished_at is not null then return jsonb_build_object('error', 'Tentativo già concluso.', 'code', 'attempt'); end if;
  if a.created_at < now() - interval '3 hours' then return jsonb_build_object('error', 'Tentativo scaduto: ricomincia.', 'code', 'attempt'); end if;

  select * into k from quiz_private.keys where quiz_id = a.quiz_id and qkey = p_q;
  if not found then return jsonb_build_object('error', 'Domanda sconosciuta.'); end if;

  select * into prev from quiz_private.answers where attempt_id = a.id and qkey = k.qkey;
  if found then
    return jsonb_build_object('ok', prev.ok, 'points', prev.points, 'answer', prev.answer, 'correct', k.correct, 'explanation', k.explanation, 'repeated', true);
  end if;

  if k.kind = 'pick' then
    n := jsonb_array_length(k.options);
    if jsonb_typeof(p_answer) <> 'number' or p_answer::text !~ '^\d{1,3}$' then
      return jsonb_build_object('error', 'Risposta non valida.');
    end if;
    if p_answer::text::int >= n then
      return jsonb_build_object('error', 'Risposta non valida.');
    end if;
    v_ok := p_answer::text::int = k.correct::text::int;
    v_pts := case when v_ok then 1 else 0 end;
  else
    n := jsonb_array_length(k.correct);
    if jsonb_typeof(p_answer) <> 'array' then
      return jsonb_build_object('error', 'Risposta non valida.');
    end if;
    if jsonb_array_length(p_answer) <> n
       or exists (select 1 from jsonb_array_elements(p_answer) e
                  where case when jsonb_typeof(e) = 'number' and e::text ~ '^\d{1,3}$' then e::text::int >= n else true end)
       or (select count(distinct e::text) from jsonb_array_elements(p_answer) e) <> n then
      return jsonb_build_object('error', 'Risposta non valida.');
    end if;
    if k.kind = 'order' then
      v_ok := p_answer = k.correct;
      v_pts := case when v_ok then 1 else 0 end;
    else -- match: one point for every label with the right card
      select count(*) into v_pts
      from jsonb_array_elements(p_answer) with ordinality as x(v, i)
      join jsonb_array_elements(k.correct) with ordinality as y(v, i) using (i)
      where x.v = y.v;
      v_ok := v_pts = n;
    end if;
  end if;

  insert into quiz_private.answers (attempt_id, qkey, answer, points, ok) values (a.id, k.qkey, p_answer, v_pts, v_ok);
  return jsonb_build_object('ok', v_ok, 'points', v_pts, 'correct', k.correct, 'explanation', k.explanation);
end;
$$;

-- ---------------------------------------------------------------------------
-- quiz_finish: computes the score from the stored answers and writes quiz_results.
-- The detail rows are in the format the dashboard reads: {m, q, ok, r (given), g (right)}.
-- ---------------------------------------------------------------------------
create or replace function public.quiz_finish(p_attempt uuid, p_shuffled boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  a quiz_private.attempts;
  k record;
  r public.quiz_results;
  v_total int;
  v_score int;
  v_detail jsonb := '[]'::jsonb;
  i int;
  j int;
  n int;
begin
  select * into a from quiz_private.attempts where id = p_attempt for update;
  if not found then return jsonb_build_object('error', 'Tentativo non trovato.'); end if;
  if a.finished_at is not null then
    select * into r from public.quiz_results where id = a.result_id;
    return jsonb_build_object('score', r.score, 'total', r.total, 'pct', r.pct, 'repeated', true);
  end if;
  if exists (select 1 from quiz_private.keys k2 where k2.quiz_id = a.quiz_id
             and not exists (select 1 from quiz_private.answers x where x.attempt_id = a.id and x.qkey = k2.qkey)) then
    return jsonb_build_object('error', 'Mancano delle risposte.');
  end if;

  select sum(points) into v_total from quiz_private.keys where quiz_id = a.quiz_id;
  select coalesce(sum(points), 0) into v_score from quiz_private.answers where attempt_id = a.id;

  for k in
    select ky.*, an.answer, an.ok as aok
    from quiz_private.keys ky join quiz_private.answers an on an.attempt_id = a.id and an.qkey = ky.qkey
    where ky.quiz_id = a.quiz_id order by ky.ord
  loop
    if k.kind = 'pick' then
      v_detail := v_detail || jsonb_build_array(jsonb_build_object('m', k.mission, 'q', k.q, 'ok', k.aok,
        'r', k.options ->> (k.answer::text::int), 'g', k.options ->> (k.correct::text::int)));
    elsif k.kind = 'order' then
      v_detail := v_detail || jsonb_build_array(jsonb_build_object('m', k.mission, 'q', k.q, 'ok', k.aok,
        'r', (select string_agg(k.options ->> (e::text::int), ' → ' order by o) from jsonb_array_elements(k.answer) with ordinality as t(e, o)),
        'g', (select string_agg(k.options ->> (e::text::int), ' → ' order by o) from jsonb_array_elements(k.correct) with ordinality as t(e, o))));
    else
      n := jsonb_array_length(k.correct);
      for i in 0 .. n - 1 loop
        -- card that belongs to label i, and the label where it was placed
        select (s.o - 1)::int into j
        from jsonb_array_elements(k.answer) with ordinality as s(e, o)
        where s.e = k.correct -> i;
        v_detail := v_detail || jsonb_build_array(jsonb_build_object('m', k.mission,
          'q', k.options -> 'cards' ->> ((k.correct ->> i)::int), 'ok', j = i,
          'r', k.options -> 'labels' ->> j, 'g', k.options -> 'labels' ->> i));
      end loop;
    end if;
  end loop;

  insert into public.quiz_results (quiz_id, name, score, total, pct, shuffled, answers)
  values (a.quiz_id, a.name, v_score, v_total, round(v_score * 100.0 / v_total)::int, coalesce(p_shuffled, false), v_detail)
  returning * into r;
  update quiz_private.attempts set finished_at = now(), result_id = r.id where id = a.id;
  return jsonb_build_object('score', r.score, 'total', r.total, 'pct', r.pct);
end;
$$;

-- ---------------------------------------------------------------------------
-- quiz_open_attempts: for the dashboard only. Attempts started and never finished,
-- useful to spot someone who opens attempts just to see the solutions.
-- ---------------------------------------------------------------------------
create or replace function public.quiz_open_attempts()
returns table (quiz_id text, name text, created_at timestamptz, answered int, total int)
language sql
security definer
set search_path = ''
stable
as $$
  select a.quiz_id, a.name, a.created_at,
         (select count(*)::int from quiz_private.answers x where x.attempt_id = a.id),
         (select count(*)::int from quiz_private.keys k where k.quiz_id = a.quiz_id)
  from quiz_private.attempts a
  where a.finished_at is null
    and exists (select 1 from public.quiz_admins ad where ad.user_id = auth.uid())
  order by a.created_at desc
  limit 500;
$$;

revoke all on function public.quiz_start(text, text, text) from public;
revoke all on function public.quiz_answer(uuid, text, jsonb) from public;
revoke all on function public.quiz_finish(uuid, boolean) from public;
revoke all on function public.quiz_open_attempts() from public;
grant execute on function public.quiz_start(text, text, text) to anon, authenticated;
grant execute on function public.quiz_answer(uuid, text, jsonb) to anon, authenticated;
grant execute on function public.quiz_finish(uuid, boolean) to anon, authenticated;
grant execute on function public.quiz_open_attempts() to authenticated;

-- ---------------------------------------------------------------------------
-- Set the event PIN (case does not matter), for example:
--   update quiz_private.settings set pin = 'NEVE26';
-- Remove it with:  update quiz_private.settings set pin = null;
-- ---------------------------------------------------------------------------
