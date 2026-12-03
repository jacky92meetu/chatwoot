import { defineConfig } from 'vite';
import ruby from 'vite-plugin-ruby';
import vue from '@vitejs/plugin-vue';
import { aliases, vueOptions } from './vite.shared';
import yaml from '@rollup/plugin-yaml';

export default defineConfig({
  plugins: [ruby(), vue(vueOptions), yaml()],
  css: {
    preprocessorOptions: {
      scss: {
        api: 'modern-compiler',
      },
    },
  },
  resolve: { alias: aliases },
  server: {
    // Used only by the local Docker dev stack. Rails reaches Vite over the
    // Compose network at http://chatwoot-vite:3036.
    host: '0.0.0.0',
    allowedHosts: ['chatwoot-vite', 'localhost', '127.0.0.1'],
  },
});
