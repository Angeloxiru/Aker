# Versões

O número segue MAIOR.MENOR.CORREÇÃO. Veja no README quando subir cada parte.

## [Não publicado]

### Mudou

- Ensaio zerado em 31/12/2026. O torneio de 2027 está aberto.

## [0.15.1] 29/12/2026

### Corrigido

- No gráfico de 5 anos, o último ano ocupava mais da metade do espaço. Agora todos os anos têm o mesmo tamanho.

## [0.15.0] 29/12/2026

### Novo

- Ao abrir uma ação, aparecem o gráfico de preços (1 mês a 5 anos) e os indicadores DY, P/L, P/VP, dívida líquida/EBITDA, margem bruta e margem líquida.

## [0.14.1] 23/12/2026

### Alterado

- Todas as ações da B3 podem ser compradas, sem volume mínimo por dia.

## [0.14.0] 23/12/2026

### Novo

- Na virada do ensaio, cada pessoa pode escolher começar janeiro com a carteira de dezembro, comprada de novo pelo preço da abertura do primeiro pregão.

## [0.13.0] 23/12/2026

### Novo

- A taxa vence no dia 10 de cada mês. Quem perde o prazo, ou entra depois dele, disputa a partir do mês seguinte e segue na disputa do ano se pagar o atrasado.
- O mês fecha sozinho quando sai o CDI do último dia. O organizador recebe a lista de prêmios a pagar.

### Corrigido

- Desdobramento lançado por engano pode ser desfeito.
- Provento, desdobramento e ajuste de caixa pedem confirmação, com o efeito em números.
- Marcar e desmarcar a taxa devolve a escolha da pessoa entre concorrer e treinar.
- Quem tem uma ação suspensa pode vender.
- Ajustes recusam texto no lugar de número e abertura depois do fim do pregão.
- Anular uma operação refaz os proventos que dependiam dela.

## [0.12.2] 23/12/2026

### Corrigido

- Provento não se perde quando todos vendem a ação no próprio dia da data ex.
- A lenda e as regras citam 2027, o ano do torneio oficial, também durante o ensaio.

## [0.12.1] 23/12/2026

### Mudou

- Textos deixam claro que a carteira continua de um mês para o outro. Só a disputa recomeça.

## [0.12.0] 22/12/2026

### Novo

- Ordens com o mercado fechado: ficam agendadas e executam na próxima abertura. Podem ser canceladas até lá.
- Início com o dia do torneio: quem subiu e caiu, distância para o próximo colocado, últimas operações, Ibovespa, CDI e dias que faltam.
- Escolha entre concorrer aos prêmios ou só treinar, de graça. Quem treina fica fora da classificação e não é cobrado.
- Passos para quem chega: escolher como jogar, pagar com a chave Pix para copiar e fazer a primeira compra.
- Aviso de ensaio até 31/12/2026, sem cobrança e sem prêmio.

### Mudou

- A lenda saiu do Início e fica em Mais.
- Com o pregão fechado, o topo mostra quando ele abre.
- Desdobramento ou grupamento cancela também ordens a mercado ainda abertas.

### Corrigido

- A busca de ações funciona sem acento e avisa quando não encontra nada.
- Verificar liberação agora responde.
- Valores não quebram mais no ranking em telas estreitas.

## [0.11.0] 22/12/2026

### Novo

- Chat, com uma sala para todos e conversas privadas entre dois participantes.
- Quem aguarda liberação conversa com o organizador antes de entrar.
- O cadastro pergunta quem convidou.
- A conversa com o organizador mostra a taxa pendente e como pagar.
- O Início mostra ao master os cadastros que aguardam liberação.

### Mudou

- As fotos são baixadas uma vez e guardadas no aparelho, para gastar menos internet.

## [0.10.0] 22/12/2026

### Novo

- Página inicial com a lenda de Aker e as regras do torneio, aberta também a quem ainda não tem cadastro.
- Nomes para os prêmios: Prêmio da Travessia, no mês, e Grande Horizonte, no ano.
- Perfil de cada participante, com foto, lema, respostas de até 140 caracteres e conquistas.
- O master pode limpar um perfil impróprio, e a decisão fica registrada.

### Mudou

- O app abre em Início. A carteira ganhou uma aba própria.
- O número da versão aparece no topo do app e na página inicial.
- O app se atualiza sozinho também quando fica aberto, em até um minuto, e avisa a versão nova. Não interrompe quem está digitando.
- O botão Sair da conta fica no começo de Mais.

### Corrigido

- Antes do início, o app mostra a data de começo em vez de "Pregão fechado".
- Faltavam os dias sem pregão de 24, 25 e 31/12/2026.

## [0.9.0] 22/12/2026

### Novo

- Torneio completo: cadastro com liberação pelo master, carteira, ordens, ranking, operações e painel do master.
- Ordens executadas só por preços formados depois do envio, para ninguém comprar o passado.
- Prêmios do mês e do ano. Quem entra depois paga o ano inteiro.
- Avisos no celular.
- Comparação com CDI e Ibovespa.
- Cotações por Yahoo e brapi, com troca automática.
- Volume mínimo para comprar ações fora da lista inicial.
- Decisões do master visíveis a todos.
- Cópia de segurança diária.
- Número de versão no app e histórico de versões.

### Corrigido

- Atualizar o app não desliga mais os avisos no celular.
