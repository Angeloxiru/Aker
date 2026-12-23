create or replace function public.robot_plan() returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.settings; c app.config; t date := app.today(); hh time := (app.now() at time zone 'America/Sao_Paulo')::time;
  live boolean; quotes jsonb := '[]'; events jsonb := '[]'; ibov boolean; cdi_from date; last date;
begin
  select * into s from public.settings; select * into c from app.config;
  if t < s.start_date or t > s.end_date + 15 then
    return jsonb_build_object('quotes', quotes, 'events', events, 'cdi_from', null, 'ibov', false, 'today', t, 'source', s.quote_source);
  end if;
  live := app.is_session(t) and hh between app.open_time(t) and s.market_close + interval '90 minutes';
  if live then
    select coalesce(jsonb_agg(x.ticker order by x.pri, x.ticker), '[]') into quotes from (select ticker, min(pri) pri from (
      select ticker, 1 pri from public.orders where status = 'open' -- ordens primeiro, se a cota da fonte for curta
      union all
      select p.ticker, 2 from public.positions p left join public.quotes q using (ticker)
        where q.fetched_at is null or q.fetched_at < app.now() - interval '14 minutes') y group by ticker) x;
  end if;
  if extract(isodow from t) < 6 and (c.events_checked_at is null or c.events_checked_at < app.now() - interval '6 hours') then
    -- inclui ação vendida há pouco: quem tinha na véspera da data ex recebe, mesmo que ninguém a tenha mais
    select coalesce(jsonb_agg(ticker order by ticker), '[]') into events from (
      select ticker from public.positions union select ticker from public.trades where not voided and date >= t - 30) x;
  end if;
  ibov := (c.ibov_checked_at is null or c.ibov_checked_at < app.now() - interval '14 minutes')
    and (live or not exists (select 1 from public.ibov where date < s.start_date));
  select max(date) into last from public.cdi;
  if (last is null or last < t - 1) and (c.cdi_checked_at is null or c.cdi_checked_at < app.now() - interval '30 minutes') then
    cdi_from := coalesce(last + 1, s.start_date);
  end if;
  return jsonb_build_object('quotes', quotes, 'events', events, 'cdi_from', cdi_from, 'ibov', ibov, 'today', t, 'source', s.quote_source);
end $$;
