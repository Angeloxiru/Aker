-- Chat do torneio: a sala de todos e conversas privadas entre duas pessoas. Quem aguarda liberação fala só com o organizador.
alter table public.settings add column payment_info text check (length(payment_info) <= 200);
alter table public.profiles add column invited_by text check (length(invited_by) <= 60);

-- Ligadas à conta, e não ao perfil: restaurar uma cópia não apaga conversas. Elas ficam fora das cópias por privacidade e espaço.
create table public.messages (
  id bigint generated always as identity primary key,
  from_id uuid not null references auth.users on delete cascade,
  to_id uuid references auth.users on delete cascade, -- nulo = sala de todos
  body text not null check (length(body) between 1 and 500),
  created_at timestamptz not null,
  read_at timestamptz,
  check (from_id <> to_id)
);
create index on public.messages(least(from_id, to_id), greatest(from_id, to_id), id) where to_id is not null;
create index on public.messages(id) where to_id is null;
create index on public.messages(to_id) where read_at is null;
create index on public.messages(from_id, created_at);
create table public.chat_reads (user_id uuid primary key references auth.users on delete cascade, last_id bigint not null);
alter table public.messages enable row level security; alter table public.chat_reads enable row level security;
revoke all on public.messages, public.chat_reads from public, anon, authenticated;

create or replace function app.on_signup() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id, name, invited_by)
    values (new.id, coalesce(nullif(left(trim(new.raw_user_meta_data->>'name'), 40), ''), 'Sem nome'),
      nullif(left(trim(new.raw_user_meta_data->>'invited_by'), 60), ''));
  return new;
end $$;

create or replace function app.on_new_profile() returns trigger language plpgsql as $$
begin
  perform app.notify(id, 'cadastro-' || new.id, 'Novo cadastro',
      new.name || ' pediu para entrar.' || coalesce(' Convite de ' || new.invited_by || '.', ''), '#/master')
    from public.profiles where is_master and status = 'approved';
  return null;
end $$;

create function app.organizer() returns uuid language sql stable as $$
  select id from public.profiles where is_master and status = 'approved' order by created_at, id limit 1 $$;
create function app.room_unread(p_user uuid) returns boolean language sql stable as $$
  select exists (select 1 from public.messages m where m.to_id is null and m.from_id <> p_user
    and m.id > coalesce((select last_id from public.chat_reads where user_id = p_user), 0)) $$;

-- Confere se quem pede pode falar ali. Sem pessoa, é a sala de todos.
create function app.chat_open(p_with uuid) returns public.profiles language plpgsql stable as $$
declare p public.profiles := app.me('any'); o public.profiles;
begin
  if p.status = 'blocked' then raise exception 'Acesso bloqueado.'; end if;
  if p_with is null then
    if p.status <> 'approved' then raise exception 'Cadastro ainda não liberado.'; end if;
    return p;
  end if;
  select * into o from public.profiles where id = p_with and id <> p.id and status <> 'blocked';
  if o.id is null or not (o.is_master and o.status = 'approved' or p.is_master and p.status = 'approved' or o.status = 'approved' and p.status = 'approved') then
    raise exception 'Conversa não disponível.'; end if;
  return p;
end $$;

-- Só devolve o que chegou depois de p_after, para gastar pouca internet.
create function public.chat_read(p_with uuid default null, p_after bigint default 0) returns jsonb language plpgsql security definer set search_path = '' as $$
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
  if p.is_master <> o.is_master then select id into payer from public.profiles where id in (p.id, o.id) and not is_master and status = 'approved' and plays; end if;
  return jsonb_build_object('name', o.name, 'status', o.status, 'master', o.is_master, 'messages', coalesce(rows, '[]'),
    'read_to', (select max(id) from public.messages where from_id = p.id and to_id = o.id and read_at is not null),
    'owed', case when payer is null then '[]' else (select coalesce(jsonb_agg(g::date order by g), '[]')
      from generate_series(app.month_of(s.start_date), app.month_of(least(app.today(), s.end_date)), interval '1 month') g
      where not exists (select 1 from public.payments y where y.user_id = payer and y.month = g::date)) end);
end $$;

create function public.chat_send(p_body text, p_with uuid default null) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.chat_open(p_with); b text := trim(coalesce(p_body, '')); mid bigint;
begin
  if b = '' then raise exception 'Escreva a mensagem.'; end if;
  if length(b) > 500 then raise exception 'A mensagem tem no máximo 500 caracteres.'; end if;
  if not p.is_master and (select count(*) from public.messages where from_id = p.id and created_at > app.now() - interval '1 hour')
      >= (case when p.status = 'approved' then 60 else 20 end) then raise exception 'Muitas mensagens em pouco tempo. Tente mais tarde.'; end if;
  insert into public.messages(from_id, to_id, body, created_at) values (p.id, p_with, b, app.now()) returning id into mid;
  -- a sala não avisa no celular, para não incomodar
  if p_with is not null then
    perform app.notify(p_with, 'msg-' || mid, case when p.is_master then p.name || ' (organizador)' else p.name end, left(b, 120), '#/chat/' || p.id);
  end if;
  -- guarda 90 dias; conversas com o organizador ficam, porque falam de pagamento
  delete from public.messages m where m.created_at < app.now() - interval '90 days'
    and (m.to_id is null or not exists (select 1 from public.profiles q where q.is_master and q.id in (m.from_id, m.to_id)));
end $$;

-- Cada um apaga o que escreveu. Na sala, o master também modera, e isso fica registrado.
create function public.chat_delete(p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('any'); m public.messages;
begin
  select * into m from public.messages where id = p_id;
  if m.id is null or p.status = 'blocked' or not (m.from_id = p.id or m.to_id is null and p.is_master and p.status = 'approved') then raise exception 'Você não pode apagar esta mensagem.'; end if;
  delete from public.messages where id = p_id;
  if m.from_id <> p.id then perform app.log(p.id, 'mensagem_apagada', jsonb_build_object('participante', (select name from public.profiles where id = m.from_id))); end if;
end $$;

create function public.chat_list() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); lr jsonb;
begin
  select jsonb_build_object('body', m.body, 'at', m.created_at, 'name', q.name) into lr
    from public.messages m join public.profiles q on q.id = m.from_id where m.to_id is null order by m.id desc limit 1;
  return jsonb_build_object('room', lr, 'room_unread', app.room_unread(p.id),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'status', q.status, 'master', q.is_master, 'photo', left(md5(b.avatar), 8),
        'body', l.body, 'at', l.created_at, 'mine', l.from_id = p.id,
        'unread', (select count(*) from public.messages m where m.to_id = p.id and m.from_id = q.id and m.read_at is null)) order by l.id desc nulls last, q.is_master desc, q.name), '[]')
      from public.profiles q left join public.bios b on b.user_id = q.id
        left join lateral (select * from public.messages m where m.to_id is not null and least(m.from_id, m.to_id) = least(p.id, q.id)
          and greatest(m.from_id, m.to_id) = greatest(p.id, q.id) order by m.id desc limit 1) l on true
      where q.id <> p.id and (q.status = 'approved' or p.is_master and q.status = 'pending')));
end $$;

-- As fotos são baixadas uma vez e guardadas no aparelho. As listas mandam só a marca de cada foto.
create function public.avatars(p_ids uuid[]) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_object_agg(user_id, avatar), '{}') from public.bios where user_id = any(p_ids[1:100]) and avatar is not null);
end $$;

-- ---------- Funções já existentes, com os acréscimos ----------
create or replace function public.boot() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me('any'); s public.settings;
begin
  select * into s from public.settings;
  return jsonb_build_object('me', to_jsonb(p), 'today', app.today(), 'settings', to_jsonb(s) - 'id' - case when p.status = 'approved' then '' else 'payment_info' end,
    'unread', (select count(*) from public.messages m where m.to_id = p.id and m.read_at is null),
    'room', p.status = 'approved' and app.room_unread(p.id), 'organizer', app.organizer(), 'pending', case when p.is_master and p.status = 'approved' then (select count(*) from public.profiles where status = 'pending') else 0 end,
    'push_key', (select vapid_public from app.config),
    'market', jsonb_build_object('open', app.market_is_open(), 'session', app.is_session(app.today()),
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
create or replace function public.home() returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); s public.settings; t date := app.today(); m date := app.month_of(app.today()); r record; mine jsonb; last_m date;
begin
  select * into s from public.settings;
  if t between s.start_date and s.end_date then
    select x.position, x.ret, x.equity_end, (select count(*) from app.standings('month', m, 0)) n into r
      from app.standings('month', m, 0) x where x.user_id = p.id;
    if found then mine := jsonb_build_object('position', r.position, 'ret', r.ret, 'equity', r.equity_end, 'players', r.n); end if;
  end if;
  select max(period) into last_m from public.closings where kind = 'month';
  return jsonb_build_object('mine', mine, 'last_month', last_m,
    'winners', (select coalesce(jsonb_agg(jsonb_build_object('id', w.user_id, 'name', q.name, 'place', w.place) order by w.place, q.name), '[]')
      from app.trophies() w join public.profiles q on q.id = w.user_id where w.kind = 'month' and w.period = last_m),
    'has_bio', exists (select 1 from public.bios b where b.user_id = p.id and b.answers <> '{}'),
    'players', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'photo', left(md5(b.avatar), 8), 'motto', b.answers->>'lema') order by q.name), '[]')
      from public.profiles q left join public.bios b on b.user_id = q.id where q.status = 'approved' and q.plays));
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure sig from pg_proc p where pronamespace = 'public'::regnamespace and proname in ('chat_list','chat_read','chat_send','chat_delete','avatars') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;
revoke all on all functions in schema app from public;
