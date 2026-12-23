-- Correções do painel do organizador.
alter table public.trades add column event_id bigint; -- desdobramento que gerou o acerto de quantidade
alter table public.payments add column prev_goal text; -- escolha da pessoa antes de marcar o pagamento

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
    update public.orders set status = 'canceled', closed_at = app.now(), note = 'Desdobramento ou grupamento do ativo'
      where status = 'open' and ticker = e.ticker and app.sp_date(created_at) < e.ex_date;
  end if;
  update public.corporate_events set applied_at = app.now() where id = e.id;
end $$;

create or replace function public.admin_ignore_event(p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); e public.corporate_events; h uuid; hs uuid[];
begin
  select * into e from public.corporate_events where id = p_id for update;
  if e.id is null then raise exception 'Evento não encontrado.'; end if;
  if e.ignored then raise exception 'Lançamento já desfeito.'; end if;
  if exists (select 1 from public.ledger where event_id = p_id and app.month_closed(date)) 
    or exists (select 1 from public.trades where event_id = p_id and app.month_closed(date)) then raise exception 'Lançamento de mês já fechado.'; end if;
  delete from public.ledger where event_id = p_id;
  if e.kind = 'split' and e.applied_at is not null then
    -- devolve as quantidades de antes; falha se alguém já vendeu ações que só existem por causa do desdobramento
    with x as (delete from public.trades where event_id = p_id returning user_id) select array_agg(distinct user_id) into hs from x;
    foreach h in array coalesce(hs, '{}') loop
      perform app.rebuild_position(h, e.ticker);
      if app.cash(h) < 0 then raise exception 'O caixa de alguém ficaria negativo. Anule antes as compras posteriores.'; end if;
    end loop;
  end if;
  update public.corporate_events set ignored = true, applied_at = null where id = p_id;
  perform app.log(p.id, 'evento_desfeito', jsonb_build_object('ativo', e.ticker, 'data_ex', e.ex_date));
end $$;

create or replace function public.admin_event(p_ticker text, p_ex_date date, p_kind text, p_value numeric) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); e public.corporate_events; eid bigint;
begin
  if p_kind not in ('provento','split') or p_value is null or p_value <= 0 then raise exception 'Dados inválidos.'; end if;
  if not exists (select 1 from public.assets where ticker = p_ticker) then raise exception 'Ativo não encontrado.'; end if;
  select * into e from public.corporate_events where ticker = p_ticker and ex_date = p_ex_date and kind = p_kind for update;
  if e.id is not null then
    if e.kind = 'split' and e.applied_at is not null then raise exception 'Desdobramento já aplicado. Desfaça antes de lançar de novo.'; end if;
    if exists (select 1 from public.ledger where event_id = e.id and app.month_closed(date)) then raise exception 'Provento de mês já fechado.'; end if;
    delete from public.ledger where event_id = e.id;
    update public.corporate_events set value = p_value, source = 'master', ignored = false, applied_at = null where id = e.id;
    eid := e.id;
  else
    insert into public.corporate_events(ticker, ex_date, kind, value, source) values (p_ticker, p_ex_date, p_kind, p_value, 'master') returning id into eid;
  end if;
  perform app.apply_event(eid);
  perform app.log(p.id, 'evento_lancado', jsonb_build_object('ativo', p_ticker, 'data_ex', p_ex_date, 'tipo', p_kind, 'valor', p_value));
end $$;

create or replace function public.admin_set_payment(p_user uuid, p_month date, p_paid boolean) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); m date := app.month_of(p_month);
begin
  if exists (select 1 from public.closings where kind = 'year') then raise exception 'Ano já fechado.'; end if;
  -- mês fechado aceita pagamento atrasado (vai todo para o acumulado do ano), mas não desfaz o que contou no prêmio
  if not p_paid and exists (select 1 from public.payments y join public.closings c on c.kind = 'month' and c.period = y.month
      where y.user_id = p_user and y.month = m and y.paid_at <= c.closed_at) then raise exception 'Mês já fechado.'; end if;
  if m not between (select app.month_of(start_date) from public.settings) and (select app.month_of(end_date) from public.settings) then
    raise exception 'Mês fora do torneio.'; end if;
  if p_paid then insert into public.payments(user_id, month, amount, paid_at, prev_goal) select p_user, m, monthly_fee, app.now(), pr.goal
      from public.settings, public.profiles pr where pr.id = p_user on conflict do nothing;
    update public.profiles set goal = 'premio' where id = p_user;
  else
    -- desmarcar devolve a escolha de antes, se nenhum outro mês foi pago depois
    update public.profiles pr set goal = y.prev_goal from public.payments y where pr.id = p_user and y.user_id = p_user and y.month = m
      and y.prev_goal is not null and not exists (select 1 from public.payments z where z.user_id = p_user and z.month <> m and z.paid_at >= y.paid_at);
    delete from public.payments where user_id = p_user and month = m;
  end if;
  perform app.log(p.id, case when p_paid then 'pagamento_recebido' else 'pagamento_desfeito' end,
    jsonb_build_object('participante', (select name from public.profiles where id = p_user), 'mes', m));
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
  if not exists (select 1 from public.assets where ticker = p_ticker and (active or p_side = 'sell')) then raise exception 'Ação não liberada para compra.'; end if;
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

create or replace function public.admin_holiday(p_date date, p_name text, p_open_at time default null, p_remove boolean default false) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  if p_date is null then raise exception 'Informe a data.'; end if;
  if not p_remove and p_open_at >= (select market_close from public.settings) then raise exception 'A abertura precisa ser antes do fim do pregão.'; end if;
  if p_remove then delete from public.holidays where date = p_date;
  else insert into public.holidays values (p_date, coalesce(nullif(trim(p_name), ''), 'Sem pregão'), p_open_at)
    on conflict (date) do update set name = excluded.name, open_at = excluded.open_at; end if;
  perform app.log(u.id, case when p_remove then 'feriado_removido' else 'feriado_salvo' end, jsonb_build_object('data', p_date, 'nome', p_name));
end $$;

create or replace function public.admin_settings(p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master'); old jsonb := (select to_jsonb(s) from public.settings s);
begin
  if (p->>'monthly_fee')::numeric < 0 then raise exception 'A taxa não pode ser negativa.'; end if;
  if coalesce((p->>'market_open')::time, (old->>'market_open')::time) >= coalesce((p->>'market_close')::time, (old->>'market_close')::time) then
    raise exception 'A abertura precisa ser antes do fim do pregão.'; end if;
  update public.settings set
    monthly_fee = coalesce((p->>'monthly_fee')::numeric, monthly_fee),
    market_open = coalesce((p->>'market_open')::time, market_open),
    market_close = coalesce((p->>'market_close')::time, market_close),
    order_delay_minutes = coalesce((p->>'order_delay_minutes')::int, order_delay_minutes),
    min_turnover = coalesce((p->>'min_turnover')::numeric, min_turnover),
    quote_source = coalesce(p->>'quote_source', quote_source),
    brapi_monthly = coalesce((p->>'brapi_monthly')::int, brapi_monthly),
    payment_info = case when p ? 'payment_info' then nullif(left(trim(p->>'payment_info'), 200), '') else payment_info end,
    pix_key = case when p ? 'pix_key' then nullif(left(trim(p->>'pix_key'), 100), '') else pix_key end,
    prize_requires_payment = coalesce((p->>'prize_requires_payment')::boolean, prize_requires_payment)
  where id = 1;
  -- registra só o que mudou
  perform app.log(u.id, 'regras_alteradas', d) from (select jsonb_object_agg(n.key, n.value) d
    from public.settings s, jsonb_each(to_jsonb(s)) n where old->n.key is distinct from n.value) x where d is not null;
end $$;

create or replace function public.admin_void_trade(p_id bigint, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); t public.trades; e record; q bigint;
begin
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Informe o motivo.'; end if;
  select * into t from public.trades where id = p_id and not voided and side <> 'split' for update;
  if t.id is null then raise exception 'Operação não encontrada.'; end if;
  if app.month_closed(t.date) then raise exception 'Operação de mês já fechado.'; end if;
  if exists (select 1 from public.trades x where x.user_id = t.user_id and x.ticker = t.ticker and x.side = 'split' and x.date > t.date) then
    raise exception 'Houve desdobramento depois desta operação. Desfaça-o antes.'; end if;
  update public.trades set voided = true where id = p_id;
  delete from public.ledger where trade_id = p_id;
  perform app.rebuild_position(t.user_id, t.ticker);
  -- refaz os proventos que dependiam desta operação
  for e in select * from public.corporate_events where ticker = t.ticker and kind = 'provento' and applied_at is not null and not ignored and ex_date > t.date loop
    q := app.holding(t.user_id, t.ticker, e.ex_date - 1);
    delete from public.ledger where user_id = t.user_id and event_id = e.id;
    if q > 0 then insert into public.ledger(user_id, date, kind, amount, detail, event_id)
      values (t.user_id, app.effective_date(e.ex_date), 'provento', q * e.value, q || ' ' || t.ticker, e.id); end if;
  end loop;
  if app.cash(t.user_id) < 0 then raise exception 'O caixa ficaria negativo. Anule antes as compras posteriores.'; end if;
  perform app.log(p.id, 'operacao_anulada', jsonb_build_object('participante', (select name from public.profiles where id = t.user_id),
    'operacao', t.side || ' ' || t.qty || ' ' || t.ticker || ' a ' || t.price, 'motivo', p_reason));
end $$;

create or replace function public.list_assets() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(jsonb_build_object('ticker', a.ticker, 'name', a.name, 'price', q.price,
      'prev_close', q.prev_close, 'market_time', q.market_time,
      'suspended', not a.active,
      'blocked', not a.active or not a.vetted and coalesce(a.turnover, 0) < (select min_turnover from public.settings)) order by a.ticker), '[]')
    from public.assets a left join public.quotes q using (ticker) where a.active or exists (select 1 from public.positions po where po.ticker = a.ticker and po.user_id = auth.uid()));
end $$;

revoke all on all functions in schema app from public;
