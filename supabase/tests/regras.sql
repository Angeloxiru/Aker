\set QUIET on
set client_min_messages = warning;
-- relógio controlado só no teste
create table app.clock(t timestamptz); insert into app.clock values (now());
create or replace function app.now() returns timestamptz language sql volatile as $$ select t from app.clock $$;
create function app.at(p text) returns void language sql as $$ update app.clock set t = (p || ' America/Sao_Paulo')::timestamptz $$;
create function app.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'FALHOU %: obtido %, esperado %', msg, a, b; end if; raise info 'ok  %', msg; end $$;
create function app.fails(q text, pat text, msg text) returns void language plpgsql as $$
begin begin execute q; exception when others then
  if sqlerrm like pat then raise info 'ok  %', msg; return; end if; raise exception 'FALHOU %: %', msg, sqlerrm; end;
  raise exception 'FALHOU %: deveria recusar', msg; end $$;
create function app.ts(p text) returns numeric language sql as $$ select extract(epoch from (p || ' America/Sao_Paulo')::timestamptz) $$;
-- robô alimenta uma cotação com ticks [[hora, preço]]
create function app.robo(p_t text, d text, ticks jsonb) returns void language plpgsql as $$
declare l jsonb := ticks->-1; begin
  perform public.robot_ingest(jsonb_build_object('quotes', jsonb_build_array(jsonb_build_object('ticker', p_t, 'name', p_t,
    'price', l->1, 'prev_close', 10, 'market_time', app.ts(d || ' ' || (l->>0)),
    'ticks', (select jsonb_agg(jsonb_build_array(app.ts(d || ' ' || (x->>0)), x->1)) from jsonb_array_elements(ticks) x)))));
end $$;
create function app.como(p text) returns void language sql as $$ select set_config('test.uid', (select id::text from auth.users where email = p), false) $$;

select app.at('2026-12-28 10:00');
update app.config set project_url = 'https://x' where id = 1;
insert into auth.users(email, raw_user_meta_data) values ('m@x','{"name":"Mestre"}'),('a@x','{"name":"Ana"}'),('b@x','{"name":"Bia"}'),('c@x','{"name":"Caio"}'),('d@x','{"name":"Davi"}');
select app.promote_master('m@x', false);
select app.como('a@x');
select app.fails('select public.portfolio(auth.uid())', '%não liberado%', 'pendente não vê nada');
select app.fails('select public.admin_overview(''2027-01-01'')', '%não liberado%', 'pendente não administra');
select app.como('m@x');
select public.admin_set_status(id, 'approved') from public.profiles where name in ('Ana','Bia','Caio');
select app.eq((select joined_on from public.profiles where name='Ana'), '2027-01-01'::date, 'liberado antes do início entra em 01/01');
select public.admin_set_payment(id, '2027-01-01', true) from public.profiles where name in ('Ana','Bia','Caio');
select app.como('a@x');
select app.fails('select public.admin_overview(''2027-01-01'')', '%master%', 'participante não administra');
select app.eq((public.portfolio(auth.uid())->>'equity')::numeric, 100000::numeric, 'capital inicial 100 mil');

-- avisos
select app.como('d@x');
select app.fails($$select public.push_subscribe('https://fcm.googleapis.com/a','k','a')$$, '%não liberado%', 'pendente não liga avisos');
select app.como('a@x');
select app.fails($$select public.push_subscribe('https://exemplo.com/a','k','a')$$, '%compatível%', 'recusa endereço que não é serviço de aviso');
select public.push_subscribe('https://fcm.googleapis.com/ana','k','a');
select app.eq((select jsonb_agg(i->>'title') from jsonb_array_elements(public.robot_notices()->'items') i), '["Avisos ligados"]'::jsonb, 'aviso de confirmação');
select app.eq(jsonb_array_length(public.robot_notices()->'items'), 0, 'aviso não se repete');

-- 04/01/2027: primeiro pregão
select app.at('2027-01-04 09:59');
select app.robo('PETR4','2027-01-04','[]'::jsonb || '[["09:58",10]]');
select public.place_order('PETR4','buy','market',100);
select app.eq((select valid_from from public.orders where status = 'open'), (select (app.today() + app.open_time(app.today())) at time zone 'America/Sao_Paulo'), 'antes da abertura, agenda para o mesmo dia');
select public.cancel_order((select id from public.orders where status = 'open'));
select app.eq((select status from public.orders order by id desc limit 1), 'canceled', 'agendada a mercado pode ser cancelada antes da abertura');
delete from public.orders; alter sequence public.orders_id_seq restart;
select app.at('2027-01-04 14:00:10');
select app.robo('PETR4','2027-01-04','[["13:44",10],["13:45",10]]');
select app.eq((select price from public.quotes where ticker='PETR4'), 10::numeric(14,4), 'tela atrasada mostra 10');
-- Ana viu em tempo real que PETR4 foi a 11 e envia a compra
select public.place_order('PETR4','buy','market',1000);
select app.fails($$select public.place_order('PETR4','buy','market',9100)$$, '%Caixa insuficiente%', 'conta ordens abertas no caixa');
select app.fails($$select public.place_order('PETR4','sell','market',1)$$, '%0 ações livres%', 'não vende o que não tem');
select app.fails($$select public.cancel_order((select max(id) from public.orders))$$, '%não pode ser cancelada%', 'ordem a mercado não cancela');
select app.at('2027-01-04 14:10');
select app.robo('PETR4','2027-01-04','[["13:50",10],["13:55",10]]');
select app.eq((select status from public.orders where id=1), 'open', 'preço anterior ao envio não executa');
select app.at('2027-01-04 14:20');
select app.robo('PETR4','2027-01-04','[["14:00",10],["14:01",11],["14:02",11.2]]');
select app.eq((select price from public.trades where order_id=1), 11::numeric(14,4), 'ANTI-ANTECIPAÇÃO: executa a 11, não a 10');
select app.eq((public.portfolio(auth.uid())->>'cash')::numeric, 89000::numeric, 'caixa após compra');

-- espera mínima de 15 min mesmo com fonte em tempo real
select app.como('b@x');
select public.place_order('PETR4','buy','market',100);
select app.at('2027-01-04 14:25'); select app.robo('PETR4','2027-01-04','[["14:24",11]]');
select app.eq((select status from public.orders where id=2), 'open', 'ordem espera 15 minutos');
select app.at('2027-01-04 14:36'); select app.robo('PETR4','2027-01-04','[["14:35",12]]');
select app.eq((select price from public.trades where order_id=2), 11::numeric(14,4), 'usa o primeiro preço após o envio');

-- limite + cancelamento não dá opção grátis
select public.place_order('PETR4','buy','limit',100,10.50);
select app.at('2027-01-04 15:00'); select public.cancel_order(3);
select app.at('2027-01-04 15:16'); select app.robo('PETR4','2027-01-04','[["14:50",10.40],["14:55",13]]');
select app.eq((select price from public.trades where order_id=3), 10.40::numeric(14,4), 'cancelar não desfaz preço já formado');
select public.place_order('PETR4','buy','limit',100,10);
select app.at('2027-01-04 15:20'); select public.cancel_order(4);
select app.at('2027-01-04 15:40'); select app.robo('PETR4','2027-01-04','[["15:21",9.50]]');
select app.eq((select status from public.orders where id=4), 'canceled', 'preço após o cancelamento não executa');
-- limite não executa no preço da tela se o mercado real já subiu
select public.place_order('PETR4','buy','limit',100,12);
select app.at('2027-01-04 16:00'); select app.robo('PETR4','2027-01-04','[["15:39",11],["15:41",13]]');
select app.eq((select status from public.orders where id=5), 'open', 'limite ignora preço defasado');
select public.cancel_order(5);

-- execução parcial quando o preço sobe
select app.como('c@x');
select public.place_order('PETR4','buy','market',7600);
select app.at('2027-01-04 16:16'); select app.robo('PETR4','2027-01-04','[["16:01",20]]');
select app.eq((select qty from public.trades where order_id=6), 5000, 'compra ajustada ao caixa');
select app.eq((public.portfolio(auth.uid())->>'cash')::numeric, 0::numeric, 'caixa nunca negativo');

-- sem negócio após o envio: expira no dia seguinte
select app.at('2027-01-04 17:54'); select public.place_order('PETR4','sell','market',10);
select app.fails($$select public.robot_ingest('{"quotes":[{"ticker":"HGLG12","price":1,"market_time":1}]}')$$, '%check%', 'ativo fora do padrão é recusado');
select app.at('2027-01-05 08:00'); select public.robot_ingest('{}');
select app.eq((select status from public.orders where id=7), 'expired', 'ordem sem preço expira');

-- CDI sobre o caixa parado
select public.robot_ingest('{"cdi":[{"date":"2027-01-04","rate":0.05}]}');
select app.eq((select amount from public.ledger l join public.profiles p on p.id=user_id where kind='cdi' and name='Ana'), 44.5::numeric(18,6), 'CDI de 0,05% sobre 89.000');
select public.robot_ingest('{"cdi":[{"date":"2027-01-04","rate":0.05}]}');
select app.eq((select count(*) from public.ledger where kind='cdi'), 3::bigint, 'CDI não duplica e pula quem está sem caixa');

-- provento e desdobramento
select public.robot_ingest('{"events":[{"ticker":"PETR4","ex_date":"2027-01-05","kind":"provento","value":0.5},{"ticker":"PETR4","ex_date":"2027-01-05","kind":"split","value":2}]}');
select app.eq((select amount from public.ledger l join public.profiles p on p.id=user_id where kind='provento' and name='Ana'), 500::numeric(18,6), 'provento sobre 1000 ações');
select app.eq((select qty from public.positions po join public.profiles p on p.id=user_id where name='Ana'), 2000, 'desdobramento 1:2');
select app.eq((select avg_cost from public.positions po join public.profiles p on p.id=user_id where name='Ana'), 5.5::numeric(16,6), 'custo médio ajustado');
select app.at('2027-01-05 10:30'); select app.robo('PETR4','2027-01-05','[["10:15",6]]');
select app.eq(app.equity((select id from public.profiles where name='Ana'), '2027-01-05'), 101544.5::numeric, 'patrimônio = caixa + CDI + provento + ações');

-- permissões reais do banco
select app.eq(has_function_privilege('anon','public.portfolio(uuid)','execute'), false, 'anônimo sem acesso');
select app.eq(has_function_privilege('authenticated','public.robot_ingest(jsonb)','execute'), false, 'participante não chama o robô');
select app.eq(has_table_privilege('authenticated','public.orders','select,insert,update,delete'), false, 'participante sem acesso direto às tabelas');
select app.eq(has_schema_privilege('authenticated','app','usage'), false, 'esquema interno fechado');

-- a API do Supabase recusa UPDATE e DELETE sem WHERE
select app.eq((select count(*) from pg_proc, regexp_split_to_table(prosrc, ';') st
  where pronamespace in ('app'::regnamespace,'public'::regnamespace)
    and proname <> 'at' and st ~* '\m(update|delete from) (public|app)\.' and st !~* '\mwhere\M'), 0::bigint, 'nenhum UPDATE ou DELETE sem WHERE');

select app.eq((select count(*) from app.notices where key like 'ordem-%' and title in ('Compra executada','Venda executada')) > 0, true, 'ordem executada gera aviso');
select app.eq((select count(*) from app.notices n join auth.users u on u.id = n.user_id where u.email <> 'a@x'), 0::bigint, 'quem não ligou não gera aviso');

-- volume mínimo
select app.at('2027-01-27 11:00'); select app.como('a@x');
select public.robot_lookup(jsonb_build_object('ticker','CGRA4','price',21,'market_time',app.ts('2027-01-27 10:40'),'turnover',90000));
select app.fails($$select public.place_order('CGRA4','buy','market',1)$$, '%negocia pouco%', 'ação pouco negociada não pode ser comprada');
select app.como('m@x'); select public.admin_asset('CGRA4','',true); select app.como('a@x');
select public.place_order('CGRA4','buy','market',1);
delete from public.orders where ticker = 'CGRA4';
select app.eq((select (x->>'ativo') from jsonb_array_elements(public.audit_log()) a, lateral (select a->'detail' x) z where a->>'action' = 'ativo_alterado' limit 1), 'CGRA4', 'todos veem a decisão do master');

select app.como('m@x'); select public.admin_settings('{"monthly_fee":10,"market_close":"17:00"}'); select public.admin_settings('{"monthly_fee":10}');
select app.eq((select string_agg(detail::text, '|') from public.audit where action = 'regras_alteradas'), '{"market_close": "17:00:00"}', 'registro mostra só a regra que mudou');
select public.admin_settings('{"market_close":"17:55"}'); select app.como('a@x');

-- Ibovespa
select public.robot_ingest('{"ibov":[{"date":"2026-12-30","close":100000},{"date":"2027-01-04","close":101000},{"date":"2027-01-27","close":110000}]}');
select app.eq((public.ranking('month','2027-01-01')->'bench'->>'ibov')::numeric(8,4), 0.1000::numeric(8,4), 'Ibovespa do mês parte do último fechamento de 2026');
select app.eq((select (x->>'ibov')::numeric from jsonb_array_elements(public.portfolio(auth.uid())->'series') x where x->>'date' = '2027-01-04'), 101000::numeric, 'gráfico compara com o Ibovespa');

-- cota da brapi: 1000 por mês, 3 pregões restantes (27, 28 e 29)
insert into app.brapi_usage values ('2027-01-05', 991);
select app.eq((select array_agg(public.robot_brapi_take(false)) from generate_series(1,4)), '{t,t,t,f}'::boolean[], 'cota da brapi é dividida pelos pregões');

-- lembrete de taxa
insert into app.push_subs select 'https://fcm.googleapis.com/caio', id, 'k', 'a', app.now() from auth.users where email = 'c@x';
delete from public.payments where user_id = (select id from auth.users where email = 'c@x');
select public.robot_ingest('{}'); select app.eq((select count(*) from app.notices where key like 'taxa-%'), 0::bigint, 'depois do vencimento não lembra');
create temp table hora as select app.now() t; select app.at('2027-01-06 12:00');
select app.fee_reminders(); select app.fee_reminders();
select app.at(to_char((select t from hora) at time zone 'America/Sao_Paulo', 'YYYY-MM-DD HH24:MI:SS'));
select app.eq((select string_agg(body, '|') from app.notices where key like 'taxa-%'), 'Falta 1 mês, R$ 10,00. Pague até 10/01 para concorrer neste mês.', 'lembrete de taxa sai uma vez, só para quem deve');
insert into public.payments(user_id, month, amount) select id, '2027-01-01', 10 from auth.users where email = 'c@x';

-- perfis
select app.como('a@x');
select app.fails($$select public.save_profile(jsonb_build_object('lema', repeat('a', 141)))$$, '%140%', 'resposta passa de 140 caracteres');
select app.fails($$select public.save_profile('{"senha":"x"}')$$, '%desconhecida%', 'só aceita as perguntas do perfil');
select app.fails($$select public.save_profile('{"desde":"3000"}')$$, '%ano%', 'ano inválido');
select app.fails($$select public.save_avatar('data:image/svg+xml;base64,AAAA')$$, '%inválida%', 'foto só em JPEG');
select public.save_profile(jsonb_build_object('lema', repeat('ã', 140), 'acao', 'wege3', 'plano', '  comprar   e esperar ', 'venda', ''));
select public.save_avatar('data:image/jpeg;base64,AAAA');
select app.como('b@x');
select app.eq((select (public.profile(id)->'answers') - 'lema' from public.profiles where name = 'Ana'), '{"acao":"WEGE3","plano":"comprar e esperar"}'::jsonb, 'outro participante lê o perfil');
select app.eq((select public.avatars(array[id])->>(id::text) from public.profiles where name = 'Ana'), 'data:image/jpeg;base64,AAAA', 'foto baixada à parte');
select app.eq((select length(x->>'photo') from jsonb_array_elements(public.home()->'players') x where x->>'name' = 'Ana'), 8, 'lista traz só a marca da foto');
select app.eq((public.home()->'mine'->>'players')::int, 3, 'página inicial mostra a posição no mês');
select app.como('d@x');
select app.fails($$select public.home()$$, '%não liberado%', 'pendente não vê participantes');
select app.eq((select has_function_privilege('anon','public.public_info()','execute') and not has_function_privilege('anon','public.home()','execute')
  and not has_function_privilege('anon','public.profile(uuid)','execute') and not has_table_privilege('authenticated','public.bios','select')), true, 'sem conta só vê as regras');
select app.eq((select string_agg(k, ',' order by k) from jsonb_object_keys(public.public_info()) k), 'annual_split,end_date,fee_day,initial_capital,monthly_fee,monthly_split,rehearsal,start_date', 'regras públicas não expõem mais nada');

-- chat (Davi ainda não foi liberado)
create function app.quem(p text) returns uuid language sql as $$ select id from public.profiles where name = p $$;
select app.como('d@x');
select public.chat_send('  Oi, sou amigo da Ana  ', app.quem('Mestre'));
select app.eq((public.boot()->'settings') ? 'payment_info', false, 'pendente não vê a chave de pagamento');
select app.eq((public.boot()->>'organizer')::uuid, app.quem('Mestre'), 'pendente sabe quem é o organizador');
select app.fails('select public.chat_send(''x'')', '%não liberado%', 'pendente não entra na sala');
select app.fails('select public.chat_read()', '%não liberado%', 'pendente não lê a sala');
select app.fails('select public.chat_send(''x'', app.quem(''Ana''))', '%não disponível%', 'pendente só fala com o organizador');
select app.fails('select public.chat_list()', '%não liberado%', 'pendente não lista participantes');
select app.como('a@x');
select app.fails('select public.chat_send(''x'', app.quem(''Davi''))', '%não disponível%', 'participante não fala com pendente');
select app.fails($$select public.chat_send(repeat('a', 501))$$, '%500%', 'mensagem passa de 500 caracteres');
select public.chat_send('Bom dia, leões');
select public.chat_send('Segredo', app.quem('Bia'));
select app.fails('select public.chat_delete((select id from public.messages where body like ''Oi, sou%''))', '%não pode%', 'ninguém apaga mensagem de outro');
select app.como('b@x');
select app.eq((public.boot()->>'unread')::int, 1, 'mensagem privada nova');
select app.eq((public.boot()->>'room')::boolean, true, 'novidade na sala');
select app.eq(public.chat_read()->'messages'->0->>'name', 'Ana', 'sala mostra quem escreveu');
select app.eq((public.boot()->>'room')::boolean, false, 'abrir a sala marca como lida');
select app.eq(public.chat_read(app.quem('Ana'))->'messages'->0->>'body', 'Segredo', 'conversa privada chega');
select app.eq((public.boot()->>'unread')::int, 0, 'abrir a conversa marca como lida');
select app.eq(jsonb_array_length(public.chat_read(app.quem('Ana'), (select max(id) from public.messages))->'messages'), 0, 'só busca o que é novo');
select app.como('c@x');
select app.eq(public.chat_list()::text like '%Segredo%' or public.chat_read(app.quem('Ana'))::text like '%Segredo%' or public.chat_read()::text like '%Segredo%', false, 'terceiro não vê conversa privada');
select app.como('m@x');
select app.eq(public.chat_list()::text like '%Segredo%' or public.admin_backup()::text like '%Segredo%', false, 'master não vê conversa de outros, nem na cópia');
select app.eq((public.boot()->>'pending')::int, 1, 'master vê cadastro pendente');
select app.eq(public.chat_read(app.quem('Davi'))->'messages'->0->>'body', 'Oi, sou amigo da Ana', 'master lê antes de liberar');
select public.chat_send('Quem te convidou?', app.quem('Davi'));
select public.admin_settings('{"payment_info":" pix: teste "}');
select public.chat_delete((select id from public.messages where body = 'Bom dia, leões'));
select app.eq((select count(*) from public.audit where action = 'mensagem_apagada'), 1::bigint, 'moderação fica registrada');
select app.fails('select public.chat_delete((select id from public.messages where body = ''Segredo''))', '%não pode%', 'master não mexe em conversa privada');
select app.como('d@x');
select app.eq((public.boot()->>'unread')::int, 1, 'pendente recebe a resposta');
select app.como('a@x');
select app.eq(public.boot()->'settings'->>'payment_info', 'pix: teste', 'liberado vê a chave de pagamento');
select app.eq((public.chat_read(app.quem('Bia'))->>'read_to') is not null, true, 'mostra que a mensagem foi lida');
select app.eq((select not has_table_privilege('authenticated','public.messages','select') and not has_table_privilege('authenticated','public.chat_reads','select')
  and not has_function_privilege('anon','public.chat_read(uuid,bigint)','execute') and not has_function_privilege('anon','public.chat_send(text,uuid)','execute')), true, 'chat só pelas funções');

-- cópia e restauração
select app.eq((select count(*) from app.backups) > 0, true, 'cópia diária automática');
create temp table copia as select app.dump() d;
create temp table antes as select app.dump() - 'criado_em' - 'audit' d;
delete from public.ledger; delete from public.trades; update public.profiles set name = 'Xxx' where name = 'Bia';
select app.restore(d #- '{settings,0,fee_day}') from copia;
select app.eq((select fee_day from public.settings), 10, 'cópia antiga volta com vencimento no dia 10');
select app.restore(d) from copia;
select app.eq(app.dump() - 'criado_em' - 'audit' = (select d from antes), true, 'restauração devolve tudo igual');
select app.como('b@x');
select app.fails('select public.admin_backup()', '%master%', 'só o master baixa a cópia');

-- modo treino: fora da classificação, sem cobrança; volta quando quiser
select app.como('b@x');
delete from public.payments where user_id = app.quem('Bia');
select public.set_goal('treino');
select app.eq((select position is null and not eligible and prize = 0 from app.standings('month','2027-01-01',100) where name = 'Bia'), true, 'treino não tem posição nem prêmio');
select app.eq((select string_agg(position::text, ',' order by position) from app.standings('month','2027-01-01',100)), '1,2', 'classificação só com quem concorre');
select app.eq((public.home()->'mine'->>'position') is null and (public.home()->'mine'->>'ret') is not null and public.home()->'near' = 'null', true, 'Início do treino mostra o resultado sem posição');
select app.eq(public.home()->'owed', '[]'::jsonb, 'treino não é cobrado');
select app.eq(public.chat_read(app.quem('Mestre'))->'owed', '[]'::jsonb, 'nem na conversa com o organizador');
select app.eq(public.ranking('month','2027-01-01')->'rows'->-1->>'name', 'Bia', 'treino aparece depois de todos');
select public.set_goal('premio');
select app.eq(jsonb_array_length(public.home()->'owed'), 1, 'ao concorrer, mostra o mês devido');
select app.eq((select position is null from app.standings('month','2027-01-01',100) where name = 'Bia'), true, 'sem pagar até o dia 10 fica fora da disputa');
select public.set_goal('treino');
select app.fails($$select public.set_goal('x')$$, '%inválida%', 'escolha inválida');
select app.como('m@x');
select public.admin_set_payment(app.quem('Bia'), '2027-01-01', true);
select app.eq((select position is null from app.standings('month','2027-01-01',100) where name = 'Bia'), true, 'pago depois do dia 10 fica fora da disputa do mês');
select app.eq(app.month_pool('2027-01-01'), 20::numeric, 'atrasado não entra no prêmio do mês');
select app.eq(app.year_pool(), 13::numeric, 'vai todo para o ano (15% de 20 + 10)');
select app.eq((select (u->>'late')::boolean from jsonb_array_elements(public.admin_overview('2027-01-01')->'users') u where u->>'name' = 'Bia'), true, 'painel mostra o atraso');
select public.admin_set_payment(app.quem('Bia'), '2027-01-01', false);
select app.fails($$select public.admin_set_payment(app.quem('Bia'), '2027-01-01', true, '2027-03-01')$$, '%futuro%', 'data futura');
select public.admin_set_payment(app.quem('Bia'), '2027-01-01', true, '2027-01-09');
select app.eq((select goal from public.profiles where name = 'Bia'), 'premio', 'pagar coloca na disputa');
select app.eq((public.home()->'day'->>'date') is not null and jsonb_array_length(public.home()->'day'->'rows') = 3, true, 'resumo do último pregão');

-- fechamento de janeiro
insert into app.push_subs select 'https://fcm.googleapis.com/mestre', app.quem('Mestre'), 'k', 'a', app.now();
select app.como('m@x');
select app.fails($$select public.admin_close('month','2027-01-01')$$, '%ainda não terminou%', 'não fecha mês em curso');
select app.at('2027-02-02 09:00');
select app.fails($$select public.admin_close('month','2027-01-01')$$, '%Aguardando o CDI%', 'espera o último CDI');
select public.robot_ingest('{"cdi":[{"date":"2027-01-29","rate":0.05},{"date":"2027-02-01","rate":0.05}]}');
select public.ranking('month','2027-01-01');
select app.fails($$select public.admin_close('month','2027-01-01')$$, '%já fechado%', 'mês fecha sozinho com o CDI do último dia');
select app.eq((select body from app.notices where key = 'pagar-month-2027-01-01'), 'Ana: R$ 15,00, Bia: R$ 7,50, Caio: R$ 3,00', 'organizador recebe a lista para pagar');
select app.eq((select string_agg(name||':'||prize, ' ' order by position) from public.results join public.profiles p on p.id=user_id where kind='month'),
  'Ana:15.00 Bia:7.50 Caio:3.00', 'prêmios 50/25/10 sobre R$ 30');
select app.eq((select title || ': ' || body from app.notices n join auth.users u on u.id = n.user_id where key = 'month-2027-01-01' and u.email = 'a@x') like 'Janeiro fechado: Você ficou em 1º, com %Prêmio: R$ 15,00.', true, 'fechamento gera aviso');
select app.eq(app.year_pool(), 4.50::numeric, '15% ficam para o ano');
select app.fails($$select public.admin_set_payment((select id from public.profiles where name='Ana'),'2027-01-01',false)$$, '%já fechado%', 'não desfaz pagamento que contou no prêmio');

select app.eq((select (public.profile(id)->'trophies'->0)::text from public.profiles where name='Bia'), '{"kind": "month", "place": 2, "period": "2027-01-01"}', 'título conquistado aparece no perfil');
select app.eq(jsonb_array_length(public.home()->'winners'), 3, 'página inicial mostra os vencedores do mês');

-- atrasado e só rentabilidade do mês
select public.admin_set_status((select id from public.profiles where name='Davi'), 'approved');
select app.eq((select ret from app.returns('2027-02-01','2027-02-28') where name='Davi'), 0::numeric, 'atrasado parte de 100 mil');
select app.eq((select equity_start from app.returns('2027-02-01','2027-02-28') where name='Caio'), app.equity((select id from public.profiles where name='Caio'),'2027-01-31'), 'mês novo começa do patrimônio anterior');
select app.eq((select prize from app.standings('month','2027-02-01',100) limit 1), 0::numeric, 'quem não pagou não leva prêmio');
-- quem entra depois paga o ano inteiro
select public.admin_set_payment((select id from public.profiles where name='Davi'), '2027-02-01', true);
select app.eq((select eligible from app.standings('month','2027-02-01',100) where name='Davi'), false, 'atrasado sem janeiro não concorre ao mês');
select app.at('2027-02-02 10:00');
select public.admin_set_payment((select id from public.profiles where name='Davi'), '2027-01-01', true);
select app.eq((select eligible from app.standings('month','2027-02-01',100) where name='Davi'), true, 'atrasado com janeiro pago concorre ao mês');
select app.eq((select eligible from app.standings('year','2027-01-01',100) where name='Davi'), true, 'e ao ano');
select app.eq((select eligible from app.standings('year','2027-01-01',100) where name='Ana'), true, 'antes do dia 10 fevereiro ainda não é dívida');
select app.at('2027-02-11 10:00');
select app.eq((select eligible from app.standings('year','2027-01-01',100) where name='Ana'), false, 'depois do dia 10, quem deve fevereiro não concorre ao ano');
select app.eq((select position is null from app.standings('month','2027-02-01',100) where name='Ana'), true, 'nem ao mês');
select public.admin_set_payment(app.quem('Ana'), '2027-02-01', true);
select app.eq((select eligible from app.standings('year','2027-01-01',100) where name='Ana'), true, 'pagando atrasado volta ao ano');
select app.eq((select position is null from app.standings('month','2027-02-01',100) where name='Ana'), true, 'mas não ao mês');
select public.admin_set_payment(app.quem('Ana'), '2027-02-01', false);
update public.profiles set joined_on = '2027-02-18' where name = 'Davi';
select app.at('2027-02-18 10:00');
select app.eq((select position is null from app.standings('month','2027-02-01',100) where name='Davi'), true, 'quem entra depois do dia 10 não disputa o mês');
select app.at('2027-03-09 10:00'); select public.admin_set_payment(app.quem('Davi'), '2027-03-01', true);
select app.eq((select eligible from app.standings('month','2027-03-01',100) where name='Davi'), true, 'disputa o mês seguinte');
select public.admin_set_payment(app.quem('Davi'), '2027-03-01', false);
update public.profiles set joined_on = '2027-02-02' where name = 'Davi';
select app.at('2027-02-02 10:00');
select app.eq(app.year_pool(), 16.00::numeric, 'taxa atrasada vai inteira para o ano (4,50 + 10 + 1,50)');
select app.eq((select sum(prize) from public.results where kind='month'), 25.50::numeric, 'prêmio de janeiro não muda');
select public.admin_set_payment((select id from public.profiles where name='Davi'), '2027-01-01', false);
select app.eq((select (u->>'owed')::int from jsonb_array_elements(public.admin_overview('2027-01-01')->'users') u where u->>'name'='Davi'), 1, 'painel mostra meses devidos');
update public.settings set prize_requires_payment = false;
select app.eq((select sum(prize) from app.standings('month','2027-02-01',100)), 85::numeric, 'prêmios do mês somam 85%');
delete from public.ledger; delete from public.trades; insert into public.ledger(user_id,date,kind,amount) select id,'2027-01-01','aporte',100000 from public.profiles where name in ('Ana','Bia','Caio');
select app.eq((select string_agg(prize::text,' ' order by name) from app.standings('month','2027-02-01',100) where name<>'Davi'), '28.33 28.33 28.33', 'empate divide os prêmios');
select app.restart('2027-02-02');
select app.eq((select string_agg(distinct (public.portfolio(id)->>'equity')::numeric::text, ',') from public.profiles where status = 'approved'), '100000.000000', 'reinício devolve 100 mil a todos');
select app.eq((select count(*) from public.trades) + (select count(*) from public.payments), 0::bigint, 'reinício limpa operações e taxas');
select app.eq((select count(*) from public.bios), 1::bigint, 'reinício mantém os perfis');
select app.eq((select count(*) from public.messages), 3::bigint, 'restaurar e reiniciar mantêm as conversas');
select app.at('2026-12-22 13:40');
select app.restart('2026-12-22');
select app.eq((select end_date from public.settings), '2026-12-31'::date, 'ensaio termina no fim de 2026');
select app.eq((public.boot()->>'rehearsal')::boolean and public.home()->'owed' = '[]', true, 'ensaio avisado e sem cobrança');
select app.eq((select app.is_session('2026-12-23') and app.is_session('2026-12-30') and not app.is_session('2026-12-24') and not app.is_session('2026-12-31')), true, 'pregões do fim de 2026');
select app.restart('2027-01-01');
select app.eq((select end_date from public.settings), '2027-12-31'::date, 'torneio volta para 2027');

-- ordens com o pregão fechado
create function app.ultima() returns public.orders language sql as $$ select o from public.orders o order by id desc limit 1 $$;
select app.como('a@x');
select app.at('2027-01-08 18:01');
select public.place_order('PETR4','buy','market',10);
select app.eq((app.ultima()).valid_from, '2027-01-11 10:00-03'::timestamptz, 'sexta à noite agenda para segunda');
select app.at('2027-01-08 18:25'); select app.robo('PETR4','2027-01-08','[["18:05",10]]');
select app.eq((app.ultima()).status, 'open', 'não leva o fechamento já conhecido');
select app.eq((public.portfolio(auth.uid())->'orders'->0->>'scheduled')::boolean, true, 'aparece como agendada');
select app.at('2027-01-10 12:00'); select public.robot_ingest('{}');
select app.eq((app.ultima()).status, 'open', 'não expira no fim de semana');
select app.at('2027-01-11 10:20'); select app.robo('PETR4','2027-01-11','[["09:59",9],["10:00",12],["10:01",13]]');
select app.eq((select price from public.trades order by id desc limit 1), 12::numeric(14,4), 'executa no primeiro preço da abertura');
select app.at('2027-01-11 19:00'); select public.place_order('PETR4','sell','market',10);
select app.at('2027-01-12 19:00'); select public.robot_ingest('{}');
select app.eq((app.ultima()).status, 'open', 'vale durante todo o pregão seguinte');
select app.fails('select public.cancel_order((app.ultima()).id)', '%não pode ser cancelada%', 'depois da abertura não cancela');
select app.at('2027-01-13 08:00'); select public.robot_ingest('{}');
select app.eq((app.ultima()).status, 'expired', 'expira depois de um pregão sem negócio');
select app.at('2027-02-09 20:00'); select app.eq(app.next_open(), '2027-02-10 13:00-03'::timestamptz, 'respeita a abertura tardia da Quarta de Cinzas');
select app.at('2027-12-30 19:00');
select app.fails($$select public.place_order('PETR4','sell','market',10)$$, '%Não há mais pregão%', 'recusa depois do último pregão');

-- provento de ação que todos já venderam
select app.restart('2027-01-01'); select app.como('a@x');
select app.at('2027-01-12 11:00'); select public.place_order('PETR4','buy','market',100);
select app.at('2027-01-12 11:20'); select app.robo('PETR4','2027-01-12','[["11:01",10]]');
select app.at('2027-01-13 10:05'); select public.place_order('PETR4','sell','market',100);
select app.at('2027-01-13 10:25'); select app.robo('PETR4','2027-01-13','[["10:06",9.5]]');
select app.eq((select count(*) from public.positions), 0::bigint, 'ninguém tem mais a ação');
update app.config set events_checked_at = null;
select app.eq(public.robot_plan()->'events', '["PETR4"]'::jsonb, 'robô ainda busca provento da ação vendida');
select public.robot_ingest('{"events":[{"ticker":"PETR4","ex_date":"2027-01-13","kind":"provento","value":0.5}]}');
select app.eq((select sum(amount) from public.ledger where kind = 'provento' and user_id = app.quem('Ana')), 50::numeric, 'quem vendeu na data ex recebe');

-- correções do painel
select app.at('2027-01-14 11:00'); select app.como('a@x'); select public.place_order('PETR4','buy','market',101);
select app.at('2027-01-14 11:20'); select app.robo('PETR4','2027-01-14','[["11:01",10]]');
select app.at('2027-01-15 09:00'); select app.como('m@x');
create temp table caixa as select app.cash(app.quem('Ana')) v;
select public.admin_event('PETR4','2027-01-15','split',0.1);
select app.eq((select qty from public.positions where user_id = app.quem('Ana')), 10, 'grupamento aplicado');
select app.fails($$select public.admin_event('PETR4','2027-01-15','split',10)$$, '%Desfaça antes%', 'não aplica dois');
select app.fails($$select public.admin_void_trade((select max(id) from public.trades where side = 'buy'), 'teste')$$, '%desdobramento%', 'não anula operação anterior ao desdobramento');
select public.admin_ignore_event((select id from public.corporate_events where kind = 'split'));
select app.eq((select qty from public.positions where user_id = app.quem('Ana')), 101, 'desfazer devolve as ações');
select app.eq(app.cash(app.quem('Ana')), (select v from caixa), 'e o caixa da fração');
select app.at('2027-01-15 09:05'); select public.robot_ingest('{}');
select app.eq((select qty from public.positions where user_id = app.quem('Ana')), 101, 'robô não reaplica o desfeito');
select public.admin_event('PETR4','2027-01-15','split',2);
select app.eq((select qty from public.positions where user_id = app.quem('Ana')), 202, 'lança de novo com o fator certo');
select public.admin_ignore_event((select id from public.corporate_events where kind = 'split'));
select public.admin_event('PETR4','2027-01-15','provento',1);
select app.eq((select amount from public.ledger where kind = 'provento' and user_id = app.quem('Ana') and date = '2027-01-15'), 101::numeric, 'provento lançado');
select public.admin_void_trade((select max(id) from public.trades where side = 'buy'), 'teste');
select app.eq((select count(*) from public.ledger where kind = 'provento' and user_id = app.quem('Ana') and date = '2027-01-15'), 0::bigint, 'anular a compra tira o provento');
select app.eq((select count(*) from public.ledger where kind = 'provento' and user_id = app.quem('Ana')), 1::bigint, 'e mantém o de outra compra');
update public.profiles set goal = 'treino' where name = 'Bia';
select public.admin_set_payment(app.quem('Bia'), '2027-01-01', true); select public.admin_set_payment(app.quem('Bia'), '2027-01-01', false);
select app.eq((select goal from public.profiles where name = 'Bia'), 'treino', 'desmarcar devolve o modo treino');
select app.fails($$select public.admin_settings('{"market_open":"19:00"}')$$, '%antes do fim%', 'abertura depois do fim');
select app.fails($$select public.admin_settings('{"monthly_fee":-1}')$$, '%negativa%', 'taxa negativa');
select app.at('2027-01-18 11:00'); select app.como('a@x'); select public.place_order('PETR4','buy','market',50);
select app.at('2027-01-18 11:20'); select app.robo('PETR4','2027-01-18','[["11:01",10]]');
select app.como('m@x'); select public.admin_asset('PETR4','',false);
select app.como('a@x');
select app.fails($$select public.place_order('PETR4','buy','market',1)$$, '%não liberada%', 'suspensa não compra');
select app.eq((select (x->>'suspended')::boolean from jsonb_array_elements(public.list_assets()) x where x->>'ticker' = 'PETR4'), true, 'quem tem ainda vê a ação');
select public.place_order('PETR4','sell','market',50);
select app.at('2027-01-18 11:40'); select app.robo('PETR4','2027-01-18','[["11:21",10]]');
select app.eq((app.ultima()).status, 'filled', 'e consegue vender');

-- virada do ensaio com a carteira
select app.como('m@x'); select public.admin_asset('PETR4','',true);
select app.at('2026-12-28 09:00'); select app.restart('2026-12-22');
insert into public.assets(ticker, name, active, vetted) values ('VALE3','Vale',true,true), ('ITUB4','Itaú',true,true) on conflict (ticker) do update set active = true, vetted = true;
insert into public.positions select app.quem('Ana'), t, q, 10 from (values ('PETR4', 6000), ('VALE3', 1001)) x(t, q);
insert into public.positions values (app.quem('Bia'), 'PETR4', 100, 10), (app.quem('Caio'), 'PETR4', 100, 10), (app.quem('Caio'), 'ITUB4', 50, 10);
select app.como('a@x'); select public.set_carry(true); select app.eq((public.boot()->'me'->>'carry')::boolean, true, 'escolha aparece no app');
select app.como('c@x'); select public.set_carry(true);
select app.at('2026-12-31 18:07'); select app.restart('2027-01-01');
select app.eq((select string_agg(p.name || ' ' || o.ticker || ' ' || o.qty, ', ' order by p.name, o.ticker) from public.orders o join public.profiles p on p.id = o.user_id),
  'Ana PETR4 6000, Ana VALE3 1001, Caio ITUB4 50, Caio PETR4 100', 'agenda só para quem pediu');
select app.eq((select string_agg(distinct (valid_from at time zone 'America/Sao_Paulo')::text, '') from public.orders), '2027-01-04 10:00:00', 'para o primeiro pregão');
select app.eq((select count(*) from public.positions), 0::bigint, 'até lá, só dinheiro');
select app.eq((select sum(amount) from public.ledger where user_id = app.quem('Ana')), 100000::numeric, 'com 100 mil');
select app.fails('select public.set_carry(true)', '%virada%', 'a escolha acaba na virada');
select app.eq((select count(*) from public.profiles where carry), 0::bigint, 'e não se repete em outro reinício');
select app.at('2027-01-04 08:10'); select public.robot_ingest('{}');
select app.eq((select count(*) from public.orders where status = 'open'), 4::bigint, 'nada acontece antes da abertura');
select app.at('2027-01-04 10:20'); select app.robo('PETR4','2027-01-04','[["09:50",1],["10:01",15],["10:15",30]]');
select app.eq((select count(*) from public.trades), 0::bigint, 'espera todas as ações da pessoa abrirem');
select app.at('2027-01-04 10:25'); select app.robo('VALE3','2027-01-04','[["10:03",35]]');
select app.eq((select string_agg(ticker || ' ' || qty || ' ' || trim_scale(price), ', ' order by ticker) from public.trades where user_id = app.quem('Ana')), 'PETR4 4798 15, VALE3 800 35', 'reduz na mesma proporção, ao preço da abertura');
select app.eq(app.cash(app.quem('Ana')) between 0 and 50, true, 'sobra só o arredondamento');
select app.eq((select note from public.orders where user_id = app.quem('Ana') and ticker = 'VALE3'), 'Carteira de dezembro, reduzida de 1001 para 800', 'e explica na ordem');
select app.at('2027-01-04 11:05'); select public.robot_ingest('{}');
select app.eq((select string_agg(ticker || ' ' || status, ', ' order by ticker) from public.orders where user_id = app.quem('Caio')), 'ITUB4 open, PETR4 filled', 'ação sem negócio não trava as outras');
select app.eq((select qty from public.positions where user_id = app.quem('Caio')), 100, 'sem redução quando cabe no caixa');

-- sem volume mínimo, toda ação é liberada
select app.como('b@x');
insert into public.assets(ticker, name, active, vetted, turnover) values ('ZZZZ3','Pouco negociada',true,false,null);
insert into public.quotes(ticker, price, market_time, fetched_at) values ('ZZZZ3', 5, app.now(), app.now());
select app.fails($$select public.place_order('ZZZZ3','buy','market',1)$$, '%negocia pouco%', 'com volume mínimo, barra');
select app.como('m@x'); select public.admin_settings('{"min_turnover":0}'); select app.como('b@x');
select app.eq((select (x->>'blocked')::boolean from jsonb_array_elements(public.list_assets()) x where x->>'ticker' = 'ZZZZ3'), false, 'com zero, aparece liberada');
select app.eq(public.place_order('ZZZZ3','buy','market',1) > 0, true, 'e compra');

-- ficha da ação
select app.eq(public.robot_info('PETR4') - 'data', '{"known":true,"fresh":false}'::jsonb, 'ficha ainda não guardada');
select public.robot_info_save('PETR4', '{"eps":1}'); select app.eq(public.robot_info('PETR4'), '{"known":true,"fresh":true,"data":{"eps":1}}'::jsonb, 'ficha guardada');
update app.stock_info set fetched_at = fetched_at - interval '13 hours'; select app.eq((public.robot_info('PETR4')->>'fresh')::boolean, false, 'vence em 12 horas');
select app.eq(has_function_privilege('authenticated','public.robot_info_save(text,jsonb)','execute') or has_function_privilege('anon','public.robot_info(text)','execute'), false, 'só o servidor grava e lê a ficha');
\echo TODOS OS TESTES PASSARAM
