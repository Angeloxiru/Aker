-- Torneio Aker: tabelas.
-- Nenhuma tabela é acessível direto pelo navegador: RLS ligada e sem políticas.
-- Todo acesso passa pelas funções do arquivo _api.sql, que validam quem chama.

create schema if not exists app; -- interno, nunca exposto pela API

create table public.settings (
  id int primary key default 1 check (id = 1),
  start_date date not null default '2027-01-01',
  end_date date not null default '2027-12-31',
  initial_capital numeric(14,2) not null default 100000 check (initial_capital > 0),
  monthly_fee numeric(10,2) not null default 10 check (monthly_fee >= 0),
  market_open time not null default '10:00',
  market_close time not null default '17:55',
  order_delay_minutes int not null default 15 check (order_delay_minutes between 0 and 120),
  monthly_split numeric[] not null default '{50,25,10}',
  annual_split numeric[] not null default '{50,20,15,10,5}',
  prize_requires_payment boolean not null default true
);
insert into public.settings default values;

create table app.config (
  id int primary key default 1 check (id = 1),
  project_url text,
  robot_secret text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
  events_checked_at timestamptz,
  cdi_checked_at timestamptz,
  last_run_at timestamptz,
  last_run_note text
);
insert into app.config default values;

-- open_at nulo = sem pregão; preenchido = abre mais tarde nesse dia.
create table public.holidays (date date primary key, name text not null, open_at time);
insert into public.holidays values
  ('2027-01-01','Confraternização Universal',null),
  ('2027-02-08','Carnaval',null),
  ('2027-02-09','Carnaval',null),
  ('2027-02-10','Quarta-feira de Cinzas','13:00'),
  ('2027-03-26','Sexta-feira Santa',null),
  ('2027-04-21','Tiradentes',null),
  ('2027-05-27','Corpus Christi',null),
  ('2027-09-07','Independência',null),
  ('2027-10-12','Nossa Senhora Aparecida',null),
  ('2027-11-02','Finados',null),
  ('2027-11-15','Proclamação da República',null),
  ('2027-12-24','Véspera de Natal',null),
  ('2027-12-31','Último dia do ano',null);

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (length(name) between 2 and 40),
  status text not null default 'pending' check (status in ('pending','approved','blocked')),
  is_master boolean not null default false,
  plays boolean not null default true,       -- falso = só administra
  joined_on date,
  created_at timestamptz not null default now()
);

create table public.assets (
  ticker text primary key check (ticker ~ '^[A-Z][A-Z0-9]{3}([3-8]|11)$'),
  name text not null default '',
  active boolean not null default true
);

create table public.quotes (
  ticker text primary key references public.assets,
  price numeric(14,4) not null check (price > 0),
  prev_close numeric(14,4),
  market_time timestamptz not null,          -- quando o preço se formou na bolsa
  fetched_at timestamptz not null default now()
);

-- Preços com horário real de mercado; só o robô grava e só eles executam ordens.
create table public.ticks (
  ticker text not null, market_time timestamptz not null,
  price numeric(14,4) not null check (price > 0),
  primary key (ticker, market_time)
);
create table public.daily_prices (
  ticker text not null, date date not null, price numeric(14,4) not null,
  market_time timestamptz not null, primary key (ticker, date)
);

create table public.orders (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles on delete cascade,
  ticker text not null references public.assets,
  side text not null check (side in ('buy','sell')),
  kind text not null check (kind in ('market','limit')),
  qty int not null check (qty between 1 and 10000000),
  limit_price numeric(14,2) check (limit_price > 0),
  status text not null default 'open' check (status in ('open','filled','rejected','canceled','expired')),
  created_at timestamptz not null,
  cancel_requested_at timestamptz,
  closed_at timestamptz,
  note text,
  check ((kind = 'limit') = (limit_price is not null))
);
create index on public.orders (status, ticker);
create index on public.orders (user_id, id desc);

create table public.trades (
  id bigint generated always as identity primary key,
  order_id bigint references public.orders on delete cascade,
  user_id uuid not null references public.profiles on delete cascade,
  ticker text not null references public.assets,
  side text not null check (side in ('buy','sell','split')),
  qty int not null,                          -- em 'split' é a diferença (pode ser negativa)
  price numeric(14,4) not null,
  traded_at timestamptz not null,
  date date not null,
  voided boolean not null default false
);
create index on public.trades (user_id, ticker);

create table public.positions (
  user_id uuid not null references public.profiles on delete cascade,
  ticker text not null references public.assets,
  qty int not null check (qty > 0),
  avg_cost numeric(16,6) not null,
  primary key (user_id, ticker)
);

create table public.corporate_events (
  id bigint generated always as identity primary key,
  ticker text not null references public.assets,
  ex_date date not null,
  kind text not null check (kind in ('provento','split')),
  value numeric(18,8) not null check (value > 0), -- R$/ação, ou fator (2 = desdobra 1:2)
  source text not null default 'robo',
  ignored boolean not null default false,
  applied_at timestamptz,
  unique (ticker, ex_date, kind)
);

-- O caixa de cada um é a soma deste extrato.
create table public.ledger (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles on delete cascade,
  date date not null,
  kind text not null check (kind in ('aporte','compra','venda','cdi','provento','fracao','ajuste')),
  amount numeric(18,6) not null,
  detail text,
  trade_id bigint references public.trades on delete cascade,
  event_id bigint references public.corporate_events
);
create index on public.ledger (user_id, date);
create unique index on public.ledger (user_id, date) where kind = 'cdi';
create unique index on public.ledger (user_id) where kind = 'aporte';

create table public.cdi (date date primary key, rate numeric(12,8) not null, accrued boolean not null default false);

create table public.snapshots (
  user_id uuid not null references public.profiles on delete cascade,
  date date not null, equity numeric(18,2) not null, primary key (user_id, date)
);

create table public.payments (
  user_id uuid not null references public.profiles on delete cascade,
  month date not null check (extract(day from month) = 1),
  amount numeric(10,2) not null, paid_at timestamptz not null default now(),
  primary key (user_id, month)
);

-- period = primeiro dia do mês; kind 'year' guarda o resultado final.
create table public.closings (
  kind text not null check (kind in ('month','year')), period date not null,
  pool numeric(12,2) not null, closed_at timestamptz not null default now(),
  primary key (kind, period)
);
create table public.results (
  kind text not null, period date not null,
  user_id uuid not null references public.profiles on delete cascade,
  position int not null, equity_start numeric(18,2) not null, equity_end numeric(18,2) not null,
  ret numeric(14,8) not null, eligible boolean not null, prize numeric(12,2) not null,
  primary key (kind, period, user_id),
  foreign key (kind, period) references public.closings on delete cascade
);

create table public.audit (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(), actor uuid, action text not null, detail jsonb
);

do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;
revoke all on schema app from public;

-- Units são o único final 11 aceito (os demais são FIIs e ETFs). O master pode incluir outras.
insert into public.assets (ticker, name) values
 ('PETR4','Petrobras PN'),('PETR3','Petrobras ON'),('VALE3','Vale'),('ITUB4','Itaú Unibanco'),('BBDC4','Bradesco PN'),
 ('BBDC3','Bradesco ON'),('BBAS3','Banco do Brasil'),('ITSA4','Itaúsa'),('ABEV3','Ambev'),('B3SA3','B3'),('WEGE3','WEG'),
 ('SUZB3','Suzano'),('RENT3','Localiza'),('PRIO3','PRIO'),('RADL3','RD Saúde'),('RDOR3','Rede D''Or'),('RAIL3','Rumo'),
 ('GGBR4','Gerdau'),('CSNA3','CSN'),('VIVT3','Vivo'),('TIMS3','TIM'),('LREN3','Lojas Renner'),('MGLU3','Magazine Luiza'),
 ('CMIG4','Cemig'),('CPFE3','CPFL Energia'),('EGIE3','Engie Brasil'),('ISAE4','ISA Energia'),('SBSP3','Sabesp'),
 ('BBSE3','BB Seguridade'),('PSSA3','Porto'),('HAPV3','Hapvida'),('FLRY3','Fleury'),('TOTS3','Totvs'),('CSAN3','Cosan'),
 ('UGPA3','Ultrapar'),('VBBR3','Vibra'),('MULT3','Multiplan'),('CYRE3','Cyrela'),('KLBN4','Klabin PN'),
 ('SANB11','Santander Brasil Unit'),('TAEE11','Taesa Unit'),('KLBN11','Klabin Unit'),('BPAC11','BTG Pactual Unit'),
 ('ENGI11','Energisa Unit'),('ALUP11','Alupar Unit'),('SAPR11','Sanepar Unit'),('IGTI11','Iguatemi Unit');
