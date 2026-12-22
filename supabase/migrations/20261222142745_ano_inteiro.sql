-- Quem entra no meio do ano paga o ano inteiro, desde o primeiro mês do torneio.
-- Prêmio do mês (p_month): o mês pago e, para quem entrou depois, todos os meses anteriores à entrada.
-- Prêmio do ano (p_month nulo): todos os meses do torneio até hoje, ou seja, os 12 no fechamento.
create function app.paid_up(p_user uuid, p_month date) returns boolean language sql volatile as $$
  select not exists (
    select 1 from public.settings s, public.profiles pr,
      generate_series(app.month_of(s.start_date), app.month_of(least(coalesce(p_month, app.today()), s.end_date)), interval '1 month') g
    where pr.id = p_user and (p_month is null or g::date = p_month or g::date < app.month_of(pr.joined_on))
      and not exists (select 1 from public.payments y where y.user_id = p_user and y.month = g::date)) $$;
revoke all on function app.paid_up(uuid, date) from public;

create or replace function app.standings(p_kind text, p_period date, p_pool numeric)
returns table (user_id uuid, name text, "position" int, equity_start numeric, equity_end numeric,
               ret numeric, eligible boolean, prize numeric) language sql volatile as $$
  with s as (select * from public.settings), r as (
    select x.* from s, lateral app.returns(
      case p_kind when 'month' then p_period else s.start_date end,
      case p_kind when 'month' then app.month_end(p_period) else s.end_date end) x
  ), e as (
    select r.*, (not s.prize_requires_payment or app.paid_up(r.user_id, case p_kind when 'month' then p_period end)) as elig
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
  else delete from public.payments where user_id = p_user and month = m; end if;
  perform app.log(p.id, case when p_paid then 'pagamento_recebido' else 'pagamento_desfeito' end,
    jsonb_build_object('participante', (select name from public.profiles where id = p_user), 'mes', m));
end $$;

create or replace function public.admin_close(p_kind text, p_month date) returns void language plpgsql security definer set search_path = '' as $$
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
  insert into public.closings(kind, period, pool, closed_at) values (p_kind, per, v_pool, app.now());
  insert into public.results(kind, period, user_id, position, equity_start, equity_end, ret, eligible, prize)
    select p_kind, per, t.user_id, t.position, t.equity_start, t.equity_end, t.ret, t.eligible, t.prize from pg_temp.t_res t;
  drop table pg_temp.t_res;
  perform app.log(p.id, case p_kind when 'month' then 'mes_fechado' else 'ano_fechado' end, jsonb_build_object('periodo', per, 'arrecadado', v_pool));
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
    'robot', (select jsonb_build_object('configured', project_url is not null, 'last_run_at', last_run_at, 'note', last_run_note) from app.config),
    'last_cdi', (select max(date) from public.cdi));
end $$;
