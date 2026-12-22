-- Página inicial e perfis dos participantes.

create table public.bios (
  user_id uuid primary key references public.profiles on delete cascade,
  avatar text check (avatar ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$' and length(avatar) <= 40000),
  answers jsonb not null default '{}',
  updated_at timestamptz not null
);
alter table public.bios enable row level security;
revoke all on public.bios from public, anon, authenticated;

-- Regras que quem ainda não tem conta pode ver na página inicial.
create function public.public_info() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('start_date', start_date, 'end_date', end_date, 'initial_capital', initial_capital, 'monthly_fee', monthly_fee,
    'monthly_split', monthly_split, 'annual_split', annual_split) from public.settings $$;

-- Prêmios conquistados. A colocação do título considera só quem concorria.
create function app.trophies() returns table (user_id uuid, kind text, period date, place int, prize numeric) language sql stable as $$
  select r.user_id, r.kind, r.period, (rank() over (partition by r.kind, r.period order by r.position))::int, r.prize
  from public.results r where r.eligible and r.prize > 0 $$;

create function public.home() returns jsonb language plpgsql security definer set search_path = '' as $$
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
    'players', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'avatar', b.avatar, 'motto', b.answers->>'lema') order by q.name), '[]')
      from public.profiles q left join public.bios b on b.user_id = q.id where q.status = 'approved' and q.plays));
end $$;

create function public.profile(p_user uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.profiles; b public.bios; s public.settings; t date := app.today(); mo jsonb; ye jsonb;
begin
  perform app.me();
  select * into p from public.profiles where id = p_user and status = 'approved';
  if p.id is null then raise exception 'Participante não encontrado.'; end if;
  select * into b from public.bios where user_id = p_user;
  select * into s from public.settings;
  if t >= s.start_date then
    select jsonb_build_object('position', x.position, 'ret', x.ret) into mo from app.standings('month', app.month_of(least(t, s.end_date)), 0) x where x.user_id = p_user;
    select jsonb_build_object('position', x.position, 'ret', x.ret) into ye from app.standings('year', s.start_date, 0) x where x.user_id = p_user;
  end if;
  return jsonb_build_object('id', p.id, 'name', p.name, 'is_master', p.is_master, 'plays', p.plays, 'joined_on', p.joined_on,
    'avatar', b.avatar, 'answers', coalesce(b.answers, '{}'), 'month', mo, 'year', ye,
    'trades', (select count(*) from public.trades where user_id = p_user and not voided and side <> 'split'),
    'stocks', (select coalesce(jsonb_agg(ticker order by ticker), '[]') from public.positions where user_id = p_user),
    'trophies', (select coalesce(jsonb_agg(jsonb_build_object('kind', w.kind, 'period', w.period, 'place', w.place) order by w.period desc, w.kind desc), '[]')
      from app.trophies() w where w.user_id = p_user));
end $$;

create function public.save_profile(p_answers jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me(); k text; v text; out jsonb := '{}';
begin
  if jsonb_typeof(p_answers) is distinct from 'object' then raise exception 'Dados inválidos.'; end if;
  for k, v in select * from jsonb_each_text(p_answers) loop
    if k not in ('lema','desde','estilo','acao','primeira','melhor','tombo','compra','venda','queda','inspira','plano') then raise exception 'Pergunta desconhecida.'; end if;
    v := trim(regexp_replace(coalesce(v, ''), '\s+', ' ', 'g'));
    continue when v = '';
    if char_length(v) > 140 then raise exception 'Cada resposta tem no máximo 140 caracteres.'; end if;
    if k = 'desde' and (v !~ '^\d{4}$' or v::int not between 1950 and extract(year from app.today())) then raise exception 'Informe o ano com quatro números.'; end if;
    if k = 'estilo' and v not in ('Conservador','Moderado','Arrojado') then raise exception 'Escolha um perfil da lista.'; end if;
    if k = 'acao' then v := upper(v); if v !~ '^[A-Z][A-Z0-9]{3}([3-8]|11)$' then raise exception 'Informe o código da ação, como PETR4.'; end if; end if;
    out := out || jsonb_build_object(k, v);
  end loop;
  insert into public.bios(user_id, answers, updated_at) values (p.id, out, app.now())
    on conflict (user_id) do update set answers = excluded.answers, updated_at = excluded.updated_at;
end $$;

create function public.save_avatar(p_avatar text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.profiles := app.me();
begin
  if p_avatar is not null and (length(p_avatar) > 40000 or p_avatar !~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$') then raise exception 'Imagem inválida ou grande demais.'; end if;
  insert into public.bios(user_id, avatar, updated_at) values (p.id, p_avatar, app.now())
    on conflict (user_id) do update set avatar = excluded.avatar, updated_at = excluded.updated_at;
end $$;

-- O perfil é público entre os participantes: o master pode limpar um conteúdo impróprio, e isso fica registrado.
create function public.admin_clear_bio(p_user uuid) returns void language plpgsql security definer set search_path = '' as $$
declare u public.profiles := app.me('master');
begin
  delete from public.bios where user_id = p_user;
  perform app.log(u.id, 'perfil_limpo', jsonb_build_object('participante', (select name from public.profiles where id = p_user)));
end $$;

create or replace function app.backup_tables() returns text[] language sql immutable as $$
  select array['settings','holidays','profiles','bios','assets','quotes','daily_prices','orders','trades','positions','corporate_events',
    'ledger','cdi','ibov','snapshots','payments','closings','results','audit'] $$;

-- A carteira mudou de endereço no app: o aviso de ordem abre direto nela.
create or replace function app.on_order_closed() returns trigger language plpgsql as $$
declare t public.trades; what text := case new.side when 'buy' then 'Compra' else 'Venda' end;
begin
  if new.status = 'filled' then
    select * into t from public.trades where order_id = new.id order by id desc limit 1;
    perform app.notify(new.user_id, 'ordem-' || new.id, what || ' executada',
      t.qty || ' ' || new.ticker || ' a ' || app.brl(t.price) || case when t.qty < new.qty then ' (de ' || new.qty || ' pedidas)' else '' end, '#/carteira');
  elsif new.status in ('rejected','expired') or (new.status = 'canceled' and new.note is not null and new.note <> 'Acesso bloqueado') then
    perform app.notify(new.user_id, 'ordem-' || new.id, what || ' não executada', new.qty || ' ' || new.ticker || '. ' || coalesce(new.note, ''), '#/carteira');
  end if;
  return null;
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p where pronamespace = 'public'::regnamespace
      and proname in ('public_info','home','profile','save_profile','save_avatar','admin_clear_bio') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;
grant execute on function public.public_info() to anon;
revoke all on all functions in schema app from public;
