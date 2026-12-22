// Gera os ícones a partir da marca. Precisa do Playwright: NODE_PATH=$(npm root -g) npm run icons
import { createRequire } from 'node:module'
import { writeFileSync } from 'node:fs'
import { markPaths } from '../src/components/mark.js'
const { chromium } = createRequire(process.env.NODE_PATH ? process.env.NODE_PATH + '/' : import.meta.url)('playwright')

const svg = (scale, radius) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 160 160"><rect width="160" height="160" rx="${radius}" fill="#101619"/><g transform="translate(80 80) scale(${scale}) translate(0 -27)" fill="none" stroke="#e9c48a" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">${markPaths}</g></svg>`
writeFileSync('public/favicon.svg', svg(1, 30))
const b = await chromium.launch()
for (const [name, size, scale] of [['icon-192', 192, 0.98], ['icon-512', 512, 0.98], ['icon-512-maskable', 512, 0.78]]) {
  const p = await b.newPage({ viewport: { width: size, height: size } })
  await p.setContent(`<style>body{margin:0}svg{display:block;width:100vw}</style>${svg(scale, 0)}`)
  await p.screenshot({ path: `public/icons/${name}.png` })
}
await b.close()
