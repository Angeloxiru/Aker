# Torneio Aker: Os Leões do Horizonte

> Entre o ontem e o amanhã.

App instalável (PWA) para um torneio de simulação de investimentos em ações da B3, entre amigos. Cada pessoa tem login próprio e um usuário master libera cadastros, controla taxas e cuida da manutenção.

**Situação:** código pronto e testado localmente. Falta ligar ao projeto do Supabase (veja [Como colocar no ar](#como-colocar-no-ar)).

## Regras

| Tema | Regra |
| --- | --- |
| Período | 01/01/2027 a 31/12/2027. O primeiro pregão é 04/01/2027 |
| Capital | R$ 100.000,00 fictícios para cada um, inclusive quem entra depois |
| Ativos | Só ações da B3 e units. FIIs, ETFs e BDRs não entram |
| Caixa | Rende o CDI diário divulgado pelo Banco Central |
| Horário | Ordens só durante o pregão |
| Visibilidade | Todos veem todas as carteiras e operações, sem poder alterar |
| Entrada | A pessoa se cadastra e o master libera |
| Taxa | R$ 10,00 por mês |
| Prêmio do mês | 50%, 25% e 10% do arrecadado, pela rentabilidade só daquele mês. 15% ficam para o ano |
| Prêmio do ano | 50%, 20%, 15%, 10% e 5% do acumulado, pela rentabilidade desde a entrada |

Definições adotadas no código e ainda a confirmar com o organizador:

- Só quem pagou a taxa do mês recebe o prêmio do mês. Para o prêmio do ano, é preciso ter pago todos os meses desde a entrada. O master pode desligar isso em Ajustes.
- Em empate, os prêmios das posições empatadas são somados e divididos.
- Se faltar premiado, a sobra vai para o acumulado do ano.
- Não há corretagem nem imposto. O lote mínimo é de uma ação.
- Provento entra no caixa na data ex, pelo valor informado pela fonte.

## Ninguém compra o passado

As cotações gratuitas chegam com atraso. Quem olha o preço em tempo real em outro lugar poderia comprar aqui pelo preço antigo. A proteção:

1. O servidor grava a hora exata em que a ordem chegou.
2. A ordem espera pelo menos 15 minutos.
3. Ela executa pelo **primeiro preço que a bolsa formou depois do envio**. O preço da tela nunca é usado. A comparação usa a hora da bolsa, então funciona mesmo que o atraso da fonte mude.
4. Ordem a mercado não pode ser cancelada. Na ordem com limite, o cancelamento só vale para preços posteriores ao pedido. Sem isso, daria para espiar o preço real e desistir.
5. Buscar uma cotação na tela não executa ordens. Só o robô faz isso, com o preço de abertura de cada minuto, e ninguém escolhe o momento.

Exemplo: às 14:00 a tela mostra R$ 10, mas a ação já está em R$ 11 na bolsa. Quem comprar às 14:00 paga R$ 11.

## Como funciona

- **App:** React e Vite, publicado no GitHub Pages.
- **Banco, login e regras:** Supabase. As tabelas são fechadas, e o app só chama funções que conferem quem está pedindo.
- **Robô:** a cada 5 minutos, das 8h às 20h59, busca cotações, proventos, desdobramentos e CDI, e executa as ordens.
- **Fontes:** Yahoo Finance (não oficial, pode falhar), brapi como reserva opcional e Banco Central para o CDI.

```
src/                     telas do app
supabase/migrations/     tabelas, motor de regras, funções do app e agendamento
supabase/functions/      robo, cotacao e senha
supabase/tests/          testes das regras
```

## Como colocar no ar

### 1. Supabase

1. Crie uma conta e um projeto em [supabase.com](https://supabase.com), na região São Paulo.
2. Em **Authentication**, desligue a confirmação de e-mail (a liberação já é feita pelo master).
3. Instale o banco e as funções:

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

4. No **SQL Editor**, ligue o robô:

```sql
select app.setup_robot('https://SEU_PROJETO.supabase.co');
```

5. Opcional: cadastre o segredo `BRAPI_TOKEN` em Edge Functions para ter a fonte reserva.

### 2. App

1. Preencha a URL e a chave **publicável** em `src/supabaseConfig.js`. Nunca use a chave secreta.
2. No GitHub, em **Settings > Pages**, escolha **GitHub Actions** como origem.
3. Leve o código para a `main`. O deploy é automático.

### 3. Usuário master

Cadastre-se no app e rode no SQL Editor:

```sql
select app.promote_master('seu-email@exemplo.com');
```

Para administrar sem competir, use `app.promote_master('seu-email@exemplo.com', false)`.

## Rotina do master

- **Pessoas:** liberar, bloquear e definir senha provisória.
- **Taxas:** marcar quem pagou e fechar o mês. O fechamento só libera depois que sai o CDI do último dia, e é definitivo.
- **Proventos:** conferir o que o robô lançou, corrigir ou desfazer.
- **Ajustes:** taxa, horário do pregão, dias sem pregão, ações liberadas e correção de caixa.
- **Operações:** anular uma operação, com motivo.
- **Registro:** toda ação do master fica gravada.

**Atenção em março:** a B3 costuma encurtar o pregão quando começa o horário de verão dos Estados Unidos (14/03/2027). Confira o comunicado da B3 e altere o fim do pregão em Ajustes. O calendário de 2027 já está carregado, a partir de reportagens sobre o ofício da B3.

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

`npm test` precisa do PostgreSQL 16 instalado. Ele cria um banco descartável e confere as regras, incluindo a proteção contra antecipação, os prêmios e as permissões.
