import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { VitePWA } from 'vite-plugin-pwa'
import { execSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'

// A versão é o commit: o app compara a que está rodando com a publicada e se atualiza sozinho.
let version
try { version = execSync('git rev-parse --short HEAD').toString().trim() } catch { version = 'dev-' + Date.now() }
mkdirSync('public', { recursive: true })
writeFileSync('public/version.json', JSON.stringify({ version }) + '\n')

export default defineConfig({
  base: './',
  define: { __APP_VERSION__: JSON.stringify(version) },
  plugins: [
    react(),
    VitePWA({
      registerType: 'autoUpdate',
      manifest: {
        name: 'Torneio Aker', short_name: 'Aker', lang: 'pt-BR',
        description: 'Os Leões do Horizonte. Entre o ontem e o amanhã.',
        start_url: '.', scope: '.', display: 'standalone', orientation: 'portrait',
        background_color: '#101619', theme_color: '#101619',
        icons: [
          { src: 'icons/icon-192.png', sizes: '192x192', type: 'image/png' },
          { src: 'icons/icon-512.png', sizes: '512x512', type: 'image/png' },
          { src: 'icons/icon-512-maskable.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' }
        ]
      },
      workbox: { importScripts: ['push.js'], globPatterns: ['**/*.{js,css,html,svg,png,woff2}'], globIgnores: ['**/version.json'] }
    })
  ]
})
