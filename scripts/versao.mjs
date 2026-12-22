// Versionamento semântico (MAIOR.MENOR.CORREÇÃO). O número oficial fica no package.json.
//   npm run versao correcao | menor | maior   sobe o número e data o CHANGELOG
//   npm run versao conferir                   confere se tudo bate (usado no GitHub)
//   npm run versao notas                      mostra as notas da versão atual
import { readFileSync, writeFileSync } from 'node:fs'
import { execSync } from 'node:child_process'

const PENDING = '## [Não publicado]'
const read = (f) => readFileSync(f, 'utf8')
const fail = (m) => { console.error(m); process.exit(1) }

export function bump(version, kind) {
  const [a, b, c] = version.split('.').map(Number)
  return { maior: `${a + 1}.0.0`, menor: `${a}.${b + 1}.0`, correcao: `${a}.${b}.${c + 1}` }[kind]
}
// Texto de uma seção do CHANGELOG, sem o título.
export function section(log, title) {
  const i = log.indexOf(title)
  if (i < 0) return null
  const body = log.slice(log.indexOf('\n', i) + 1)
  const end = body.search(/^## /m)
  return (end < 0 ? body : body.slice(0, end)).trim()
}
export function release(log, version, date) {
  if (!section(log, PENDING)) throw new Error(`Escreva antes o que mudou em "${PENDING}" no CHANGELOG.md.`)
  return log.replace(PENDING, `${PENDING}\n\n## [${version}] ${date}`)
}

function main(cmd) {
  const pkg = JSON.parse(read('package.json')), lock = JSON.parse(read('package-lock.json')), log = read('CHANGELOG.md')
  const v = pkg.version
  if (cmd === 'notas') return console.log(section(log, `## [${v}]`))
  if (cmd === 'conferir') {
    if (!/^\d+\.\d+\.\d+$/.test(v)) fail(`Versão inválida no package.json: ${v}`)
    if (lock.version !== v || lock.packages[''].version !== v) fail('package.json e package-lock.json têm versões diferentes.')
    if (!section(log, `## [${v}]`)) fail(`O CHANGELOG.md não descreve a versão ${v}.`)
    // número já publicado não pode ser reutilizado por outro código
    const tagged = execSync(`git ls-remote --tags origin "v${v}^{}" "v${v}"`).toString().trim().split('\n').at(-1).split('\t')[0]
    if (tagged && tagged !== execSync('git rev-parse HEAD').toString().trim()) fail(`A versão ${v} já foi publicada. Rode: npm run versao correcao, menor ou maior.`)
    return console.log(`Versão ${v} conferida.`)
  }
  const next = bump(v, cmd)
  if (!next) fail('Use: npm run versao correcao | menor | maior | conferir | notas')
  let out
  try { out = release(log, next, new Date().toLocaleDateString('pt-BR', { timeZone: 'America/Sao_Paulo' })) } catch (e) { fail(e.message) }
  pkg.version = lock.version = lock.packages[''].version = next
  writeFileSync('package.json', JSON.stringify(pkg, null, 2) + '\n')
  writeFileSync('package-lock.json', JSON.stringify(lock, null, 2) + '\n')
  writeFileSync('CHANGELOG.md', out)
  console.log(`${v} -> ${next}`)
}
if (process.argv[1]?.endsWith('versao.mjs')) main(process.argv[2])
