-- Torneio Aker: motor (execução de ordens, CDI, proventos, rankings).

create function app.now() returns timestamptz language sql volatile as $$ select clock_timestamp() $$;
create function app.today() returns date language sql volatile as
  $$ select (app.now() at time zone 'America/Sao_Paulo')::date $$;
create function app.sp_date(t timestamptz) returns date language sql immutable as
  $$ select (t at time zone 'America/Sao_Paulo')::date $$;
create function app.month_of(d date) returns date language sql immutable as
  $$ select date_trunc('month', d::timestamp)::date $$;
create function app.month_end(m date) returns date language sql immutable as
  $$ select (m + interval '1 month' - interval '1 day')::date $$;

create function app.log(p_actor uuid, p_action text, p_detail jsonb) returns void language sql as
  $$ insert into public.audit(actor, action, detail) values (p_actor, p_action, p_detail) $$;

create function app.is_session(d date) returns boolean language sql stable as $$
  select extract(isodow from d) < 6
     and not exists (select 1 from public.holidays h where h.date = d and h.open_at is null) $$;

create function app.open_time(d date) returns time language sql stable as $$
  select coalesce((select open_at from public.holidays where date = d), (select market_open from public.settings)) $$;

create function app.market_is_open() returns boolean language sql volatile as $$
  select app.is_session(app.today())
     and (app.now() at time zone 'America/Sao_Paulo')::time >= app.open_time(app.today())
     and (app.now() at time zone 'America/Sao_Paulo')::time < (select market_close from public.settings)
     and app.today() between (select start_date from public.settings) and (select end_date from public.settings) $$;

create function app.month_closed(d date) returns boolean language sql stable as
  $$ select exists (select 1 from public.closings where kind = 'month' and period = app.month_of(d)) $$;

-- Data contábil: se o mês já foi fechado, o lançamento cai em hoje.
create function app.effective_date(d date) returns date language sql volatile as
  $$ select case when app.month_closed(d) then app.today() else d end $$;

create function app.cash(p_user uuid, d date default 'infinity') returns numeric language sql stable as
  $$ select coalesce(sum(amount), 0) from public.ledger where user_id = p_user and date <= d $$;

create function app.holding(p_user uuid, p_ticker text, d date) returns bigint language sql stable as $$
  select coalesce(sum(case side when 'sell' then -qty else qty end), 0)
  from public.trades where user_id = p_user and ticker = p_ticker and date <= d and not voided $$;

create function app.equity(p_user uuid, d date) returns numeric language sql stable as $$
  select app.cash(p_user, d) + coalesce((
    select sum(h.qty * p.price) from (
      select ticker, sum(case side when 'sell' then -qty else qty end) qty
      from public.trades where user_id = p_user and date <= d and not voided group by ticker
    ) h cross join lateral (
      select price from public.daily_prices dp where dp.ticker = h.ticker and dp.date <= d order by date desc limit 1
    ) p where h.qty <> 0), 0) $$;

-- Refaz a posição pelo custo médio a partir das operações.
create function app.rebuild_position(p_user uuid, p_ticker text) returns void language plpgsql as $$
declare t record; q bigint := 0; c numeric := 0;
begin
  for t in select * from public.trades where user_id = p_user and ticker = p_ticker and not voided
           order by date, (side <> 'split'), traded_at, id loop
    if t.side = 'buy' then q := q + t.qty; c := c + t.qty * t.price;
    elsif t.side = 'sell' then
      if t.qty > q then raise exception 'A carteira ficaria com quantidade negativa de %.', p_ticker; end if;
      c := c - c / q * t.qty; q := q - t.qty;
    else q := q + t.qty; end if;
  end loop;
  delete from public.positions where user_id = p_user and ticker = p_ticker;
  if q > 0 then insert into public.positions values (p_user, p_ticker, q, c / q); end if;
end $$;

-- ---------------------------------------------------------------------
-- REGRA ANTI-ANTECIPAÇÃO
-- A ordem só executa num preço que se formou na bolsa DEPOIS do envio
-- (ticks.market_time > orders.created_at). Quem viu a alta em tempo real
-- compra pelo preço já alto. O atraso da fonte de cotação não importa.
-- O cancelamento segue a mesma lógica: só vale para preços posteriores ao
-- pedido, senão daria para "espiar" o preço real e desistir.
-- ---------------------------------------------------------------------
create function app.process_orders() returns int language plpgsql as $$
declare
  o record; n int := 0; q int; have bigint; money numeric; tid bigint; d date;
  delay interval := make_interval(mins => (select order_delay_minutes from public.settings));
begin
  loop
    select ord.*, t.market_time as at, t.price as px into o
    from public.orders ord cross join lateral (
      select market_time, price from public.ticks tk
      where tk.ticker = ord.ticker and tk.market_time > ord.created_at
        and (ord.cancel_requested_at is null or tk.market_time <= ord.cancel_requested_at)
        and (ord.kind = 'market' or (ord.side = 'buy' and tk.price <= ord.limit_price)
                                 or (ord.side = 'sell' and tk.price >= ord.limit_price))
      order by market_time limit 1) t
    where ord.status = 'open' and ord.created_at <= app.now() - delay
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
      note = case when q < o.qty then 'Executada em parte: ' || q || ' de ' || o.qty end
    where id = o.id;
    n := n + 1;
  end loop;

  update public.orders ord set status = 'canceled', closed_at = app.now()
  where status = 'open' and cancel_requested_at is not null
    and (app.now() > cancel_requested_at + interval '60 minutes'
      or exists (select 1 from public.ticks t where t.ticker = ord.ticker and t.market_time > ord.cancel_requested_at));

  update public.orders set status = 'expired', closed_at = app.now(), note = 'Sem negócio depois do envio nesse pregão'
  where status = 'open' and kind = 'market' and app.sp_date(created_at) < app.today();
  return n;
end $$;

create function app.accrue_cdi() returns void language plpgsql as $$
declare c record;
begin
  for c in select * from public.cdi where not accrued and date < app.today() order by date loop
    insert into public.ledger(user_id, date, kind, amount, detail)
      select p.id, c.date, 'cdi', round(app.cash(p.id, c.date) * c.rate / 100, 6), 'CDI ' || trim_scale(c.rate) || '% a.d.'
      from public.profiles p
      where p.joined_on <= c.date and app.cash(p.id, c.date) > 0
      on conflict do nothing;
    update public.cdi set accrued = true where date = c.date;
  end loop;
end $$;

create function app.apply_event(p_id bigint) returns void language plpgsql as $$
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
      insert into public.trades(user_id, ticker, side, qty, price, traded_at, date)
        values (h.user_id, e.ticker, 'split', new_qty - h.qty, 0, app.now(), d);
      select price / e.value into ref from public.daily_prices where ticker = e.ticker and date < e.ex_date order by date desc limit 1;
      if h.qty * e.value > new_qty and ref is not null then
        insert into public.ledger(user_id, date, kind, amount, detail, event_id)
          values (h.user_id, d, 'fracao', (h.qty * e.value - new_qty) * ref, 'Fração de ' || e.ticker, e.id);
      end if;
      perform app.rebuild_position(h.user_id, e.ticker);
    end if;
  end loop;
  if e.kind = 'split' then
    update public.orders set status = 'canceled', closed_at = app.now(), note = 'Desdobramento ou grupamento do ativo'
      where status = 'open' and kind = 'limit' and ticker = e.ticker and app.sp_date(created_at) < e.ex_date;
  end if;
  update public.corporate_events set applied_at = app.now() where id = e.id;
end $$;

create function app.refresh_snapshots() returns void language sql as $$
  insert into public.snapshots(user_id, date, equity)
  select p.id, g::date, round(app.equity(p.id, g::date), 2)
  from public.profiles p, generate_series(app.today() - 10, app.today(), interval '1 day') g
  where p.joined_on <= g::date and app.is_session(g::date) and not app.month_closed(g::date)
  on conflict (user_id, date) do update set equity = excluded.equity $$;

-- Rentabilidade entre datas. Quem entrou no período parte do capital inicial.
create function app.returns(p_from date, p_to date)
returns table (user_id uuid, name text, equity_start numeric, equity_end numeric, ret numeric) language sql volatile as $$
  select x.id, x.name, x.s, x.e, round(x.e / x.s - 1, 8) from (
    select p.id, p.name,
      case when p.joined_on >= p_from then (select initial_capital from public.settings) else app.equity(p.id, p_from - 1) end s,
      app.equity(p.id, least(p_to, app.today())) e
    from public.profiles p where p.status = 'approved' and p.plays and p.joined_on <= least(p_to, app.today())
  ) x where x.s > 0 $$;

-- Empate (ex.: ninguém operou) divide a soma dos prêmios das posições empatadas.
create function app.standings(p_kind text, p_period date, p_pool numeric)
returns table (user_id uuid, name text, "position" int, equity_start numeric, equity_end numeric,
               ret numeric, eligible boolean, prize numeric) language sql volatile as $$
  with s as (select * from public.settings), r as (
    select x.* from s, lateral app.returns(
      case p_kind when 'month' then p_period else s.start_date end,
      case p_kind when 'month' then app.month_end(p_period) else s.end_date end) x
  ), e as (
    select r.*, (not s.prize_requires_payment or case p_kind
        when 'month' then exists (select 1 from public.payments p where p.user_id = r.user_id and p.month = p_period)
        else not exists (
          select 1 from public.profiles pr, generate_series(app.month_of(pr.joined_on),
              app.month_of(least(app.today(), s.end_date)), interval '1 month') g
          where pr.id = r.user_id
            and not exists (select 1 from public.payments p where p.user_id = r.user_id and p.month = g::date)) end) as elig
    from r, s
  ), k as (
    select e.*, rank() over (order by round(e.ret, 6) desc) pos,
      rank() over (partition by elig order by round(e.ret, 6) desc) epos,
      count(*) over (partition by elig, round(e.ret, 6)) ties from e
  )
  select k.user_id, k.name, k.pos::int, round(k.equity_start, 2), round(k.equity_end, 2), k.ret, k.elig,
    case when k.elig then trunc(coalesce(p_pool * (
      select sum(u.v) from s, unnest(case p_kind when 'month' then s.monthly_split else s.annual_split end) with ordinality u(v, i)
      where u.i between k.epos and k.epos + k.ties - 1) / 100 / k.ties, 0), 2) else 0 end
  from k $$;

create function app.month_pool(m date) returns numeric language sql stable as
  $$ select coalesce(sum(amount), 0) from public.payments where month = m $$;

-- Acumulado do ano: mês fechado contribui com o que sobrou; mês aberto, com a fatia reservada.
create function app.year_pool() returns numeric language sql stable as $$
  select coalesce(sum(case when c.period is not null
      then m.total - (select coalesce(sum(prize), 0) from public.results r where r.kind = 'month' and r.period = m.month)
      else round(m.total * (100 - (select sum(v) from public.settings, unnest(monthly_split) v)) / 100, 2) end), 0)
  from (select month, sum(amount) total from public.payments group by month) m
  left join public.closings c on c.kind = 'month' and c.period = m.month $$;

-- Motivo que impede fechar o mês, ou nulo se pode fechar.
create function app.close_blocker(m date) returns text language plpgsql volatile as $$
declare s public.settings; last_session date; last_cdi date;
begin
  select * into s from public.settings;
  if m < app.month_of(s.start_date) or m > app.month_of(s.end_date) then return 'Mês fora do torneio.'; end if;
  if app.month_closed(m) then return 'Mês já fechado.'; end if;
  if app.today() <= app.month_end(m) then return 'O mês ainda não terminou.'; end if;
  if m > app.month_of(s.start_date) and not app.month_closed((m - interval '1 month')::date) then return 'Feche antes o mês anterior.'; end if;
  select max(g::date) into last_session from generate_series(m, app.month_end(m), interval '1 day') g where app.is_session(g::date);
  select max(date) into last_cdi from public.cdi where accrued;
  if last_cdi is null or not (last_cdi > app.month_end(m) or (last_cdi >= last_session and app.today() >= app.month_end(m) + 5)) then
    return 'Aguardando o CDI do último dia do mês.';
  end if;
  return null;
end $$;

-- ---------- Conversa com o robô ----------
create function public.robot_check(p_secret text) returns boolean language sql security definer set search_path = '' as
  $$ select exists (select 1 from app.config where robot_secret = p_secret) $$;

create function public.robot_plan() returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.settings; c app.config; t date := app.today(); hh time := (app.now() at time zone 'America/Sao_Paulo')::time;
  live boolean; quotes jsonb := '[]'; events jsonb := '[]'; cdi_from date; last date;
begin
  select * into s from public.settings; select * into c from app.config;
  if t < s.start_date or t > s.end_date + 15 then
    return jsonb_build_object('quotes', quotes, 'events', events, 'cdi_from', null, 'today', t);
  end if;
  live := app.is_session(t) and hh between app.open_time(t) and s.market_close + interval '90 minutes';
  if live then
    select coalesce(jsonb_agg(x.ticker), '[]') into quotes from (
      select ticker from public.orders where status = 'open'
      union
      select p.ticker from public.positions p left join public.quotes q using (ticker)
        where q.fetched_at is null or q.fetched_at < app.now() - interval '14 minutes') x;
  end if;
  if extract(isodow from t) < 6 and (c.events_checked_at is null or c.events_checked_at < app.now() - interval '6 hours') then
    select coalesce(jsonb_agg(distinct ticker), '[]') into events from public.positions;
  end if;
  select max(date) into last from public.cdi;
  if (last is null or last < t - 1) and (c.cdi_checked_at is null or c.cdi_checked_at < app.now() - interval '30 minutes') then
    cdi_from := coalesce(last + 1, s.start_date);
  end if;
  return jsonb_build_object('quotes', quotes, 'events', events, 'cdi_from', cdi_from, 'today', t);
end $$;

create function app.save_quote(q jsonb) returns void language plpgsql as $$
declare mt timestamptz := to_timestamp((q->>'market_time')::numeric); px numeric := (q->>'price')::numeric;
begin
  if px is null or px <= 0 or mt > app.now() + interval '2 minutes' then return; end if;
  insert into public.assets(ticker, name) values (q->>'ticker', coalesce(q->>'name', ''))
    on conflict (ticker) do update set name = case when assets.name = '' then excluded.name else assets.name end;
  insert into public.quotes values (q->>'ticker', px, (q->>'prev_close')::numeric, mt, app.now())
    on conflict (ticker) do update set price = excluded.price, prev_close = excluded.prev_close,
      market_time = excluded.market_time, fetched_at = excluded.fetched_at
    where excluded.market_time >= quotes.market_time;
  insert into public.daily_prices values (q->>'ticker', app.sp_date(mt), px, mt)
    on conflict (ticker, date) do update set price = excluded.price, market_time = excluded.market_time
    where excluded.market_time >= daily_prices.market_time and not app.month_closed(excluded.date);
end $$;

-- Cotação buscada por um participante: só para exibir. Não gera tick, então ninguém escolhe o preço da execução.
create function public.robot_lookup(p_quote jsonb) returns void language sql security definer set search_path = '' as
  $$ select app.save_quote(p_quote) $$;

create function public.robot_asset(p_ticker text) returns jsonb language sql security definer set search_path = '' as $$
  select jsonb_build_object('active', a.active, 'fresh', coalesce(q.fetched_at > app.now() - interval '2 minutes', false))
  from public.assets a left join public.quotes q using (ticker) where a.ticker = p_ticker $$;

create function public.robot_ingest(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare q jsonb; e jsonb; r record; n int; closes time := (select market_close from public.settings);
begin
  perform pg_advisory_xact_lock(4242);
  for q in select * from jsonb_array_elements(coalesce(p->'quotes', '[]')) loop
    perform app.save_quote(q);
    insert into public.ticks(ticker, market_time, price)
      select q->>'ticker', to_timestamp((k->>0)::numeric), (k->>1)::numeric
      from jsonb_array_elements(coalesce(q->'ticks', '[]')) k
      where (k->>1)::numeric > 0 and to_timestamp((k->>0)::numeric) <= app.now()
        and app.is_session(app.sp_date(to_timestamp((k->>0)::numeric)))
        and (to_timestamp((k->>0)::numeric) at time zone 'America/Sao_Paulo')::time <= closes + interval '60 minutes'
      on conflict do nothing;
  end loop;
  for e in select * from jsonb_array_elements(coalesce(p->'events', '[]')) loop
    insert into public.corporate_events(ticker, ex_date, kind, value)
      values (e->>'ticker', (e->>'ex_date')::date, e->>'kind', (e->>'value')::numeric) on conflict do nothing;
  end loop;
  for r in select id from public.corporate_events where applied_at is null and not ignored and ex_date <= app.today()
           order by ex_date, (kind = 'provento') desc, id loop
    perform app.apply_event(r.id);
  end loop;
  insert into public.cdi(date, rate) select (x->>'date')::date, (x->>'rate')::numeric
    from jsonb_array_elements(coalesce(p->'cdi', '[]')) x
    where (x->>'date')::date >= (select start_date from public.settings) on conflict do nothing;
  n := app.process_orders();
  perform app.accrue_cdi();
  perform app.refresh_snapshots();
  delete from public.ticks where market_time < app.now() - interval '7 days';
  update app.config set last_run_at = app.now(), last_run_note = left(p->>'note', 500),
    events_checked_at = case when (p->>'events_ok')::boolean then app.now() else events_checked_at end,
    cdi_checked_at = case when (p->>'cdi_tried')::boolean then app.now() else cdi_checked_at end;
  return jsonb_build_object('executed', n);
end $$;
