-- Torneio Aker: funções chamadas pelo app. Cada uma confere quem está chamando.

create function app.me(p_need text default 'approved') returns public.profiles language plpgsql stable as $$
declare p public.profiles;
begin
  select * into p from public.profiles where id = auth.uid();
  if p.id is null then raise exception 'Entre com sua conta.'; end if;
  if p_need <> 'any' and p.status <> 'approved' then raise exception 'Cadastro ainda não liberado.'; end if;
  if p_need = 'master' and not p.is_master then raise exception 'Somente o master pode fazer isso.'; end if;
  return p;
end $$;

create function app.on_signup() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id, name)
    values (new.id, coalesce(nullif(left(trim(new.raw_user_meta_data->>'name'), 40), ''), 'Sem nome'));
  return new;
end $$;
create trigger aker_on_signup after insert on auth.users for each row execute function app.on_signup();

-- Libera a pessoa e deposita o capital inicial (uma única vez).
create function app.approve(p_user uuid) returns void language plpgsql as $$
declare s public.settings; d date;
begin
  select * into s from public.settings;
  d := greatest(app.today(), s.start_date);
  if d > s.end_date then raise exception 'O torneio já terminou.'; end if;
  update public.profiles set status = 'approved', joined_on = coalesce(joined_on, d) where id = p_user;
  if not found then raise exception 'Cadastro não encontrado.'; end if;
  insert into public.ledger(user_id, date, kind, amount, detail)
    select id, joined_on, 'aporte', s.initial_capital, 'Capital inicial' from public.profiles where id = p_user
    on conflict do nothing;
end $$;

-- Rode uma vez no SQL Editor: select app.promote_master('email@exemplo.com');
-- Use promote_master('...', false) para administrar sem competir.
create function app.promote_master(p_email text, p_plays boolean default true) returns text language plpgsql as $$
declare u uuid;
begin
  select id into u from auth.users where lower(email) = lower(trim(p_email));
  if u is null then raise exception 'Cadastre-se no app antes.'; end if;
  perform app.approve(u);
  update public.profiles set is_master = true, plays = p_plays where id = u;
  perform app.log(u, 'master_definido', null);
  return 'ok';
end $$;

-- ---------- Leitura ----------
create function public.boot() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('any'); s public.settings;
begin
  select * into s from public.settings;
  return jsonb_build_object('me', to_jsonb(p), 'today', app.today(), 'settings', to_jsonb(s) - 'id',
    'market', jsonb_build_object('open', app.market_is_open(), 'session', app.is_session(app.today()),
      'opens_at', to_char(app.open_time(app.today()), 'HH24:MI'), 'closes_at', to_char(s.market_close, 'HH24:MI'),
      'holiday', (select name from public.holidays where date = app.today())));
end $$;

create function public.list_assets() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(jsonb_build_object('ticker', a.ticker, 'name', a.name, 'price', q.price,
      'prev_close', q.prev_close, 'market_time', q.market_time) order by a.ticker), '[]')
    from public.assets a left join public.quotes q using (ticker) where a.active);
end $$;

create function public.portfolio(p_user uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles; cap numeric := (select initial_capital from public.settings); m date := app.month_of(app.today()); eq numeric; base numeric;
begin
  perform app.me();
  select * into p from public.profiles where id = p_user and status = 'approved';
  if p.id is null then raise exception 'Participante não encontrado.'; end if;
  eq := app.equity(p_user, greatest(app.today(), p.joined_on));
  base := case when p.joined_on >= m then cap else app.equity(p_user, m - 1) end;
  return jsonb_build_object('id', p.id, 'name', p.name, 'joined_on', p.joined_on, 'equity', eq, 'cash', app.cash(p_user),
    'month_ret', eq / base - 1, 'year_ret', eq / cap - 1,
    'positions', (select coalesce(jsonb_agg(jsonb_build_object('ticker', po.ticker, 'name', a.name, 'qty', po.qty, 'avg_cost', po.avg_cost,
        'price', q.price, 'prev_close', q.prev_close, 'market_time', q.market_time) order by po.qty * q.price desc), '[]')
      from public.positions po join public.assets a using (ticker) left join public.quotes q using (ticker) where po.user_id = p_user),
    'orders', (select coalesce(jsonb_agg(to_jsonb(o) - 'user_id' order by o.id desc), '[]') from (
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
        'cdi', round(cap * exp(coalesce((select sum(ln(1 + c.rate / 100)) from public.cdi c where c.date between p.joined_on and s.date), 0)), 2))
      order by s.date), '[]') from public.snapshots s where s.user_id = p_user));
end $$;

create function public.ranking(p_kind text, p_period date) returns jsonb language plpgsql security definer set search_path = '' as $$
declare pool numeric; closed boolean; rows jsonb; per date := case p_kind when 'year' then (select start_date from public.settings) else app.month_of(p_period) end;
begin
  perform app.me();
  if p_kind not in ('month','year') then raise exception 'Período inválido.'; end if;
  select c.pool into pool from public.closings c where kind = p_kind and period = per;
  closed := found;
  if closed then
    select jsonb_agg(to_jsonb(r) - 'kind' - 'period' || jsonb_build_object('name', p.name) order by r.position, p.name) into rows
      from public.results r join public.profiles p on p.id = r.user_id where r.kind = p_kind and r.period = per;
  else
    pool := case p_kind when 'month' then app.month_pool(per) else app.year_pool() end;
    select jsonb_agg(to_jsonb(s) order by s.position, s.name) into rows from app.standings(p_kind, per, pool) s;
  end if;
  return jsonb_build_object('kind', p_kind, 'period', per, 'closed', closed, 'pool', pool, 'rows', coalesce(rows, '[]'));
end $$;

create function public.feed(p_before bigint default null) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc), '[]') from (
    select t.id, t.user_id, p.name, t.ticker, t.side, t.qty, t.price, t.traded_at, o.created_at as sent_at
    from public.trades t join public.profiles p on p.id = t.user_id left join public.orders o on o.id = t.order_id
    where not t.voided and t.side <> 'split' and (p_before is null or t.id < p_before) order by t.id desc limit 50) x);
end $$;

-- ---------- Ordens ----------
create function public.place_order(p_ticker text, p_side text, p_kind text, p_qty int, p_limit numeric default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); q public.quotes; px numeric; avail numeric; have bigint; oid bigint;
begin
  if not p.plays then raise exception 'Sua conta é só de administração.'; end if;
  if not app.market_is_open() then raise exception 'Pregão fechado. Ordens só no horário de negociação.'; end if;
  if p_side is null or p_side not in ('buy','sell') or p_kind is null or p_kind not in ('market','limit') then raise exception 'Ordem inválida.'; end if;
  if p_qty is null or p_qty < 1 or p_qty > 10000000 then raise exception 'Quantidade inválida.'; end if;
  if p_kind = 'limit' and (p_limit is null or p_limit < 0.01) then raise exception 'Informe o preço limite.'; end if;
  if not exists (select 1 from public.assets where ticker = p_ticker and active) then raise exception 'Ativo não disponível.'; end if;
  select * into q from public.quotes where ticker = p_ticker;
  if q.ticker is null then raise exception 'Ainda não há cotação para %.', p_ticker; end if;

  perform 1 from public.profiles where id = p.id for update; -- uma ordem por vez por pessoa
  if (select count(*) from public.orders where user_id = p.id and status = 'open') >= 30 then raise exception 'Limite de 30 ordens abertas.'; end if;
  if p_side = 'buy' then
    px := case p_kind when 'limit' then p_limit else q.price end;
    select app.cash(p.id) - coalesce(sum(o.qty * coalesce(o.limit_price, oq.price)), 0) into avail
      from public.orders o join public.quotes oq using (ticker) where o.user_id = p.id and o.status = 'open' and o.side = 'buy';
    if p_qty * px > avail then raise exception 'Caixa insuficiente, contando as ordens abertas.'; end if;
  else
    select coalesce((select qty from public.positions where user_id = p.id and ticker = p_ticker), 0)
      - coalesce((select sum(qty) from public.orders where user_id = p.id and ticker = p_ticker and status = 'open' and side = 'sell'), 0) into have;
    if p_qty > have then raise exception 'Você tem % ações livres de %.', greatest(have, 0), p_ticker; end if;
  end if;
  insert into public.orders(user_id, ticker, side, kind, qty, limit_price, created_at)
    values (p.id, p_ticker, p_side, p_kind, p_qty, case p_kind when 'limit' then round(p_limit, 2) end, app.now()) returning id into oid;
  return oid;
end $$;

create function public.cancel_order(p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); o public.orders;
begin
  select * into o from public.orders where id = p_id and user_id = p.id for update;
  if o.id is null or o.status <> 'open' then raise exception 'Ordem não está aberta.'; end if;
  if o.kind = 'market' then raise exception 'Ordem a mercado não pode ser cancelada.'; end if;
  update public.orders set cancel_requested_at = coalesce(cancel_requested_at, app.now()) where id = p_id;
end $$;

-- ---------- Master ----------
create function public.admin_overview(p_month date) returns jsonb language plpgsql security definer set search_path = '' as $$
declare m date := app.month_of(p_month);
begin
  perform app.me('master');
  return jsonb_build_object('month', m, 'month_closed', app.month_closed(m), 'month_pool', app.month_pool(m), 'year_pool', app.year_pool(),
    'close_blocker', app.close_blocker(m),
    'year_closed', exists (select 1 from public.closings where kind = 'year'),
    'users', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'email', u.email, 'status', p.status, 'is_master', p.is_master,
        'plays', p.plays, 'joined_on', p.joined_on, 'created_at', p.created_at,
        'paid', exists (select 1 from public.payments y where y.user_id = p.id and y.month = m)) order by p.status = 'pending' desc, p.name), '[]')
      from public.profiles p join auth.users u on u.id = p.id),
    'holidays', (select coalesce(jsonb_agg(to_jsonb(h) order by h.date), '[]') from public.holidays h),
    'events', (select coalesce(jsonb_agg(to_jsonb(e) order by e.ex_date desc, e.id desc), '[]') from
      (select * from public.corporate_events order by ex_date desc, id desc limit 40) e),
    'audit', (select coalesce(jsonb_agg(to_jsonb(a) order by a.id desc), '[]') from
      (select x.id, x.at, x.action, x.detail, p.name from public.audit x left join public.profiles p on p.id = x.actor order by x.id desc limit 60) a),
    'robot', (select jsonb_build_object('configured', project_url is not null, 'last_run_at', last_run_at, 'note', last_run_note) from app.config),
    'last_cdi', (select max(date) from public.cdi));
end $$;

create function public.admin_set_status(p_user uuid, p_status text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master');
begin
  if p_user = p.id then raise exception 'Você não pode alterar o próprio acesso.'; end if;
  if p_status = 'approved' then perform app.approve(p_user);
  elsif p_status = 'blocked' then
    update public.profiles set status = 'blocked' where id = p_user;
    update public.orders set status = 'canceled', closed_at = app.now(), note = 'Acesso bloqueado' where user_id = p_user and status = 'open';
  else raise exception 'Situação inválida.'; end if;
  perform app.log(p.id, case p_status when 'approved' then 'cadastro_liberado' else 'cadastro_bloqueado' end, jsonb_build_object('participante', (select name from public.profiles where id = p_user)));
end $$;

create function public.admin_set_payment(p_user uuid, p_month date, p_paid boolean) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); m date := app.month_of(p_month);
begin
  if app.month_closed(m) then raise exception 'Mês já fechado.'; end if;
  if m not between (select app.month_of(start_date) from public.settings) and (select app.month_of(end_date) from public.settings) then
    raise exception 'Mês fora do torneio.'; end if;
  if p_paid then insert into public.payments(user_id, month, amount) select p_user, m, monthly_fee from public.settings on conflict do nothing;
  else delete from public.payments where user_id = p_user and month = m; end if;
  perform app.log(p.id, case when p_paid then 'pagamento_recebido' else 'pagamento_desfeito' end,
    jsonb_build_object('participante', (select name from public.profiles where id = p_user), 'mes', m));
end $$;

create function public.admin_close(p_kind text, p_month date) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); per date; v_pool numeric; why text; s public.settings;
begin
  perform pg_advisory_xact_lock(4242);
  select * into s from public.settings;
  if p_kind = 'month' then
    per := app.month_of(p_month); why := app.close_blocker(per); v_pool := app.month_pool(per);
  elsif p_kind = 'year' then
    per := s.start_date; v_pool := app.year_pool();
    if not app.month_closed(s.end_date) then why := 'Feche dezembro antes.'; end if;
    if exists (select 1 from public.closings where kind = 'year') then why := 'Ano já fechado.'; end if;
  else why := 'Período inválido.'; end if;
  if why is not null then raise exception '%', why; end if;
  create temp table t_res on commit drop as select * from app.standings(p_kind, per, v_pool);
  insert into public.closings(kind, period, pool) values (p_kind, per, v_pool);
  insert into public.results(kind, period, user_id, position, equity_start, equity_end, ret, eligible, prize)
    select p_kind, per, t.user_id, t.position, t.equity_start, t.equity_end, t.ret, t.eligible, t.prize from pg_temp.t_res t;
  drop table pg_temp.t_res;
  perform app.log(p.id, case p_kind when 'month' then 'mes_fechado' else 'ano_fechado' end, jsonb_build_object('periodo', per, 'arrecadado', v_pool));
end $$;

create function public.admin_event(p_ticker text, p_ex_date date, p_kind text, p_value numeric) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); e public.corporate_events; eid bigint;
begin
  if p_kind not in ('provento','split') or p_value is null or p_value <= 0 then raise exception 'Dados inválidos.'; end if;
  if not exists (select 1 from public.assets where ticker = p_ticker) then raise exception 'Ativo não encontrado.'; end if;
  select * into e from public.corporate_events where ticker = p_ticker and ex_date = p_ex_date and kind = p_kind for update;
  if e.id is not null then
    if e.kind = 'split' and e.applied_at is not null then raise exception 'Desdobramento já aplicado.'; end if;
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

-- Desfaz um provento; o robô não o lança de novo.
create function public.admin_ignore_event(p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); e public.corporate_events;
begin
  select * into e from public.corporate_events where id = p_id for update;
  if e.id is null then raise exception 'Evento não encontrado.'; end if;
  if e.kind = 'split' and e.applied_at is not null then raise exception 'Desdobramento já aplicado não pode ser desfeito.'; end if;
  if exists (select 1 from public.ledger where event_id = p_id and app.month_closed(date)) then raise exception 'Provento de mês já fechado.'; end if;
  delete from public.ledger where event_id = p_id;
  update public.corporate_events set ignored = true where id = p_id;
  perform app.log(p.id, 'evento_desfeito', jsonb_build_object('ativo', e.ticker, 'data_ex', e.ex_date));
end $$;

create function public.admin_void_trade(p_id bigint, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); t public.trades;
begin
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Informe o motivo.'; end if;
  select * into t from public.trades where id = p_id and not voided and side <> 'split' for update;
  if t.id is null then raise exception 'Operação não encontrada.'; end if;
  if app.month_closed(t.date) then raise exception 'Operação de mês já fechado.'; end if;
  update public.trades set voided = true where id = p_id;
  delete from public.ledger where trade_id = p_id;
  perform app.rebuild_position(t.user_id, t.ticker);
  if app.cash(t.user_id) < 0 then raise exception 'O caixa ficaria negativo. Anule antes as compras posteriores.'; end if;
  perform app.log(p.id, 'operacao_anulada', jsonb_build_object('participante', (select name from public.profiles where id = t.user_id),
    'operacao', t.side || ' ' || t.qty || ' ' || t.ticker || ' a ' || t.price, 'motivo', p_reason));
end $$;

create function public.admin_adjust(p_user uuid, p_amount numeric, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master');
begin
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Informe o motivo.'; end if;
  if p_amount is null or p_amount = 0 or not exists (select 1 from public.profiles where id = p_user and joined_on is not null) then raise exception 'Dados inválidos.'; end if;
  if app.cash(p_user) + p_amount < 0 then raise exception 'O caixa ficaria negativo.'; end if;
  insert into public.ledger(user_id, date, kind, amount, detail)
    select id, greatest(app.today(), joined_on), 'ajuste', p_amount, 'Ajuste: ' || trim(p_reason) from public.profiles where id = p_user;
  perform app.log(p.id, 'ajuste_caixa', jsonb_build_object('participante', (select name from public.profiles where id = p_user), 'valor', p_amount, 'motivo', p_reason));
end $$;

create function public.admin_settings(p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  update public.settings set
    monthly_fee = coalesce((p->>'monthly_fee')::numeric, monthly_fee),
    market_open = coalesce((p->>'market_open')::time, market_open),
    market_close = coalesce((p->>'market_close')::time, market_close),
    order_delay_minutes = coalesce((p->>'order_delay_minutes')::int, order_delay_minutes),
    prize_requires_payment = coalesce((p->>'prize_requires_payment')::boolean, prize_requires_payment);
  perform app.log(u.id, 'regras_alteradas', p);
end $$;

create function public.admin_holiday(p_date date, p_name text, p_open_at time default null, p_remove boolean default false) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  if p_date is null then raise exception 'Informe a data.'; end if;
  if p_remove then delete from public.holidays where date = p_date;
  else insert into public.holidays values (p_date, coalesce(nullif(trim(p_name), ''), 'Sem pregão'), p_open_at)
    on conflict (date) do update set name = excluded.name, open_at = excluded.open_at; end if;
  perform app.log(u.id, case when p_remove then 'feriado_removido' else 'feriado_salvo' end, jsonb_build_object('data', p_date, 'nome', p_name));
end $$;

create function public.admin_asset(p_ticker text, p_name text, p_active boolean) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  insert into public.assets values (upper(trim(p_ticker)), coalesce(trim(p_name), ''), p_active)
    on conflict (ticker) do update set active = excluded.active, name = coalesce(nullif(excluded.name, ''), assets.name);
  perform app.log(u.id, 'ativo_alterado', jsonb_build_object('ativo', upper(trim(p_ticker)), 'liberado', p_active));
end $$;

create function public.admin_log_password(p_user uuid) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin perform app.log(u.id, 'senha_redefinida', jsonb_build_object('participante', (select name from public.profiles where id = p_user))); end $$;

-- ---------- Permissões: fecha tudo e abre só o necessário ----------
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p where pronamespace = 'public'::regnamespace
           and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'robot\_%' then execute format('grant execute on function %s to service_role', f.sig);
    elsif f.proname in ('boot','list_assets','portfolio','ranking','feed','place_order','cancel_order') or f.proname like 'admin\_%' then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;
revoke all on all functions in schema app from public;
