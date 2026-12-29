# Torneio Aker: Os Leões do Horizonte

> Entre o ontem e o amanhã.

**Abrir o app:** https://angeloxiru.github.io/Aker/

App instalável (PWA) para um torneio de simulação de investimentos em ações da B3, entre amigos. Cada pessoa tem login próprio e um usuário master libera cadastros, controla taxas e cuida da manutenção.

**Situação em 22/12/2026:**

- [x] Banco, funções e robô instalados no projeto `aker` do Supabase (São Paulo, plano grátis)
- [x] Cotações da B3, CDI e Ibovespa testados com dados reais
- [ ] Cadastrar o token da brapi, a segunda fonte de cotações
- [x] Login, ordem, Ibovespa e envio de avisos testados no Supabase com um usuário temporário
- [ ] Testar os avisos num celular de verdade
- [x] Desligar a confirmação de e-mail no Supabase
- [x] Ativar o GitHub Pages e levar o código para a `main`
- [x] Cadastrar e promover o usuário master
- [ ] Zerar o ensaio em 31/12/2026

## Regras

| Tema | Regra |
| --- | --- |
| Período | 01/01/2027 a 31/12/2027. O primeiro pregão é 04/01/2027 |
| Capital | R$ 100.000,00 fictícios para cada um, inclusive quem entra depois |
| Ativos | Só ações da B3 e units. FIIs, ETFs e BDRs não entram |
| Volume mínimo | Nenhum: todas as ações da B3 podem ser compradas. Em **Ajustes**, o master pode voltar a exigir um volume por dia (0 desliga). Numa instalação nova, o valor inicial é R$ 5 milhões |
| Caixa | Rende o CDI diário divulgado pelo Banco Central |
| Horário | Com o pregão fechado, a ordem fica agendada para a próxima abertura |
| Visibilidade | Todos veem as carteiras, as operações e as decisões do master, sem poder alterar |
| Entrada | A pessoa se cadastra e o master libera. Quem entra depois paga também os meses anteriores |
| Taxa | R$ 10,00 por mês, até o dia 10, para quem quer concorrer |
| Treino | Grátis. Mesmas regras, mas fora da classificação e sem prêmio |
| Ensaio | De 22 a 31/12/2026: sem cobrança, sem prêmio, e tudo é zerado no fim |
| Prêmio do mês | 50%, 25% e 10% do arrecadado, pela rentabilidade só daquele mês. A carteira continua de um mês para o outro. 15% ficam para o ano |
| Prêmio do ano | 50%, 20%, 15%, 10% e 5% do acumulado, pela rentabilidade desde a entrada |

Taxa e prêmios:

- Só quem pagou a taxa do mês recebe o prêmio do mês. O prêmio do ano exige os 12 meses pagos.
- Quem entra no meio do ano paga o ano inteiro, inclusive os meses anteriores à entrada. Até lá, não concorre a prêmio.
- Pagamento feito depois que o mês fechou vai inteiro para o acumulado do ano, pois o prêmio daquele mês já foi definido.
- Cada pessoa escolhe em **Início** ou **Mais** se quer concorrer ou só treinar, e pode mudar quando quiser. Quem treina não recebe cobrança. Um mês já pago continua na disputa.
- **Vencimento no dia 10** (o master pode mudar o dia em **Ajustes**). Até lá, quem ainda não pagou aparece na classificação com o prazo. Depois, fica em "Fora da disputa" naquele mês. Quem entra depois do dia 10 disputa a partir do mês seguinte.
- Quem paga com atraso perde só o prêmio daquele mês e segue na disputa do ano. O valor vai para o acumulado do ano.
- Ao marcar um pagamento depois do vencimento, o painel pergunta se a pessoa pagou no prazo.
- O mês fecha sozinho quando sai o CDI do último dia, normalmente no primeiro dia útil seguinte. O fechamento do ano é manual.
- Marcar um pagamento coloca a pessoa na disputa.
- O master também compete.

Definições adotadas no código:

- Em empate, os prêmios das posições empatadas são somados e divididos.
- Se faltar premiado, a sobra vai para o acumulado do ano.
- Não há corretagem nem imposto. O lote mínimo é de uma ação.
- Dividendo e JCP entram sozinhos no caixa na data ex, para quem tinha a ação na véspera, mesmo que já tenha vendido. O valor é bruto, sem o imposto do JCP. O pagamento não espera a data real porque o preço da ação já cai na data ex.

## Ninguém compra o passado

As cotações gratuitas chegam com atraso. Quem olha o preço em tempo real em outro lugar poderia comprar aqui pelo preço antigo. A proteção:

1. O servidor grava a hora exata em que a ordem chegou.
2. A ordem espera pelo menos 15 minutos.
3. Ela executa pelo **primeiro preço que a bolsa formou depois do envio**. O preço da tela nunca é usado. A comparação usa a hora da bolsa, então funciona mesmo que o atraso da fonte mude.
4. Ordem enviada com o pregão fechado só concorre a preços formados a partir da próxima abertura, nunca ao fechamento já conhecido. Até lá, pode ser cancelada.
5. Durante o pregão, ordem a mercado não pode ser cancelada. Na ordem com limite, o cancelamento só vale para preços posteriores ao pedido. Sem isso, daria para espiar o preço real e desistir.
6. Buscar uma cotação na tela não executa ordens. Só o robô faz isso, com o preço de abertura de cada minuto, e ninguém escolhe o momento.

Exemplo: às 14:00 a tela mostra R$ 10, mas a ação já está em R$ 11 na bolsa. Quem comprar às 14:00 paga R$ 11.

## Como funciona

- **App:** React e Vite, publicado no GitHub Pages.
- **Banco, login e regras:** Supabase. As tabelas são fechadas, e o app só chama funções que conferem quem está pedindo.
- **Robô:** a cada 5 minutos, das 8h às 20h59, busca cotações, proventos, desdobramentos e CDI, e executa as ordens.
- **Fontes:** Yahoo Finance e brapi para cotações, Yahoo para o Ibovespa (brapi de reserva) e Banco Central para o CDI.
- **Comparação:** o gráfico da carteira e o ranking mostram CDI e Ibovespa no mesmo período.
- **Ficha da ação:** ao abrir uma ação, gráfico de linha com 1 mês, 6 meses, 1 ano e 5 anos, e seis indicadores: DY, P/L, P/VP, dívida líquida/EBITDA, margem bruta e margem líquida. Os dados vêm do Yahoo Finance e ficam guardados por 12 horas. Petrobras, Vale e Embraer vêm em dólar e são convertidas, então P/L, P/VP e dívida líquida/EBITDA delas são aproximados. Indicador que falta aparece como "Sem dados".
- **Avisos no celular:** ordem executada ou não executada, mês fechado, taxa pendente (a partir do dia 5 e no vencimento) e, para o master, novo cadastro e prêmios a pagar. Cada pessoa liga em **Mais**. Chegam em até 5 minutos, das 8h às 20h59. No iPhone, o app precisa estar instalado na tela de início.

## Início, prêmios e perfis

**Início** mostra o dia do torneio: sua posição, a distância para o próximo colocado, quem subiu e caiu no último pregão, as últimas operações e o que falta fazer. A lenda de Aker fica em **Mais** e é a primeira tela de quem não tem cadastro. Sem conta, só ficam visíveis as regras: datas, capital, taxa e divisão dos prêmios. Nomes, carteiras e perfis exigem cadastro liberado.

| Colocação | Prêmio da Travessia (mês) | Grande Horizonte (ano) |
| --- | --- | --- |
| 1º | Leão do Amanhã | Aker, Senhor do Horizonte |
| 2º | Leão do Ontem | Sol Nascente |
| 3º | Guardião do Horizonte | Sol do Meio-dia |
| 4º | | Sol Poente |
| 5º | | Barca da Noite |

Cada pessoa edita o próprio **perfil**: foto, lema, perfil de investidor, ano em que começou, ação do coração e oito perguntas, todas opcionais e com até 140 caracteres. A página mostra também a posição, a carteira e as conquistas. A foto é reduzida no aparelho antes do envio, sem os dados de localização. O master pode limpar um perfil impróprio, e isso aparece em **Mais > Decisões do master**.

Os nomes dos prêmios e as perguntas ficam em `src/lib/aker.js`. Uma pergunta nova também precisa entrar em `save_profile`, no banco.

## Chat e cobrança da taxa

- **Sala Todos os leões:** aberta a todos os participantes liberados. Não gera aviso no celular, só uma marca na aba Chat. O master pode apagar mensagens da sala, e isso fica registrado.
- **Conversas privadas:** entre dois participantes quaisquer. Avisam no celular de quem ligou os avisos. O app não mostra ao master as conversas dos outros, mas quem administra o Supabase tem acesso técnico ao banco.
- **Quem aguarda liberação** fala só com o organizador. O cadastro também pergunta quem convidou, e a resposta aparece em **Pessoas**.
- **Taxa:** cadastre a **Chave Pix** e a **Orientação para pagar** em **Painel do master > Ajustes**. Elas aparecem, com os meses pendentes, no Início e na conversa entre a pessoa e o organizador. O app não confere o pagamento: marque em **Taxas** quando receber. Não coloque a chave no GitHub.

Limites, para caber no plano grátis: 500 caracteres por mensagem e 60 mensagens por hora por pessoa (20 para quem aguarda liberação). Mensagens da sala e entre participantes são apagadas depois de 90 dias. As conversas com o organizador ficam. O chat não entra na cópia de segurança.

## Cotações: Yahoo e brapi

Quem consulta as fontes é sempre o servidor. O navegador nunca chama o Yahoo, porque isso é bloqueado e depende de intermediários instáveis.

O master escolhe a fonte principal em **Ajustes**. Se ela falhar para alguma ação, a outra entra sozinha. O padrão é Yahoo, por informar o preço de cada minuto e não ter cota.

Cuidados com a brapi:

- **Horário adiantado.** Em 21 e 22/12/2026, a brapi mostrou o pregão das 10:03 como 10:19: o preço é atrasado, mas vem com hora de agora. Usado direto, isso permitiria comprar pelo preço antigo. O robô desconta 30 minutos (`BRAPI_DELAY_MIN` em `fontes.js`). **Não reduza sem medir de novo.**
- **Cota.** O plano grátis tem um limite mensal, e as páginas da própria brapi divergem entre 1.000 e 15.000. O robô divide a cota pelos pregões que faltam no mês e atende primeiro as ordens abertas. Ajuste o número em **Ajustes** conforme o seu painel.
- **Fim do pregão.** Só com a brapi, uma ordem enviada nos últimos minutos pode expirar, por causa do desconto.
- **Desdobramentos** vêm só do Yahoo. Se ele falhar, lance em **Proventos**.

## Cópia de segurança

- O robô guarda uma cópia por dia no próprio banco e mantém as 30 últimas. Ela protege contra erro nos dados, mas não contra a perda do projeto.
- Por isso, baixe uma cópia por semana em **Registro > Baixar cópia**. O arquivo tem e-mails: não coloque no GitHub.

Para voltar à cópia automática mais recente, no SQL Editor (o estado atual é guardado antes):

```sql
select app.restore((select data from app.backups order by id desc limit 1));
```

As contas de login não fazem parte da restauração.

## Ensaio e recomeço

De 22/12/2026 a 31/12/2026 o torneio roda como **ensaio**, com cotações reais. Em 31/12 tudo é zerado e o torneio de verdade começa em 01/01/2027. Os textos do app já citam 2027.

**Levar a carteira para janeiro (só nesta virada).** No Início, durante o ensaio, cada pessoa pode marcar **Começar janeiro com esta carteira**. O `app.restart('2027-01-01')` guarda as ações de quem marcou, devolve os R$ 100 mil a todos e agenda as compras para o primeiro pregão.

- O preço é o primeiro negócio de cada ação depois da abertura, como em qualquer ordem agendada.
- Se o total passar do caixa, todas as quantidades diminuem na mesma proporção. O robô espera todas as ações da pessoa abrirem para fazer a conta, por até uma hora.
- Até a abertura, a pessoa pode cancelar qualquer uma das compras na **Carteira**.
- Ação suspensa pelo master não é levada.

O comando abaixo zera operações, taxas e resultados, mantém pessoas, perfis, regras e ações, e ajusta o fim para 31/12 do ano de início. Guarda uma cópia antes:

```sql
select app.restart('2027-01-01');
```

```
src/                     telas do app
supabase/migrations/     tabelas, motor de regras, funções do app e agendamento
supabase/functions/      robo, cotacao, ficha e senha
supabase/tests/          testes das regras
scripts/versao.mjs       controle de versões
```

## Como colocar no ar

### 1. Supabase

O projeto já está instalado e o robô, ligado. Ajustes manuais (o primeiro já foi feito):

1. Em **Authentication > Sign In / Providers**, na seção **User Signups** (não dentro de **Email**), desligue **Confirm email** e salve. Quem libera a entrada é o master, e o envio de e-mails do plano grátis é muito limitado.
2. Crie uma chave em [brapi.dev](https://brapi.dev/dashboard) e cadastre como segredo `BRAPI_TOKEN` em **Edge Functions > Secrets**. Nunca coloque a chave no código.

Para refazer a instalação em outro projeto:

```bash
npx supabase login
```

```bash
npx supabase link --project-ref SEU_PROJETO
```

```bash
npx supabase db push
```

```bash
npx supabase functions deploy
```

Depois, no **SQL Editor**, ligue o robô e troque a URL e a chave em `src/supabaseConfig.js`:

```sql
select app.setup_robot('https://SEU_PROJETO.supabase.co');
```

### 2. App

1. No GitHub, em **Settings > Pages**, escolha **GitHub Actions** como origem.
2. Leve o código para a `main`. O deploy é automático.

### 3. Usuário master

Cadastre-se no app e rode no SQL Editor:

```sql
select app.promote_master('seu-email@exemplo.com');
```

Para administrar sem competir, use `app.promote_master('seu-email@exemplo.com', false)`.

## Rotina do master

- **Pessoas:** liberar, bloquear e definir senha provisória.
- **Taxas:** marcar quem pagou e fechar o mês. O fechamento só libera depois que sai o CDI do último dia, e é definitivo.
- **Proventos:** conferir o que o robô lançou, corrigir ou desfazer, inclusive desdobramentos, enquanto o mês está aberto.
- **Anular operação:** em **Operações**. Refaz também os proventos que dependiam dela.
- **Suspender ação:** impede a compra. Quem já tem pode vender.
- **Ajustes:** taxa, horário do pregão, dias sem pregão, ações liberadas, fonte de cotações e correção de caixa.
- **Operações:** anular uma operação, com motivo.
- **Registro:** toda ação do master fica gravada. As que mudam o jogo aparecem para todos em **Mais**. Também é onde se baixa a cópia de segurança.

**Atenção em março:** a B3 costuma encurtar o pregão quando começa o horário de verão dos Estados Unidos (14/03/2027). Confira o comunicado da B3 e altere o fim do pregão em Ajustes. O calendário de 2027 já está carregado, a partir de reportagens sobre o ofício da B3.

## Versões

O app segue o versionamento semântico, **MAIOR.MENOR.CORREÇÃO**. O número aparece em **Mais**, no fim da tela, e o histórico fica no [CHANGELOG.md](CHANGELOG.md).

| Parte | Quando sobe | Exemplo |
| --- | --- | --- |
| MAIOR | Muda uma regra do torneio ou algo que deixa de funcionar como antes | 1.4.2 para 2.0.0 |
| MENOR | Função nova, sem mudar o que já existe | 1.4.2 para 1.5.0 |
| CORREÇÃO | Conserto ou pequeno ajuste | 1.4.2 para 1.4.3 |

As versões 0.x são do ensaio. A **1.0.0** marca o início do torneio.

Para publicar uma mudança:

1. Descreva o que mudou em **Não publicado**, no `CHANGELOG.md`.
2. Suba o número, com `correcao`, `menor` ou `maior`:

```bash
npm run versao correcao
```

3. Revise três vezes, de três formas diferentes, antes de levar ao ar:
   - **Testes automáticos:** `npm test`, `npm run build` e o app aberto num navegador, em tela de celular.
   - **Dados reais:** comparar o resultado com uma segunda fonte ou com o banco de verdade.
   - **Leitura do código:** reler toda a mudança procurando erros que os testes não pegam.
4. Leve para a `main`. O GitHub publica o app e cria a marca `vX.Y.Z` com as notas. Se o número já tiver sido publicado com outro código, a publicação é barrada.

O número da versão aparece no topo do app. O app se atualiza sozinho ao abrir, ao voltar para ele, ao trocar de tela e a cada minuto enquanto está aberto, sem perder os avisos ligados. Se a pessoa estiver preenchendo algo, ele espera ela sair da tela.

## Desenvolvimento

```bash
npm install
```

```bash
npm test
```

```bash
npm run dev
```

A API do Supabase recusa `UPDATE` e `DELETE` sem `WHERE`, e um teste confere isso.

`npm test` precisa do PostgreSQL 16 instalado. Ele cria um banco descartável e confere as regras, incluindo a proteção contra antecipação, os prêmios e as permissões.
