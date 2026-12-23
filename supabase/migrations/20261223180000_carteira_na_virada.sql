-- Só na virada de 2026 para 2027: quem quiser começa janeiro com as ações que tinha no fim do ensaio,
-- compradas pelo primeiro preço do primeiro pregão, com o dinheiro novo.
alter table public.profiles add column carry boolean; -- pediu para levar a carteira
alter table public.orders add column carry boolean; -- true: espera o cálculo da proporção; false: já calculada

create function public.set_carry(p_on boolean) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me();
begin
  if not p.plays then raise exception 'Sua conta é só de administração.'; end if;
  if not app.rehearsal() then raise exception 'Esta escolha só existiu na virada do ensaio.'; end if;
  update public.profiles set carry = coalesce(p_on, false) where id = p.id;
end $$;
revoke all on function public.set_carry(boolean) from public, anon, authenticated;
grant execute on function public.set_carry(boolean) to authenticated;

-- Espera todas as ações da pessoa abrirem. Se custarem mais que o caixa, reduz todas na mesma proporção.
-- Ação sem negócio na primeira hora entra na conta pela última cotação, para não travar as outras.
create function app.release_carry() returns void language plpgsql as $$
declare u uuid; missing int; seen int; total numeric; f numeric;
begin
  for u in select distinct user_id from public.orders where status = 'open' and carry and app.now() >= valid_from loop
    perform 1 from public.profiles where id = u for update;
    select count(*) filter (where k.price is null), count(k.price), sum(o.qty * coalesce(k.price, q.price)) into missing, seen, total
      from public.orders o left join public.quotes q using (ticker)
        left join lateral (select price from public.ticks t where t.ticker = o.ticker and t.market_time >= o.valid_from order by market_time limit 1) k on true
      where o.user_id = u and o.status = 'open' and o.carry;
    continue when seen = 0 or (missing > 0 and app.now() < (select max(valid_from) from public.orders where user_id = u and status = 'open' and carry) + interval '1 hour');
    f := least(1, app.cash(u) / total);
    update public.orders set status = 'rejected', closed_at = app.now(), note = 'Carteira de dezembro: não coube no caixa'
      where user_id = u and status = 'open' and carry and floor(qty * f) < 1;
    update public.orders set carry = false, qty = floor(qty * f),
        note = 'Carteira de dezembro' || case when floor(qty * f) < qty then ', reduzida de ' || qty || ' para ' || floor(qty * f) else '' end
      where user_id = u and status = 'open' and carry;
  end loop;
end $$;

create or replace function app.process_orders() returns int language plpgsql as $$
declare
  o record; n int := 0; q int; have bigint; money numeric; tid bigint; d date;
  delay interval := make_interval(mins => (select order_delay_minutes from public.settings));
begin
  perform app.release_carry();
  loop
    select ord.*, t.market_time as at, t.price as px into o
    from public.orders ord cross join lateral (
      select market_time, price from public.ticks tk
      where tk.ticker = ord.ticker and tk.market_time > ord.created_at and tk.market_time >= coalesce(ord.valid_from, ord.created_at)
        and (ord.cancel_requested_at is null or tk.market_time <= ord.cancel_requested_at)
        and (ord.kind = 'market' or (ord.side = 'buy' and tk.price <= ord.limit_price)
                                 or (ord.side = 'sell' and tk.price >= ord.limit_price))
      order by market_time limit 1) t
    where ord.status = 'open' and ord.carry is not true and ord.created_at <= app.now() - delay
    order by t.market_time, ord.created_at, ord.id limit 1;
    exit when not found;

    perform 1 from public.profiles where id = o.user_id for update;
    d := app.sp_date(o.at);
    if o.side = 'buy' then
      money := app.cash(o.user_id);
      q := least(o.qty, greatest(0, floor(money / o.px)));
    else
      select coalesce((select qty from public.positions where user_id = o.user_id and ticker = o.ticker), 0) into have;
      q := least(o.qty, have);
    end if;

    if q = 0 then
      update public.orders set status = 'rejected', closed_at = app.now(),
        note = case when side = 'buy' then 'Caixa insuficiente na execução' else 'Sem ações na execução' end
      where id = o.id;
      continue;
    end if;

    insert into public.trades(order_id, user_id, ticker, side, qty, price, traded_at, date)
      values (o.id, o.user_id, o.ticker, o.side, q, o.px, o.at, d) returning id into tid;
    insert into public.ledger(user_id, date, kind, amount, detail, trade_id)
      values (o.user_id, d, case o.side when 'buy' then 'compra' else 'venda' end,
              case o.side when 'buy' then -1 else 1 end * q * o.px, q || ' ' || o.ticker, tid);
    perform app.rebuild_position(o.user_id, o.ticker);
    update public.orders set status = 'filled', closed_at = app.now(),
      note = case when q < o.qty then 'Executada em parte: ' || q || ' de ' || o.qty when o.carry is not null then o.note end
    where id = o.id;
    n := n + 1;
  end loop;

  update public.orders ord set status = 'canceled', closed_at = app.now()
  where status = 'open' and cancel_requested_at is not null
    and (app.now() > cancel_requested_at + interval '60 minutes'
      or exists (select 1 from public.ticks t where t.ticker = ord.ticker and t.market_time > ord.cancel_requested_at));

  update public.orders set status = 'expired', closed_at = app.now(), note = 'Sem negócio no pregão'
  where status = 'open' and kind = 'market'
    -- só expira depois de passar um pregão inteiro em que ela já valia
    and exists (select 1 from generate_series(app.sp_date(coalesce(valid_from, created_at)), app.today() - 1, interval '1 day') g where app.is_session(g::date));
  return n;
end $$;

create or replace function app.apply_event(p_id bigint) returns void language plpgsql as $$
declare e record; h record; new_qty bigint; d date; ref numeric;
begin
  select * into e from public.corporate_events where id = p_id for update;
  if e.ignored or e.applied_at is not null or e.ex_date > app.today() then return; end if;
  d := app.effective_date(e.ex_date);
  for h in select id as user_id, app.holding(id, e.ticker, e.ex_date - 1) qty from public.profiles where joined_on is not null loop
    continue when h.qty <= 0;
    if e.kind = 'provento' then
      insert into public.ledger(user_id, date, kind, amount, detail, event_id)
        values (h.user_id, d, 'provento', h.qty * e.value, h.qty || ' ' || e.ticker, e.id);
    else
      new_qty := floor(h.qty * e.value);
      insert into public.trades(user_id, ticker, side, qty, price, traded_at, date, event_id)
        values (h.user_id, e.ticker, 'split', new_qty - h.qty, 0, app.now(), d, e.id);
      select price / e.value into ref from public.daily_prices where ticker = e.ticker and date < e.ex_date order by date desc limit 1;
      if h.qty * e.value > new_qty and ref is not null then
        insert into public.ledger(user_id, date, kind, amount, detail, event_id)
          values (h.user_id, d, 'fracao', (h.qty * e.value - new_qty) * ref, 'Fração de ' || e.ticker, e.id);
      end if;
      perform app.rebuild_position(h.user_id, e.ticker);
    end if;
  end loop;
  if e.kind = 'split' then
    -- a carteira de dezembro acompanha o desdobramento; as outras ordens abertas caem
    update public.orders set qty = floor(qty * e.value) where status = 'open' and carry and ticker = e.ticker
      and app.sp_date(created_at) < e.ex_date and floor(qty * e.value) >= 1;
    update public.orders set status = 'canceled', closed_at = app.now(), note = 'Desdobramento ou grupamento do ativo'
      where status = 'open' and ticker = e.ticker and app.sp_date(created_at) < e.ex_date and (carry is not true or floor(qty * e.value) < 1);
  end if;
  update public.corporate_events set applied_at = app.now() where id = e.id;
end $$;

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
      select ticker from public.positions union select ticker from public.trades where not voided and date >= t - 30
      union select ticker from public.orders where status = 'open' and carry) x;
  end if;
  ibov := (c.ibov_checked_at is null or c.ibov_checked_at < app.now() - interval '14 minutes')
    and (live or not exists (select 1 from public.ibov where date < s.start_date));
  select max(date) into last from public.cdi;
  if (last is null or last < t - 1) and (c.cdi_checked_at is null or c.cdi_checked_at < app.now() - interval '30 minutes') then
    cdi_from := coalesce(last + 1, s.start_date);
  end if;
  return jsonb_build_object('quotes', quotes, 'events', events, 'cdi_from', cdi_from, 'ibov', ibov, 'today', t, 'source', s.quote_source);
end $$;

create or replace function app.restart(p_start date) returns text language plpgsql as $$
declare basket jsonb; u uuid; t text;
begin
  perform pg_advisory_xact_lock(4242);
  perform app.save_backup();
  -- virada do ensaio: guarda as ações de quem pediu para levar a carteira
  if app.rehearsal() and p_start >= '2027-01-01' then
    select jsonb_agg(jsonb_build_object('u', x.user_id, 't', x.ticker, 'q', x.qty)) into basket from public.positions x
      join public.profiles pr on pr.id = x.user_id and pr.carry and pr.status = 'approved' join public.assets a on a.ticker = x.ticker and a.active;
  end if;
  foreach t in array array['results','closings','payments','snapshots','ledger','trades','orders','positions','corporate_events','cdi','ticks'] loop
    execute format('delete from public.%I where true', t);
  end loop;
  -- o torneio sempre termina no fim do ano em que começa
  update public.settings set start_date = p_start, end_date = make_date(extract(year from p_start)::int, 12, 31) where id = 1;
  update public.profiles set joined_on = null where joined_on is not null;
  update app.config set cdi_checked_at = null, events_checked_at = null, ibov_checked_at = null where id = 1;
  for u in select id from public.profiles where status = 'approved' loop perform app.approve(u); end loop;
  -- compra tudo de novo no primeiro pregão, como ordens agendadas
  insert into public.orders(user_id, ticker, side, kind, qty, created_at, valid_from, carry, note)
    select (x->>'u')::uuid, x->>'t', 'buy', 'market', (x->>'q')::int, app.now(), app.next_open(), true, 'Carteira de dezembro'
    from jsonb_array_elements(coalesce(basket, '[]')) x order by x->>'u', x->>'t';
  if p_start >= '2027-01-01' then update public.profiles set carry = null where carry is not null; end if;
  perform app.log(null, 'torneio_reiniciado', jsonb_build_object('inicio', p_start));
  return 'ok';
end $$;

revoke all on all functions in schema app from public;
