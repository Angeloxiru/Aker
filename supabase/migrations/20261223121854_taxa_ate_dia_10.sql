-- A taxa vence no dia 10 do próprio mês. Quem não paga no prazo, ou entra depois dele, fica fora da disputa do mês.
-- O que chega atrasado vai todo para o acumulado do ano. O mês fecha sozinho quando sai o CDI do último dia.
alter table public.settings add column fee_day int not null default 10 check (fee_day between 1 and 28);
alter table public.payments add column paid_on date; -- dia em que a pessoa pagou; vazio vale o dia da marcação

create function app.deadline(m date) returns date language sql stable as $$ select app.month_of(m) + fee_day - 1 from public.settings $$;
create function app.on_time(p_on date, m date) returns boolean language sql stable as $$ select app.rehearsal() or p_on <= app.deadline(m) $$;
create function app.paid_day(y public.payments) returns date language sql stable as $$ select coalesce(y.paid_on, app.sp_date(y.paid_at)) $$;

create or replace function app.paid_up(p_user uuid, p_month date) returns boolean language sql volatile as $$
  select case when p_month is null then
    -- ano: todos os meses já vencidos, mesmo que pagos com atraso
    not exists (select 1 from public.settings s, generate_series(app.month_of(s.start_date), app.month_of(least(app.today(), s.end_date)), interval '1 month') g
      where app.deadline(g::date) < app.today() and not exists (select 1 from public.payments y where y.user_id = p_user and y.month = g::date))
  else
    -- mês: entrou e pagou até o vencimento, inclusive os meses anteriores à entrada
    exists (select 1 from public.profiles pr where pr.id = p_user and app.on_time(pr.joined_on, p_month))
    and not exists (select 1 from public.settings s, public.profiles pr, generate_series(app.month_of(s.start_date), p_month, interval '1 month') g
      where pr.id = p_user and (g::date = p_month or g::date < app.month_of(pr.joined_on))
        and not exists (select 1 from public.payments y where y.user_id = p_user and y.month = g::date and app.on_time(app.paid_day(y), p_month)))
  end $$;

-- só o que foi pago no prazo entra no prêmio do mês
create or replace function app.month_pool(m date) returns numeric language sql stable as
  $$ select coalesce(sum(y.amount), 0) from public.payments y where y.month = m and app.on_time(app.paid_day(y), m) $$;

-- Acumulado do ano: mês fechado contribui com o que sobrou; mês aberto, com a fatia reservada e os atrasados.
create or replace function app.year_pool() returns numeric language sql stable as $$
  select coalesce(sum(case when c.period is not null
      then m.total - (select coalesce(sum(prize), 0) from public.results r where r.kind = 'month' and r.period = m.month)
      else m.total - round(app.month_pool(m.month) * (select sum(v) from public.settings, unnest(monthly_split) v) / 100, 2) end), 0)
  from (select month, sum(amount) total from public.payments group by month) m
  left join public.closings c on c.kind = 'month' and c.period = m.month $$;

create or replace function app.standings(p_kind text, p_period date, p_pool numeric)
returns table (user_id uuid, name text, "position" int, equity_start numeric, equity_end numeric,
               ret numeric, eligible boolean, prize numeric) language sql volatile as $$
  with s as (select * from public.settings), r as (
    select x.* from s, lateral app.returns(
      case p_kind when 'month' then p_period else s.start_date end,
      case p_kind when 'month' then app.month_end(p_period) else s.end_date end) x
  ), e as (
    -- fora da disputa (sem posição): só treina, ou perdeu o prazo da taxa do mês
    select r.*, x.training, not x.training and (not s.prize_requires_payment or x.paid) as elig
    from r cross join s join public.profiles p on p.id = r.user_id
      cross join lateral (select app.paid_up(r.user_id, case p_kind when 'month' then p_period end) as paid offset 0) y
      cross join lateral (select y.paid, not y.paid and (coalesce(p.goal = 'treino', false)
        or (p_kind = 'month' and s.prize_requires_payment and not app.rehearsal() and app.today() > app.deadline(p_period))) as training) x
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

create function app.close_period(p_kind text, p_month date, p_actor uuid) returns void language plpgsql set search_path = '' as $$
declare per date; m uuid; v_pool numeric; why text; s public.settings;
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
  insert into public.closings(kind, period, pool, closed_at) values (p_kind, per, v_pool, app.now());
  insert into public.results(kind, period, user_id, position, equity_start, equity_end, ret, eligible, prize)
    select p_kind, per, t.user_id, t.position, t.equity_start, t.equity_end, t.ret, t.eligible, t.prize from pg_temp.t_res t;
  drop table pg_temp.t_res;
  -- lista para o organizador pagar
  select id into m from public.profiles where is_master and status = 'approved' limit 1;
  if m is not null and exists (select 1 from public.results where kind = p_kind and period = per and prize > 0) then
    perform app.notify(m, 'pagar-' || p_kind || '-' || per, 'Prêmios a pagar',
      (select string_agg(q.name || ': ' || app.brl(r.prize), ', ' order by r.position) from public.results r join public.profiles q on q.id = r.user_id
        where r.kind = p_kind and r.period = per and r.prize > 0), '#/ranking');
  end if;
  perform app.log(p_actor, case p_kind when 'month' then 'mes_fechado' else 'ano_fechado' end, jsonb_build_object('periodo', per, 'arrecadado', v_pool));
end $$;

create or replace function public.admin_close(p_kind text, p_month date) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master');
begin
  perform app.close_period(p_kind, p_month, p.id);
end $$;

-- Fecha sozinho cada mês terminado, em ordem. O ano continua com o organizador.
create function app.auto_close() returns void language plpgsql as $$
declare g date; s public.settings;
begin
  select * into s from public.settings;
  if app.rehearsal() then return; end if;
  for g in select x::date from generate_series(app.month_of(s.start_date), app.month_of(least(app.today(), s.end_date)), interval '1 month') x
      where not app.month_closed(x::date) order by 1 loop
    exit when app.close_blocker(g) is not null;
    perform app.close_period('month', g, null);
  end loop;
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
  perform app.auto_close();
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

create or replace function app.fee_reminders() returns void language plpgsql as $$
declare s public.settings; t date := app.today(); r record;
begin
  select * into s from public.settings;
  if app.rehearsal() or t not between s.start_date and s.end_date or extract(day from t) not between greatest(1, s.fee_day - 5) and s.fee_day
    or extract(hour from app.now() at time zone 'America/Sao_Paulo') < 10 then return; end if;
  for r in select p.id, count(*) n from public.profiles p, generate_series(app.month_of(s.start_date), app.month_of(t), interval '1 month') g
      where p.status = 'approved' and p.plays and p.goal is distinct from 'treino'
        and not exists (select 1 from public.payments y where y.user_id = p.id and y.month = g::date) group by p.id loop
    perform app.notify(r.id, 'taxa-' || to_char(t, 'YYYY-MM') || case when extract(day from t) < s.fee_day then '-a' else '-b' end,
      case when extract(day from t) < s.fee_day then 'Taxa do Aker pendente' else 'A taxa do Aker vence hoje' end,
      case when r.n = 1 then 'Falta 1 mês' else 'Faltam ' || r.n || ' meses' end || ', ' || app.brl(r.n * s.monthly_fee) || '. Pague até ' || to_char(app.deadline(t), 'DD/MM') || ' para concorrer neste mês.', '#/mais');
  end loop;
end $$;

create or replace function app.on_result() returns trigger language plpgsql as $$
begin
  perform app.notify(new.user_id, new.kind || '-' || new.period,
    case new.kind when 'month' then app.month_name(new.period) || ' fechado' else 'Torneio encerrado' end,
    case when new.position is null then 'Fora da disputa, você fechou com ' else 'Você ficou em ' || new.position || 'º, com ' end || translate(to_char(new.ret * 100, 'FMS999990.00'), '.', ',') || '%.'
      || case when new.prize > 0 then ' Prêmio: ' || app.brl(new.prize) || '.' else '' end, '#/ranking');
  return null;
end $$;

create or replace function public.ranking(p_kind text, p_period date) returns jsonb language plpgsql security definer set search_path = '' as $$
declare pool numeric; closed boolean; rows jsonb; per date := case p_kind when 'year' then (select start_date from public.settings) else app.month_of(p_period) end;
begin
  perform app.me();
  if p_kind not in ('month','year') then raise exception 'Período inválido.'; end if;
  select c.pool into pool from public.closings c where kind = p_kind and period = per;
  closed := found;
  if closed then
    select jsonb_agg(to_jsonb(r) - 'kind' - 'period' || jsonb_build_object('name', p.name, 'goal', p.goal) order by r.position, p.name) into rows
      from public.results r join public.profiles p on p.id = r.user_id where r.kind = p_kind and r.period = per;
  else
    pool := case p_kind when 'month' then app.month_pool(per) else app.year_pool() end;
    select jsonb_agg(to_jsonb(s) || jsonb_build_object('goal', p.goal) order by s.position, s.name) into rows from app.standings(p_kind, per, pool) s join public.profiles p on p.id = s.user_id;
  end if;
  return jsonb_build_object('kind', p_kind, 'period', per, 'closed', closed, 'pool', pool,
    'bench', app.bench(per, least(case p_kind when 'month' then app.month_end(per) else (select end_date from public.settings) end, app.today())), 'rows', coalesce(rows, '[]'));
end $$;

create or replace function public.admin_overview(p_month date) returns jsonb language plpgsql security definer set search_path = '' as $$
declare m date := app.month_of(p_month);
begin
  perform app.me('master');
  return jsonb_build_object('month', m, 'month_closed', app.month_closed(m), 'month_pool', app.month_pool(m), 'year_pool', app.year_pool(), 'deadline', app.deadline(m),
    'close_blocker', app.close_blocker(m),
    'year_closed', exists (select 1 from public.closings where kind = 'year'),
    'users', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'email', u.email, 'invited_by', p.invited_by, 'status', p.status, 'is_master', p.is_master,
        'plays', p.plays, 'goal', p.goal, 'joined_on', p.joined_on, 'created_at', p.created_at,
        'paid', exists (select 1 from public.payments y where y.user_id = p.id and y.month = m),
        'late', exists (select 1 from public.payments y where y.user_id = p.id and y.month = m and not app.on_time(app.paid_day(y), m)),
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

create or replace function public.public_info() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('start_date', start_date, 'end_date', end_date, 'initial_capital', initial_capital, 'monthly_fee', monthly_fee, 'fee_day', fee_day,
    'monthly_split', monthly_split, 'annual_split', annual_split, 'rehearsal', app.rehearsal()) from public.settings $$;

create or replace function public.admin_settings(p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master'); old jsonb := (select to_jsonb(s) from public.settings s);
begin
  if (p->>'monthly_fee')::numeric < 0 then raise exception 'A taxa não pode ser negativa.'; end if;
  if (p->>'fee_day')::int not between 1 and 28 then raise exception 'O vencimento precisa ser entre os dias 1 e 28.'; end if;
  if coalesce((p->>'market_open')::time, (old->>'market_open')::time) >= coalesce((p->>'market_close')::time, (old->>'market_close')::time) then
    raise exception 'A abertura precisa ser antes do fim do pregão.'; end if;
  update public.settings set
    monthly_fee = coalesce((p->>'monthly_fee')::numeric, monthly_fee),
    fee_day = coalesce((p->>'fee_day')::int, fee_day),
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

drop function public.admin_set_payment(uuid, date, boolean);
create function public.admin_set_payment(p_user uuid, p_month date, p_paid boolean, p_paid_on date default null) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('master'); m date := app.month_of(p_month);
begin
  if exists (select 1 from public.closings where kind = 'year') then raise exception 'Ano já fechado.'; end if;
  -- mês fechado aceita pagamento atrasado (vai todo para o acumulado do ano), mas não desfaz o que contou no prêmio
  if not p_paid and exists (select 1 from public.payments y join public.closings c on c.kind = 'month' and c.period = y.month
      where y.user_id = p_user and y.month = m and y.paid_at <= c.closed_at) then raise exception 'Mês já fechado.'; end if;
  if m not between (select app.month_of(start_date) from public.settings) and (select app.month_of(end_date) from public.settings) then
    raise exception 'Mês fora do torneio.'; end if;
  if p_paid_on > app.today() then raise exception 'A data do pagamento está no futuro.'; end if;
  if p_paid then insert into public.payments(user_id, month, amount, paid_at, paid_on, prev_goal) select p_user, m, monthly_fee, app.now(), coalesce(p_paid_on, app.today()), pr.goal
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
revoke all on function public.admin_set_payment(uuid, date, boolean, date) from public, anon, authenticated;
grant execute on function public.admin_set_payment(uuid, date, boolean, date) to authenticated;

create or replace function app.restore(p jsonb) returns text language plpgsql as $$
declare t text; seq text; all_t text[] := app.backup_tables();
begin
  if p->'profiles' is null or p->'ledger' is null then raise exception 'Cópia inválida.'; end if;
  -- cópias de antes do vencimento não trazem o dia
  if p->'settings'->0 is not null then p := jsonb_set(p, '{settings,0}', '{"fee_day": 10}'::jsonb || (p->'settings'->0)); end if;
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

revoke all on all functions in schema app from public;
