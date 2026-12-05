import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { resolve } from 'path'

export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: {
      '@': resolve(__dirname, 'src'),
    },
  },
  server: {
    port: 3000,
    // The field guide inlines the repo's own docs/ and deployment.md at build
    // time, so the dev server needs read access one level above web/.
    fs: { allow: [resolve(__dirname, '..')] },
  },
})
