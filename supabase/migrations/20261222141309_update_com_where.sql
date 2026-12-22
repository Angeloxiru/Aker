-- A API do Supabase recusa UPDATE sem WHERE. Mesmas funções, agora com o filtro.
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
  n := app.process_orders();
  perform app.accrue_cdi();
  perform app.refresh_snapshots();
  delete from public.ticks where market_time < app.now() - interval '7 days';
  update app.config set last_run_at = app.now(), last_run_note = left(p->>'note', 500),
    events_checked_at = case when (p->>'events_ok')::boolean then app.now() else events_checked_at end,
    cdi_checked_at = case when (p->>'cdi_tried')::boolean then app.now() else cdi_checked_at end
  where id = 1;
  return jsonb_build_object('executed', n);
end $$;

create or replace function public.admin_settings(p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  update public.settings set
    monthly_fee = coalesce((p->>'monthly_fee')::numeric, monthly_fee),
    market_open = coalesce((p->>'market_open')::time, market_open),
    market_close = coalesce((p->>'market_close')::time, market_close),
    order_delay_minutes = coalesce((p->>'order_delay_minutes')::int, order_delay_minutes),
    prize_requires_payment = coalesce((p->>'prize_requires_payment')::boolean, prize_requires_payment)
  where id = 1;
  perform app.log(u.id, 'regras_alteradas', p);
end $$;
