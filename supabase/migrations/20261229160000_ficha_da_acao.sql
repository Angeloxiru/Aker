-- Indicadores e histórico de cada ação, guardados por 12 horas. Não entram nas cópias: dá para buscar de novo.
create table app.stock_info (ticker text primary key, data jsonb not null, fetched_at timestamptz not null);

create function public.robot_info(p_ticker text) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('known', exists (select 1 from public.assets where ticker = p_ticker), 'data', i.data,
    'fresh', coalesce(i.fetched_at > app.now() - interval '12 hours', false))
  from (select 1) x left join app.stock_info i on i.ticker = p_ticker $$;

create function public.robot_info_save(p_ticker text, p_data jsonb) returns void language sql security definer set search_path = '' as $$
  insert into app.stock_info values (p_ticker, p_data, app.now())
    on conflict (ticker) do update set data = excluded.data, fetched_at = excluded.fetched_at $$;

revoke all on function public.robot_info(text), public.robot_info_save(text, jsonb) from public, anon, authenticated;
grant execute on function public.robot_info(text), public.robot_info_save(text, jsonb) to service_role;
