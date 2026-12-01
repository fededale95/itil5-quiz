-- ITIL 5 quiz: step 3 of 3, run once the new pages (server-side checking) are online.
-- From now on quiz_results can be written only by quiz_finish, which computes the score itself.

drop policy if exists "quiz can insert results" on public.quiz_results;
revoke insert on public.quiz_results from anon, authenticated;

-- Extra checks on every row (NOT VALID: older rows are not re-checked).
alter table public.quiz_results drop constraint if exists pct_matches_score;
alter table public.quiz_results add constraint pct_matches_score
  check (pct = round(score * 100.0 / total)) not valid;

alter table public.quiz_results drop constraint if exists answers_size;
alter table public.quiz_results add constraint answers_size
  check (pg_column_size(answers) < 65536) not valid;
