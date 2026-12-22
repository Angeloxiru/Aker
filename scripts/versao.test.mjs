import test from 'node:test'
import assert from 'node:assert/strict'
import { bump, release, section } from './versao.mjs'

test('sobe a parte certa e zera as seguintes', () => {
  assert.equal(bump('1.4.7', 'correcao'), '1.4.8')
  assert.equal(bump('1.4.7', 'menor'), '1.5.0')
  assert.equal(bump('1.4.7', 'maior'), '2.0.0')
  assert.equal(bump('1.4.7', 'outra'), undefined)
})
test('data o que estava pendente e exige descrição', () => {
  const log = '# Versões\n\n## [Não publicado]\n\n- Nova tela.\n\n## [1.0.0] 01/01/2027\n\n- Início.\n'
  const out = release(log, '1.1.0', '05/01/2027')
  assert.equal(section(out, '## [1.1.0]'), '- Nova tela.')
  assert.equal(section(out, '## [1.0.0]'), '- Início.')
  assert.equal(section(out, '## [Não publicado]'), '')
  assert.throws(() => release(out, '1.1.1', '06/01/2027'), /Escreva antes/)
})
