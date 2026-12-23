-- Ordem enviada com o pregão fechado fica salva e concorre a partir da próxima abertura.
-- valid_from impede que ela leve o preço de fechamento, que quem envia à noite já conhece.
-- Vazio (ordens e cópias de segurança antigas) vale como a hora do envio.
alter table public.orders add column valid_from timestamptz;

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
      where tk.ticker = ord.ticker and tk.market_time > ord.created_at and tk.market_time >= coalesce(ord.valid_from, ord.created_at)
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
    'orders', (select coalesce(jsonb_agg(to_jsonb(o) - 'user_id' || jsonb_build_object('scheduled', o.status = 'open' and app.now() < coalesce(o.valid_from, o.created_at)) order by o.id desc), '[]') from (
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

-- Concorrer ou só treinar, resumo do dia no Início e aviso de ensaio.
-- goal: 'a definir' (concorre como antes, até escolher), 'premio' ou 'treino'.
alter table public.profiles add column goal text default 'a definir' check (goal in ('a definir','premio','treino'));
update public.profiles set goal = 'a definir' where goal is null;
update public.profiles p set goal = 'premio' where exists (select 1 from public.payments y where y.user_id = p.id);
alter table public.settings add column pix_key text check (length(pix_key) <= 100);
-- sem posição = estava em modo treino
alter table public.results alter column position drop not null;

-- O torneio oficial começa em 2027. Antes disso é ensaio: tudo é zerado e ninguém é cobrado.
create function app.rehearsal() returns boolean language sql stable as $$ select start_date < '2027-01-01' from public.settings $$;

create function public.set_goal(p_goal text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me();
begin
  if not p.plays then raise exception 'Sua conta é só de administração.'; end if;
  if p_goal is null or p_goal not in ('premio','treino') then raise exception 'Escolha inválida.'; end if;
  update public.profiles set goal = p_goal where id = p.id;
end $$;
revoke all on function public.set_goal(text) from public, anon, authenticated;
grant execute on function public.set_goal(text) to authenticated;

create or replace function app.standings(p_kind text, p_period date, p_pool numeric)
returns table (user_id uuid, name text, "position" int, equity_start numeric, equity_end numeric,
               ret numeric, eligible boolean, prize numeric) language sql volatile as $$
  with s as (select * from public.settings), r as (
    select x.* from s, lateral app.returns(
      case p_kind when 'month' then p_period else s.start_date end,
      case p_kind when 'month' then app.month_end(p_period) else s.end_date end) x
  ), e as (
    -- treino: escolheu não concorrer e não pagou o período. Quem pagou o mês segue na disputa daquele mês.
    select r.*, x.training, not x.training and (not s.prize_requires_payment or x.paid) as elig
    from r cross join s join public.profiles p on p.id = r.user_id
      cross join lateral (select app.paid_up(r.user_id, case p_kind when 'month' then p_period end) as paid offset 0) y
      cross join lateral (select y.paid, coalesce(p.goal = 'treino', false) and not y.paid as training) x
  ), k as (
    select e.*, rank() over (partition by training order by round(e.ret, 6) desc) pos,
      rank() over (partition by elig order by round(e.ret, 6) desc) epos,
      count(*) over (partition by elig, round(e.ret, 6)) ties from e
  )
  select k.user_id, k.name, case when not k.training then k.pos::int end, round(k.equity_start, 2), round(k.equity_end, 2), k.ret, k.elig,
    case when k.elig then trunc(coalesce(p_pool * (
      select sum(u.v) from s, unnest(case p_kind when 'month' then s.monthly_split else s.annual_split end) with ordinality u(v, i)
      where u.i between k.epos and k.epos + k.ties - 1) / 100 / k.ties, 0), 2) else 0 end
  from k $$;

create or replace function app.fee_reminders() returns void language plpgsql as $$
declare s public.settings; t date := app.today(); r record;
begin
  select * into s from public.settings;
  if app.rehearsal() or t not between s.start_date and s.end_date or extract(day from t) < 5
    or extract(hour from app.now() at time zone 'America/Sao_Paulo') < 10 then return; end if;
  for r in select p.id, count(*) n from public.profiles p, generate_series(app.month_of(s.start_date), app.month_of(t), interval '1 month') g
      where p.status = 'approved' and p.plays and p.goal is distinct from 'treino'
        and not exists (select 1 from public.payments y where y.user_id = p.id and y.month = g::date) group by p.id loop
    perform app.notify(r.id, 'taxa-' || to_char(t, 'YYYY-MM') || case when extract(day from t) < 25 then '-a' else '-b' end, 'Taxa do Aker pendente',
      case when r.n = 1 then 'Falta 1 mês' else 'Faltam ' || r.n || ' meses' end || ', ' || app.brl(r.n * s.monthly_fee) || '. Sem isso você não concorre aos prêmios.', '#/mais');
  end loop;
end $$;

create or replace function app.on_result() returns trigger language plpgsql as $$
begin
  perform app.notify(new.user_id, new.kind || '-' || new.period,
    case new.kind when 'month' then app.month_name(new.period) || ' fechado' else 'Torneio encerrado' end,
    case when new.position is null then 'No modo treino, você fechou com ' else 'Você ficou em ' || new.position || 'º, com ' end || translate(to_char(new.ret * 100, 'FMS999990.00'), '.', ',') || '%.'
      || case when new.prize > 0 then ' Prêmio: ' || app.brl(new.prize) || '.' else '' end, '#/ranking');
  return null;
end $$;

create or replace function public.chat_read(p_with uuid default null, p_after bigint default 0) returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.chat_open(p_with); o public.profiles; payer uuid; s public.settings; rows jsonb; top bigint;
begin
  if p_with is null then
    select jsonb_agg(jsonb_build_object('id', m.id, 'mine', m.from_id = p.id, 'from', m.from_id, 'name', q.name, 'body', m.body, 'at', m.created_at) order by m.id), max(m.id)
      into rows, top from (select * from public.messages where to_id is null and id > p_after order by id desc limit 100) m join public.profiles q on q.id = m.from_id;
    if top is not null then
      insert into public.chat_reads values (p.id, top) on conflict (user_id) do update set last_id = greatest(chat_reads.last_id, excluded.last_id);
    end if;
    return jsonb_build_object('messages', coalesce(rows, '[]'), 'owed', '[]'::jsonb);
  end if;
  select * into o from public.profiles where id = p_with;
  update public.messages set read_at = app.now() where to_id = p.id and from_id = o.id and read_at is null;
  select jsonb_agg(jsonb_build_object('id', m.id, 'mine', m.from_id = p.id, 'body', m.body, 'at', m.created_at) order by m.id) into rows
    from (select * from public.messages where to_id is not null and least(from_id, to_id) = least(p.id, o.id) and greatest(from_id, to_id) = greatest(p.id, o.id)
      and id > p_after order by id desc limit 100) m;
  -- a taxa só aparece na conversa entre o organizador e quem deve
  select * into s from public.settings;
  if p.is_master <> o.is_master then select id into payer from public.profiles where id in (p.id, o.id) and not is_master and status = 'approved' and plays and goal is distinct from 'treino' and not app.rehearsal(); end if;
  return jsonb_build_object('name', o.name, 'status', o.status, 'master', o.is_master, 'messages', coalesce(rows, '[]'),
    'read_to', (select max(id) from public.messages where from_id = p.id and to_id = o.id and read_at is not null),
    'owed', case when payer is null then '[]' else (select coalesce(jsonb_agg(g::date order by g), '[]')
      from generate_series(app.month_of(s.start_date), app.month_of(least(app.today(), s.end_date)), interval '1 month') g
      where not exists (select 1 from public.payments y where y.user_id = payer and y.month = g::date)) end);
end $$;

create or replace function public.boot() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('any'); s public.settings;
begin
  select * into s from public.settings;
  return jsonb_build_object('me', to_jsonb(p), 'today', app.today(), 'settings', to_jsonb(s) - 'id' - case when p.status = 'approved' then '{}'::text[] else '{payment_info,pix_key}'::text[] end,
    'unread', (select count(*) from public.messages m where m.to_id = p.id and m.read_at is null),
    'room', p.status = 'approved' and app.room_unread(p.id), 'organizer', app.organizer(), 'pending', case when p.is_master and p.status = 'approved' then (select count(*) from public.profiles where status = 'pending') else 0 end,
    'rehearsal', app.rehearsal(), 'push_key', (select vapid_public from app.config),
    'market', jsonb_build_object('open', app.market_is_open(), 'session', app.is_session(app.today()),
      'next_open', case when not app.market_is_open() then app.next_open() end,
      'opens_at', to_char(app.open_time(app.today()), 'HH24:MI'), 'closes_at', to_char(s.market_close, 'HH24:MI'),
      'holiday', (select name from public.holidays where date = app.today())));
end $$;

create or replace function public.admin_settings(p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master'); old jsonb := (select to_jsonb(s) from public.settings s);
begin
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

create or replace function public.admin_overview(p_month date) returns jsonb language plpgsql security definer set search_path = '' as $$
declare m date := app.month_of(p_month);
begin
  perform app.me('master');
  return jsonb_build_object('month', m, 'month_closed', app.month_closed(m), 'month_pool', app.month_pool(m), 'year_pool', app.year_pool(),
    'close_blocker', app.close_blocker(m),
    'year_closed', exists (select 1 from public.closings where kind = 'year'),
    'users', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'email', u.email, 'invited_by', p.invited_by, 'status', p.status, 'is_master', p.is_master,
        'plays', p.plays, 'goal', p.goal, 'joined_on', p.joined_on, 'created_at', p.created_at,
        'paid', exists (select 1 from public.payments y where y.user_id = p.id and y.month = m),
        'locked', exists (select 1 from public.payments y join public.closings c on c.kind = 'month' and c.period = y.month
          where y.user_id = p.id and y.month = m and y.paid_at <= c.closed_at),
        'owed', (select count(*) from public.settings s, generate_series(app.month_of(s.start_date), app.month_of(least(app.today(), s.end_date)), interval '1 month') g
          where not exists (select 1 from public.payments y where y.user_id = p.id and y.month = g::date))) order by p.status = 'pending' desc, p.name), '[]')
      from public.profiles p join auth.users u on u.id = p.id),
    'holidays', (select coalesce(jsonb_agg(to_jsonb(h) order by h.date), '[]') from public.holidays h),
    'events', (select coalesce(jsonb_agg(to_jsonb(e) order by e.ex_date desc, e.id desc), '[]') from
      (select * from public.corporate_events order by ex_date desc, id desc limit 40) e),
    'audit', (select coalesce(jsonb_agg(to_jsonb(a) order by a.id desc), '[]') from
      (select x.id, x.at, x.action, x.detail, p.name from public.audit x left join public.profiles p on p.id = x.actor order by x.id desc limit 60) a),
    'robot', (select jsonb_build_object('configured', project_url is not null, 'last_run_at', last_run_at, 'note', last_run_note,
      'brapi_month', (select coalesce(sum(n), 0) from app.brapi_usage where date >= app.month_of(app.today())),
      'backup_at', (select max(created_at) from app.backups), 'backup_downloaded_at', backup_downloaded_at) from app.config),
    'last_cdi', (select max(date) from public.cdi));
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
  if p_paid then insert into public.payments(user_id, month, amount, paid_at) select p_user, m, monthly_fee, app.now() from public.settings on conflict do nothing;
    update public.profiles set goal = 'premio' where id = p_user;
  else delete from public.payments where user_id = p_user and month = m; end if;
  perform app.log(p.id, case when p_paid then 'pagamento_recebido' else 'pagamento_desfeito' end,
    jsonb_build_object('participante', (select name from public.profiles where id = p_user), 'mes', m));
end $$;

create or replace function public.public_info() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('start_date', start_date, 'end_date', end_date, 'initial_capital', initial_capital, 'monthly_fee', monthly_fee,
    'monthly_split', monthly_split, 'annual_split', annual_split, 'rehearsal', app.rehearsal()) from public.settings $$;

create or replace function public.home() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); s public.settings; t date := app.today(); m date := app.month_of(app.today()); st jsonb := '[]'; mine jsonb; near jsonb; last_m date; d date; days jsonb;
begin
  select * into s from public.settings;
  if t between s.start_date and s.end_date then
    select coalesce(jsonb_agg(to_jsonb(x)), '[]') into st from app.standings('month', m, 0) x;
    select jsonb_build_object('position', x->'position', 'ret', x->'ret', 'equity', x->'equity_end',
        'players', (select count(*) from jsonb_array_elements(st) y where y->>'position' is not null)) into mine
      from jsonb_array_elements(st) x where (x->>'user_id')::uuid = p.id;
    -- quem está logo à frente; para quem lidera, quem vem logo atrás
    select jsonb_build_object('id', x->'user_id', 'name', x->'name', 'ahead', x.v > (mine->>'ret')::numeric, 'gap', abs(x.v - (mine->>'ret')::numeric)) into near
      from (select y as x, (y->>'ret')::numeric v from jsonb_array_elements(st) y where y->>'position' is not null and (y->>'user_id')::uuid <> p.id) x
      where mine->>'position' is not null
        and round(x.v, 6) <> round((mine->>'ret')::numeric, 6) order by x.v < (mine->>'ret')::numeric, abs(x.v - (mine->>'ret')::numeric) limit 1;
  end if;
  -- último pregão que já abriu
  select max(g::date) into d from generate_series(greatest(s.start_date, least(t, s.end_date) - 15), least(t, s.end_date), interval '1 day') g
    where app.is_session(g::date) and (g::date + app.open_time(g::date)) at time zone 'America/Sao_Paulo' <= app.now();
  if d is not null then
    select coalesce(jsonb_agg(jsonb_build_object('id', x.user_id, 'name', x.name, 'ret', x.ret,
        'training', exists (select 1 from jsonb_array_elements(st) y where (y->>'user_id')::uuid = x.user_id and y->>'position' is null)) order by x.ret desc, x.name), '[]')
      into days from app.returns(d, d) x;
  end if;
  select max(period) into last_m from public.closings where kind = 'month';
  return jsonb_build_object('mine', mine, 'last_month', last_m, 'near', near, 'day', case when d is not null then jsonb_build_object('date', d, 'rows', days) end,
    'bench', case when mine is not null then app.bench(m, t) end,
    'trades', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc), '[]') from (
      select tr.id, tr.user_id, q.name, tr.ticker, tr.side, tr.qty, tr.price, tr.traded_at from public.trades tr join public.profiles q on q.id = tr.user_id
      where not tr.voided and tr.side <> 'split' order by tr.id desc limit 4) x),
    'started', exists (select 1 from public.orders o where o.user_id = p.id and o.status in ('open','filled')),
    'owed', case when p.plays and p.goal is distinct from 'treino' and not s.start_date > t and not app.rehearsal() then (select coalesce(jsonb_agg(g::date order by g), '[]')
      from generate_series(app.month_of(s.start_date), app.month_of(least(t, s.end_date)), interval '1 month') g
      where not exists (select 1 from public.payments y where y.user_id = p.id and y.month = g::date)) else '[]' end,
      'winners', (select coalesce(jsonb_agg(jsonb_build_object('id', w.user_id, 'name', q.name, 'place', w.place) order by w.place, q.name), '[]')
      from app.trophies() w join public.profiles q on q.id = w.user_id where w.kind = 'month' and w.period = last_m),
    'has_bio', exists (select 1 from public.bios b where b.user_id = p.id and b.answers <> '{}'),
    'players', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'photo', left(md5(b.avatar), 8), 'motto', b.answers->>'lema') order by q.name), '[]')
      from public.profiles q left join public.bios b on b.user_id = q.id where q.status = 'approved' and q.plays));
end $$;

revoke all on all functions in schema app from public;
