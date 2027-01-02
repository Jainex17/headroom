import { type Plugin, defineConfig } from 'vite'

/** Puts the small style sheet into the page and asks for the font at once. Both save a round trip before the first picture. */
const inline: Plugin = {
  name: 'inline', enforce: 'post',
  transformIndexHtml: {
    order: 'post',
    handler(html, { bundle }) {
      if (!bundle) return html
      const files = Object.values(bundle), css = files.find(f => f.fileName.endsWith('.css')), font = files.find(f => f.fileName.endsWith('.woff2'))
      if (!css || css.type !== 'asset') return html
      const text = String(css.source).replaceAll('url(./', 'url(./assets/').replaceAll('url("./', 'url("./assets/')
      delete bundle[css.fileName]
      return html.replace(/\s*<link rel="stylesheet"[^>]*>/, () => `\n  ${font ? `<link rel="preload" href="./${font.fileName}" as="font" type="font/woff2" crossorigin>\n  ` : ''}<style>${text}</style>`)
    },
  },
}

// Relative paths, so the page also works under github.io/headroom/.
export default defineConfig({ base: './', plugins: [inline], build: { chunkSizeWarningLimit: 3000, assetsInlineLimit: 0, rollupOptions: { output: { entryFileNames: 'assets/page-[hash].js', chunkFileNames: 'assets/part-[hash].js' } } } })
