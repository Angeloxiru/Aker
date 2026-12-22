-- Ensaio em dezembro de 2026: feriados que faltavam e recomeço que também acerta o fim do torneio.
insert into public.holidays(date, name, open_at) values
  ('2026-12-24','Véspera de Natal',null), ('2026-12-25','Natal',null), ('2026-12-31','Último dia do ano',null)
  on conflict do nothing;

create or replace function app.restart(p_start date) returns text language plpgsql as $$
declare u uuid; t text;
begin
  perform pg_advisory_xact_lock(4242);
  perform app.save_backup();
  foreach t in array array['results','closings','payments','snapshots','ledger','trades','orders','positions','corporate_events','cdi','ticks'] loop
    execute format('delete from public.%I where true', t);
  end loop;
  -- o torneio sempre termina no fim do ano em que começa
  update public.settings set start_date = p_start, end_date = make_date(extract(year from p_start)::int, 12, 31) where id = 1;
  update public.profiles set joined_on = null where joined_on is not null;
  update app.config set cdi_checked_at = null, events_checked_at = null, ibov_checked_at = null where id = 1;
  for u in select id from public.profiles where status = 'approved' loop perform app.approve(u); end loop;
  perform app.log(null, 'torneio_reiniciado', jsonb_build_object('inicio', p_start));
  return 'ok';
end $$;
revoke all on function app.restart(date) from public;
