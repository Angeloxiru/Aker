-- Avisos no celular, Ibovespa, brapi com cota, volume mínimo, cópia diária e decisões do master visíveis.

alter table public.settings
  add column min_turnover numeric(14,2) not null default 5000000 check (min_turnover >= 0),
  add column quote_source text not null default 'yahoo' check (quote_source in ('yahoo','brapi')),
  add column brapi_monthly int not null default 1000 check (brapi_monthly >= 0);
alter table app.config
  add column vapid_public text, add column vapid_private text,
  add column ibov_checked_at timestamptz, add column backup_downloaded_at timestamptz;

-- vetted = conferida (lista inicial ou liberada pelo master). As demais precisam do volume mínimo para compra.
alter table public.assets add column vetted boolean not null default false, add column turnover numeric(18,2);
update public.assets set vetted = true where ticker is not null;

create table public.ibov (date date primary key, close numeric(12,2) not null check (close > 0));
create table app.brapi_usage (date date primary key, n int not null);
create table app.backups (id bigint generated always as identity primary key, created_at timestamptz not null, data jsonb not null);
create table app.push_subs (
  endpoint text primary key, user_id uuid not null references auth.users(id) on delete cascade,
  p256dh text not null, auth text not null, created_at timestamptz not null
);
create table app.notices (
  id bigint generated always as identity primary key, user_id uuid not null references auth.users(id) on delete cascade,
  key text not null, title text not null, body text not null, url text not null,
  created_at timestamptz not null, sent_at timestamptz, unique (user_id, key)
);
alter table public.ibov enable row level security;
revoke all on public.ibov from public, anon, authenticated;

-- ---------- Avisos ----------
create function app.brl(v numeric) returns text language sql immutable as
  $$ select 'R$ ' || translate(to_char(v, 'FM999,999,999,990.00'), ',.', '.,') $$;

create function app.month_name(d date) returns text language sql immutable as $$
  select (array['Janeiro','Fevereiro','Março','Abril','Maio','Junho','Julho','Agosto','Setembro','Outubro','Novembro','Dezembro'])[extract(month from d)::int] $$;

create function app.notify(p_user uuid, p_key text, p_title text, p_body text, p_url text) returns void language sql as $$
  insert into app.notices(user_id, key, title, body, url, created_at)
    select p_user, p_key, p_title, p_body, p_url, app.now()
    where exists (select 1 from app.push_subs where user_id = p_user) and coalesce(current_setting('app.restoring', true), '') <> 'on'
    on conflict do nothing $$;

create function app.on_order_closed() returns trigger language plpgsql as $$
declare t public.trades; what text := case new.side when 'buy' then 'Compra' else 'Venda' end;
begin
  if new.status = 'filled' then
    select * into t from public.trades where order_id = new.id order by id desc limit 1;
    perform app.notify(new.user_id, 'ordem-' || new.id, what || ' executada',
      t.qty || ' ' || new.ticker || ' a ' || app.brl(t.price) || case when t.qty < new.qty then ' (de ' || new.qty || ' pedidas)' else '' end, '#/');
  elsif new.status in ('rejected','expired') or (new.status = 'canceled' and new.note is not null and new.note <> 'Acesso bloqueado') then
    perform app.notify(new.user_id, 'ordem-' || new.id, what || ' não executada', new.qty || ' ' || new.ticker || '. ' || coalesce(new.note, ''), '#/');
  end if;
  return null;
end $$;
create trigger aker_order_closed after update of status on public.orders for each row
  when (old.status = 'open' and new.status <> 'open') execute function app.on_order_closed();

create function app.on_result() returns trigger language plpgsql as $$
begin
  perform app.notify(new.user_id, new.kind || '-' || new.period,
    case new.kind when 'month' then app.month_name(new.period) || ' fechado' else 'Torneio encerrado' end,
    'Você ficou em ' || new.position || 'º, com ' || translate(to_char(new.ret * 100, 'FMS999990.00'), '.', ',') || '%.'
      || case when new.prize > 0 then ' Prêmio: ' || app.brl(new.prize) || '.' else '' end, '#/ranking');
  return null;
end $$;
create trigger aker_result after insert on public.results for each row execute function app.on_result();

create function app.on_new_profile() returns trigger language plpgsql as $$
begin
  perform app.notify(id, 'cadastro-' || new.id, 'Novo cadastro', new.name || ' pediu para entrar.', '#/master')
    from public.profiles where is_master and status = 'approved';
  return null;
end $$;
create trigger aker_new_profile after insert on public.profiles for each row execute function app.on_new_profile();

-- Lembra a taxa duas vezes por mês: a partir do dia 5 e a partir do dia 25.
create function app.fee_reminders() returns void language plpgsql as $$
declare s public.settings; t date := app.today(); r record;
begin
  select * into s from public.settings;
  if t not between s.start_date and s.end_date or extract(day from t) < 5
    or extract(hour from app.now() at time zone 'America/Sao_Paulo') < 10 then return; end if;
  for r in select p.id, count(*) n from public.profiles p, generate_series(app.month_of(s.start_date), app.month_of(t), interval '1 month') g
      where p.status = 'approved' and p.plays
        and not exists (select 1 from public.payments y where y.user_id = p.id and y.month = g::date) group by p.id loop
    perform app.notify(r.id, 'taxa-' || to_char(t, 'YYYY-MM') || case when extract(day from t) < 25 then '-a' else '-b' end, 'Taxa do Aker pendente',
      case when r.n = 1 then 'Falta 1 mês' else 'Faltam ' || r.n || ' meses' end || ', ' || app.brl(r.n * s.monthly_fee) || '. Sem isso você não concorre aos prêmios.', '#/mais');
  end loop;
end $$;

create function public.push_subscribe(p_endpoint text, p_p256dh text, p_auth text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); fresh boolean;
begin
  -- só serviços de aviso conhecidos: o servidor não pode ser usado para chamar outro endereço
  if p_endpoint is null or length(p_endpoint) > 1000 or length(p_p256dh) > 200 or length(p_auth) > 100
    or p_endpoint !~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]+\.notify\.windows\.com)/' then
    raise exception 'Este navegador não é compatível com os avisos.'; end if;
  fresh := not exists (select 1 from app.push_subs where endpoint = p_endpoint and user_id = p.id);
  insert into app.push_subs values (p_endpoint, p.id, p_p256dh, p_auth, app.now())
    on conflict (endpoint) do update set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth;
  delete from app.push_subs where user_id = p.id and endpoint not in
    (select endpoint from app.push_subs where user_id = p.id order by created_at desc limit 5);
  if fresh then perform app.notify(p.id, 'ligado-' || md5(p_endpoint || app.now()), 'Avisos ligados', 'Este aviso chegou pelo robô do Aker.', '#/'); end if;
end $$;

create function public.push_unsubscribe(p_endpoint text) returns void language sql security definer set search_path = '' as
  $$ delete from app.push_subs where endpoint = p_endpoint and user_id = auth.uid() $$;

-- As chaves nascem no próprio servidor na primeira execução e nunca passam pelo código.
create function public.robot_set_vapid(p_public text, p_private text) returns void language sql security definer set search_path = '' as
  $$ update app.config set vapid_public = p_public, vapid_private = p_private where id = 1 and vapid_public is null $$;

-- Entrega os avisos pendentes e já os marca como enviados, para ninguém receber repetido.
create function public.robot_notices() returns jsonb language plpgsql security definer set search_path = '' as $$
declare items jsonb;
begin
  delete from app.notices where created_at < app.now() - interval '60 days';
  with due as (
    update app.notices set sent_at = app.now() where id in (
      select id from app.notices where sent_at is null and created_at > app.now() - interval '24 hours' order by id limit 200 for update skip locked)
    returning *)
  select coalesce(jsonb_agg(jsonb_build_object('title', d.title, 'body', d.body, 'url', d.url, 'tag', d.key,
      'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth) order by d.id), '[]') into items
    from due d join app.push_subs s using (user_id);
  return (select jsonb_build_object('public', vapid_public, 'private', vapid_private, 'subject', project_url, 'items', items) from app.config);
end $$;
create function public.robot_push_dead(p_endpoints text[]) returns void language sql security definer set search_path = '' as
  $$ delete from app.push_subs where endpoint = any(p_endpoints) $$;

-- ---------- brapi: divide a cota do mês pelos pregões que faltam ----------
create function public.robot_brapi_take(p_lookup boolean) returns boolean language plpgsql security definer set search_path = '' as $$
declare t date := app.today(); lim int := (select brapi_monthly from public.settings); before int; days int; daily int; ok int;
begin
  select coalesce(sum(n), 0) into before from app.brapi_usage where date >= app.month_of(t) and date < t;
  select greatest(count(*), 1) into days from generate_series(t, app.month_end(app.month_of(t)), interval '1 day') g where app.is_session(g::date);
  daily := ceil(greatest(lim - before, 0)::numeric / days);
  if p_lookup then daily := daily / 2; end if; -- o resto fica para executar ordens
  if daily < 1 then return false; end if;
  insert into app.brapi_usage as u values (t, 1) on conflict (date) do update set n = u.n + 1 where u.n < daily returning n into ok;
  return ok is not null;
end $$;

-- ---------- Comparações ----------
create function app.bench(p_from date, p_to date) returns jsonb language sql volatile as $$
  select jsonb_build_object(
    'ibov', (select close from public.ibov where date between p_from and p_to order by date desc limit 1)
      / (select close from public.ibov where date < p_from order by date desc limit 1) - 1,
    'cdi', (select exp(sum(ln(1 + rate / 100))) - 1 from public.cdi where date between p_from and p_to)) $$;

-- ---------- Decisões do master, visíveis a todos ----------
create function public.audit_log() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(to_jsonb(a) order by a.id desc), '[]') from (
    select x.id, x.at, x.action, x.detail, p.name from public.audit x left join public.profiles p on p.id = x.actor
    where x.action in ('ajuste_caixa','operacao_anulada','evento_lancado','evento_desfeito','regras_alteradas','ativo_alterado',
      'feriado_salvo','feriado_removido','mes_fechado','ano_fechado','torneio_reiniciado','copia_restaurada')
    order by x.id desc limit 100) a);
end $$;

-- ---------- Cópia de segurança ----------
create function app.backup_tables() returns text[] language sql immutable as $$
  select array['settings','holidays','profiles','assets','quotes','daily_prices','orders','trades','positions','corporate_events',
    'ledger','cdi','ibov','snapshots','payments','closings','results','audit'] $$;

create function app.dump() returns jsonb language plpgsql volatile as $$
declare t text; rows jsonb; out jsonb := jsonb_build_object('versao', 1, 'criado_em', app.now());
begin
  foreach t in array app.backup_tables() loop
    execute format('select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)), ''[]'') from public.%I x', t) into rows;
    out := out || jsonb_build_object(t, rows);
  end loop;
  return out;
end $$;

create function app.save_backup() returns void language sql as $$
  insert into app.backups(created_at, data) values (app.now(), app.dump());
  delete from app.backups where id not in (select id from app.backups order by id desc limit 30) $$;

-- Volta para uma cópia. Guarda antes o estado atual. As contas de login não mudam.
create function app.restore(p jsonb) returns text language plpgsql as $$
declare t text; seq text; all_t text[] := app.backup_tables();
begin
  if p->'profiles' is null or p->'ledger' is null then raise exception 'Cópia inválida.'; end if;
  perform pg_advisory_xact_lock(4242);
  perform app.save_backup();
  perform set_config('app.restoring', 'on', true);
  for i in reverse array_length(all_t, 1)..1 loop execute format('delete from public.%I where true', all_t[i]); end loop;
  foreach t in array all_t loop
    execute format('insert into public.%I overriding system value select * from jsonb_populate_recordset(null::public.%I, $1)', t, t) using coalesce(p->t, '[]');
    if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = t and is_identity = 'YES') then
      seq := pg_get_serial_sequence('public.' || t, 'id');
      execute format('select setval(%L, coalesce((select max(id) from public.%I), 0) + 1, false)', seq, t);
    end if;
  end loop;
  perform set_config('app.restoring', '', true);
  perform app.log(null, 'copia_restaurada', jsonb_build_object('copia_de', p->>'criado_em'));
  return 'ok';
end $$;

-- Zera o jogo depois do ensaio e mantém pessoas, regras, feriados e ações. Guarda uma cópia antes.
create function app.restart(p_start date) returns text language plpgsql as $$
declare u uuid; t text;
begin
  perform pg_advisory_xact_lock(4242);
  perform app.save_backup();
  foreach t in array array['results','closings','payments','snapshots','ledger','trades','orders','positions','corporate_events','cdi','ticks'] loop
    execute format('delete from public.%I where true', t);
  end loop;
  update public.settings set start_date = p_start where id = 1;
  update public.profiles set joined_on = null where joined_on is not null;
  update app.config set cdi_checked_at = null, events_checked_at = null, ibov_checked_at = null where id = 1;
  for u in select id from public.profiles where status = 'approved' loop perform app.approve(u); end loop;
  perform app.log(null, 'torneio_reiniciado', jsonb_build_object('inicio', p_start));
  return 'ok';
end $$;

create function public.admin_backup() returns jsonb language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  update app.config set backup_downloaded_at = app.now() where id = 1;
  perform app.log(u.id, 'copia_baixada', null);
  return app.dump() || jsonb_build_object('contas', (select jsonb_agg(jsonb_build_object('id', id, 'email', email)) from auth.users));
end $$;

-- ---------- Funções já existentes, com os acréscimos ----------
create or replace function app.save_quote(q jsonb) returns void language plpgsql as $$
declare mt timestamptz := to_timestamp((q->>'market_time')::numeric); px numeric := (q->>'price')::numeric;
begin
  if px is null or px <= 0 or mt > app.now() + interval '2 minutes' then return; end if;
  insert into public.assets(ticker, name) values (q->>'ticker', coalesce(q->>'name', ''))
    on conflict (ticker) do update set name = case when assets.name = '' then excluded.name else assets.name end;
  update public.assets set turnover = (q->>'turnover')::numeric where ticker = q->>'ticker' and q->>'turnover' is not null;
  insert into public.quotes values (q->>'ticker', px, (q->>'prev_close')::numeric, mt, app.now())
    on conflict (ticker) do update set price = excluded.price, prev_close = excluded.prev_close,
      market_time = excluded.market_time, fetched_at = excluded.fetched_at
    where excluded.market_time >= quotes.market_time;
  update public.quotes set fetched_at = app.now() where ticker = q->>'ticker';
  insert into public.daily_prices values (q->>'ticker', app.sp_date(mt), px, mt)
    on conflict (ticker, date) do update set price = excluded.price, market_time = excluded.market_time
    where excluded.market_time >= daily_prices.market_time and not app.month_closed(excluded.date);
end $$;

create or replace function public.robot_asset(p_ticker text) returns jsonb language sql security definer set search_path = '' as $$
  select jsonb_build_object('known', a.ticker is not null, 'active', coalesce(a.active, true), 'vetted', coalesce(a.vetted, false), 'source', s.quote_source,
    'fresh', coalesce(q.fetched_at > app.now() - interval '2 minutes' and (a.vetted or a.turnover is not null), false))
  from public.settings s left join public.assets a on a.ticker = p_ticker left join public.quotes q on q.ticker = p_ticker $$;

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
    select coalesce(jsonb_agg(distinct ticker), '[]') into events from public.positions;
  end if;
  ibov := (c.ibov_checked_at is null or c.ibov_checked_at < app.now() - interval '14 minutes')
    and (live or not exists (select 1 from public.ibov where date < s.start_date));
  select max(date) into last from public.cdi;
  if (last is null or last < t - 1) and (c.cdi_checked_at is null or c.cdi_checked_at < app.now() - interval '30 minutes') then
    cdi_from := coalesce(last + 1, s.start_date);
  end if;
  return jsonb_build_object('quotes', quotes, 'events', events, 'cdi_from', cdi_from, 'ibov', ibov, 'today', t, 'source', s.quote_source);
end $$;

create or replace function public.robot_ingest(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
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
  insert into public.ibov(date, close) select (x->>'date')::date, (x->>'close')::numeric from jsonb_array_elements(coalesce(p->'ibov', '[]')) x
    where (x->>'close')::numeric > 0 and (x->>'date')::date between (select start_date - 15 from public.settings) and app.today()
    on conflict (date) do update set close = excluded.close;
  n := app.process_orders();
  perform app.accrue_cdi();
  perform app.refresh_snapshots();
  perform app.fee_reminders();
  if not exists (select 1 from app.backups where created_at > app.now() - interval '23 hours') then perform app.save_backup(); end if;
  delete from public.ticks where market_time < app.now() - interval '7 days';
  update app.config set last_run_at = app.now(), last_run_note = left(p->>'note', 500),
    events_checked_at = case when (p->>'events_ok')::boolean then app.now() else events_checked_at end,
    cdi_checked_at = case when (p->>'cdi_tried')::boolean then app.now() else cdi_checked_at end,
    ibov_checked_at = case when (p->>'ibov_tried')::boolean then app.now() else ibov_checked_at end
  where id = 1;
  return jsonb_build_object('executed', n);
end $$;

create or replace function public.boot() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('any'); s public.settings;
begin
  select * into s from public.settings;
  return jsonb_build_object('me', to_jsonb(p), 'today', app.today(), 'settings', to_jsonb(s) - 'id',
    'push_key', (select vapid_public from app.config),
    'market', jsonb_build_object('open', app.market_is_open(), 'session', app.is_session(app.today()),
      'opens_at', to_char(app.open_time(app.today()), 'HH24:MI'), 'closes_at', to_char(s.market_close, 'HH24:MI'),
      'holiday', (select name from public.holidays where date = app.today())));
end $$;

create or replace function public.list_assets() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(jsonb_build_object('ticker', a.ticker, 'name', a.name, 'price', q.price,
      'prev_close', q.prev_close, 'market_time', q.market_time,
      'blocked', not a.vetted and coalesce(a.turnover, 0) < (select min_turnover from public.settings)) order by a.ticker), '[]')
    from public.assets a left join public.quotes q using (ticker) where a.active);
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
        'cdi', round(cap * exp(coalesce((select sum(ln(1 + c.rate / 100)) from public.cdi c where c.date between p.joined_on and s.date), 0)), 2),
        'ibov', round(cap / ib * (select i.close from public.ibov i where i.date <= s.date order by i.date desc limit 1), 2))
      order by s.date), '[]') from public.snapshots s where s.user_id = p_user));
end $$;

create or replace function public.ranking(p_kind text, p_period date) returns jsonb language plpgsql security definer set search_path = '' as $$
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
  return jsonb_build_object('kind', p_kind, 'period', per, 'closed', closed, 'pool', pool,
    'bench', app.bench(per, least(case p_kind when 'month' then app.month_end(per) else (select end_date from public.settings) end, app.today())), 'rows', coalesce(rows, '[]'));
end $$;

create or replace function public.place_order(p_ticker text, p_side text, p_kind text, p_qty int, p_limit numeric default null)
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
  insert into public.orders(user_id, ticker, side, kind, qty, limit_price, created_at)
    values (p.id, p_ticker, p_side, p_kind, p_qty, case p_kind when 'limit' then round(p_limit, 2) end, app.now()) returning id into oid;
  return oid;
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
    prize_requires_payment = coalesce((p->>'prize_requires_payment')::boolean, prize_requires_payment)
  where id = 1;
  -- registra só o que mudou
  perform app.log(u.id, 'regras_alteradas', d) from (select jsonb_object_agg(n.key, n.value) d
    from public.settings s, jsonb_each(to_jsonb(s)) n where old->n.key is distinct from n.value) x where d is not null;
end $$;

create or replace function public.admin_asset(p_ticker text, p_name text, p_active boolean) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  insert into public.assets(ticker, name, active, vetted) values (upper(trim(p_ticker)), coalesce(trim(p_name), ''), p_active, p_active)
    on conflict (ticker) do update set active = excluded.active, vetted = excluded.vetted, name = coalesce(nullif(excluded.name, ''), assets.name);
  perform app.log(u.id, 'ativo_alterado', jsonb_build_object('ativo', upper(trim(p_ticker)), 'liberado', p_active));
end $$;

create or replace function public.admin_overview(p_month date) returns jsonb language plpgsql security definer set search_path = '' as $$
declare m date := app.month_of(p_month);
begin
  perform app.me('master');
  return jsonb_build_object('month', m, 'month_closed', app.month_closed(m), 'month_pool', app.month_pool(m), 'year_pool', app.year_pool(),
    'close_blocker', app.close_blocker(m),
    'year_closed', exists (select 1 from public.closings where kind = 'year'),
    'users', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'email', u.email, 'status', p.status, 'is_master', p.is_master,
        'plays', p.plays, 'joined_on', p.joined_on, 'created_at', p.created_at,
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

do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p where pronamespace = 'public'::regnamespace
      and proname in ('push_subscribe','push_unsubscribe','audit_log','admin_backup','robot_set_vapid','robot_notices','robot_push_dead','robot_brapi_take') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to %I', f.sig, case when f.proname like 'robot\_%' then 'service_role' else 'authenticated' end);
  end loop;
end $$;
revoke all on all functions in schema app from public;
