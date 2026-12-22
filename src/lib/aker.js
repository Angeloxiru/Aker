// Nomes dos prêmios, na ordem das colocações.
export const MONTH_TITLES = ['Leão do Amanhã', 'Leão do Ontem', 'Guardião do Horizonte']
export const YEAR_TITLES = ['Aker, Senhor do Horizonte', 'Sol Nascente', 'Sol do Meio-dia', 'Sol Poente', 'Barca da Noite']
export const titleOf = (kind, place) => (kind === 'year' ? YEAR_TITLES : MONTH_TITLES)[place - 1]

// Perguntas do perfil. As chaves são conferidas no banco (save_profile).
export const QUESTIONS = [
  ['primeira', 'Qual foi a primeira ação que você comprou?', 'E por quê'],
  ['melhor', 'Seu melhor negócio até hoje?', 'Aquele que você conta no churrasco'],
  ['tombo', 'Qual tombo mais te ensinou?', 'Todo leão tem uma cicatriz'],
  ['compra', 'O que uma empresa precisa ter para você comprar?', 'Lucro, preço, história'],
  ['venda', 'O que faz você vender sem pensar duas vezes?', 'Seu sinal de saída'],
  ['queda', 'Sua ação caiu 20%. O que você faz?', 'Compra mais, segura ou sai'],
  ['inspira', 'Que livro, pessoa ou ideia mudou seu jeito de investir?', 'Quem te ensinou a olhar o horizonte'],
  ['plano', 'Qual é o seu plano para virar o Leão do Amanhã?', 'Sem entregar demais o jogo']
]
export const MAX = 140
export const size = (s) => [...(s ?? '')].length
