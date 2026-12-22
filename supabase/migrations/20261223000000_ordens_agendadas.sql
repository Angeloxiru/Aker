-- Ordem enviada com o pregão fechado fica salva e concorre a partir da próxima abertura.
-- valid_from impede que ela leve o preço de fechamento, que quem envia à noite já conhece.
alter table public.orders add column valid_from timestamptz;
update public.orders set valid_from = created_at where valid_from is null;
alter table public.orders alter column valid_from set not null;

create function app.next_open() returns timestamptz language sql stable as $$
  select min(x.t) from public.settings s,
    generate_series(greatest(app.today(), s.start_date), least(greatest(app.today(), s.start_date) + 30, s.end_date), interval '1 day') g,
    lateral (select (g::date + app.open_time(g::date)) at time zone 'America/Sao_Paulo' t) x
  where app.is_session(g::date) and x.t > app.now() $$;

create or replace function app.process_orders() returns int language plpgsql as $$
declare
  o record; n int := 0; q int; have bigint; money numeric; tid bigint; d date;
  delay interval := make_interval(mins => (select order_delay_minutes from public.settings));
begin
  loop
    select ord.*, t.market_time as at, t.price as px into o
    from public.orders ord cross join lateral (
      select market_time, price from public.ticks tk
      where tk.ticker = ord.ticker and tk.market_time > ord.created_at and tk.market_time >= ord.valid_from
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

  update public.orders set status = 'expired', closed_at = app.now(), note = 'Sem negócio no pregão'
  where status = 'open' and kind = 'market'
    -- só expira depois de passar um pregão inteiro em que ela já valia
    and exists (select 1 from generate_series(app.sp_date(valid_from), app.today() - 1, interval '1 day') g where app.is_session(g::date));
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
      where status = 'open' and ticker = e.ticker and app.sp_date(created_at) < e.ex_date;
  end if;
  update public.corporate_events set applied_at = app.now() where id = e.id;
end $$;

create or replace function public.place_order(p_ticker text, p_side text, p_kind text, p_qty int, p_limit numeric default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); q public.quotes; px numeric; avail numeric; have bigint; oid bigint; starts timestamptz := app.now();
begin
  if not p.plays then raise exception 'Sua conta é só de administração.'; end if;
  if not app.market_is_open() then
    starts := app.next_open();
    if starts is null then raise exception 'Não há mais pregão neste torneio.'; end if;
  end if;
  if p_side is null or p_side not in ('buy','sell') or p_kind is null or p_kind not in ('market','limit') then raise exception 'Ordem inválida.'; end if;
  if p_qty is null or p_qty < 1 or p_qty > 10000000 then raise exception 'Quantidade inválida.'; end if;
  if p_kind = 'limit' and (p_limit is null or p_limit < 0.01) then raise exception 'Informe o preço limite.'; end if;
  if not exists (select 1 from public.assets where ticker = p_ticker and active) then raise exception 'Ativo não disponível.'; end if;
  select * into q from public.quotes where ticker = p_ticker;
  if q.ticker is null then raise exception 'Ainda não há cotação para %.', p_ticker; end if;

  perform 1 from public.profiles where id = p.id for update; -- uma ordem por vez por pessoa
  if (select count(*) from public.orders where user_id = p.id and status = 'open') >= 30 then raise exception 'Limite de 30 ordens abertas.'; end if;
  if p_side = 'buy' then
    -- ação pouco negociada permitiria uma compra que seria impossível na bolsa
    if exists (select 1 from public.assets a, public.settings s where a.ticker = p_ticker and not a.vetted and coalesce(a.turnover, 0) < s.min_turnover) then
      raise exception '% negocia pouco por dia e não está liberada para compra.', p_ticker; end if;
    px := case p_kind when 'limit' then p_limit else q.price end;
    select app.cash(p.id) - coalesce(sum(o.qty * coalesce(o.limit_price, oq.price)), 0) into avail
      from public.orders o join public.quotes oq using (ticker) where o.user_id = p.id and o.status = 'open' and o.side = 'buy';
    if p_qty * px > avail then raise exception 'Caixa insuficiente, contando as ordens abertas.'; end if;
  else
    select coalesce((select qty from public.positions where user_id = p.id and ticker = p_ticker), 0)
      - coalesce((select sum(qty) from public.orders where user_id = p.id and ticker = p_ticker and status = 'open' and side = 'sell'), 0) into have;
    if p_qty > have then raise exception 'Você tem % ações livres de %.', greatest(have, 0), p_ticker; end if;
  end if;
  insert into public.orders(user_id, ticker, side, kind, qty, limit_price, created_at, valid_from)
    values (p.id, p_ticker, p_side, p_kind, p_qty, case p_kind when 'limit' then round(p_limit, 2) end, app.now(), starts) returning id into oid;
  return oid;
end $$;

create or replace function public.cancel_order(p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); o public.orders;
begin
  select * into o from public.orders where id = p_id and user_id = p.id for update;
  if o.id is null or o.status <> 'open' then raise exception 'Ordem não está aberta.'; end if;
  -- antes da abertura ainda não há preço para espiar: cancela na hora
  if app.now() < o.valid_from then
    update public.orders set status = 'canceled', cancel_requested_at = app.now(), closed_at = app.now() where id = p_id;
    return;
  end if;
  if o.kind = 'market' then raise exception 'Ordem a mercado não pode ser cancelada.'; end if;
  update public.orders set cancel_requested_at = coalesce(cancel_requested_at, app.now()) where id = p_id;
end $$;

create or replace function public.boot() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('any'); s public.settings;
begin
  select * into s from public.settings;
  return jsonb_build_object('me', to_jsonb(p), 'today', app.today(), 'settings', to_jsonb(s) - 'id' - case when p.status = 'approved' then '' else 'payment_info' end,
    'unread', (select count(*) from public.messages m where m.to_id = p.id and m.read_at is null),
    'room', p.status = 'approved' and app.room_unread(p.id), 'organizer', app.organizer(), 'pending', case when p.is_master and p.status = 'approved' then (select count(*) from public.profiles where status = 'pending') else 0 end,
    'push_key', (select vapid_public from app.config),
    'market', jsonb_build_object('open', app.market_is_open(), 'session', app.is_session(app.today()),
      'next_open', case when not app.market_is_open() then app.next_open() end,
      'opens_at', to_char(app.open_time(app.today()), 'HH24:MI'), 'closes_at', to_char(s.market_close, 'HH24:MI'),
      'holiday', (select name from public.holidays where date = app.today())));
end $$;

create or replace function public.portfolio(p_user uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles; cap numeric := (select initial_capital from public.settings); m date := app.month_of(app.today()); eq numeric; base numeric; ib numeric;
begin
  perform app.me();
  select * into p from public.profiles where id = p_user and status = 'approved';
  if p.id is null then raise exception 'Participante não encontrado.'; end if;
  eq := app.equity(p_user, greatest(app.today(), p.joined_on));
  base := case when p.joined_on >= m then cap else app.equity(p_user, m - 1) end;
  select close into ib from public.ibov where date < p.joined_on order by date desc limit 1;
  return jsonb_build_object('id', p.id, 'name', p.name, 'joined_on', p.joined_on, 'equity', eq, 'cash', app.cash(p_user),
    'month_ret', eq / base - 1, 'year_ret', eq / cap - 1,
    'positions', (select coalesce(jsonb_agg(jsonb_build_object('ticker', po.ticker, 'name', a.name, 'qty', po.qty, 'avg_cost', po.avg_cost,
        'price', q.price, 'prev_close', q.prev_close, 'market_time', q.market_time) order by po.qty * q.price desc), '[]')
      from public.positions po join public.assets a using (ticker) left join public.quotes q using (ticker) where po.user_id = p_user),
    'orders', (select coalesce(jsonb_agg(to_jsonb(o) - 'user_id' || jsonb_build_object('scheduled', o.status = 'open' and app.now() < o.valid_from) order by o.id desc), '[]') from (
      select * from public.orders where user_id = p_user and (status = 'open' or created_at > app.now() - interval '3 days')
      order by id desc limit 40) o),
    -- o CDI diário aparece somado por mês
    'ledger', (select coalesce(jsonb_agg(to_jsonb(l) order by l.date desc, l.id desc), '[]') from (
      select * from (
        select id, date, kind, amount, detail from public.ledger where user_id = p_user and kind <> 'cdi'
        union all
        select max(id), max(date), 'cdi', sum(amount), count(*) || ' dias úteis' from public.ledger
          where user_id = p_user and kind = 'cdi' group by app.month_of(date)) u
      order by date desc, id desc limit 60) l),
    'series', (select coalesce(jsonb_agg(jsonb_build_object('date', s.date, 'equity', s.equity,
        'cdi', round(cap * exp(coalesce((select sum(ln(1 + c.rate / 100)) from public.cdi c where c.date between p.joined_on and s.date), 0)), 2),
        'ibov', round(cap / ib * (select i.close from public.ibov i where i.date <= s.date order by i.date desc limit 1), 2))
      order by s.date), '[]') from public.snapshots s where s.user_id = p_user));
end $$;

revoke all on all functions in schema app from public;
