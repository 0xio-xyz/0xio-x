import { createApp } from './app.js';

const apps = new WeakMap();

export default {
  async fetch(request, env) {
    let app = apps.get(env);
    if (!app) {
      app = createApp({ env, fetchImpl: (u, i) => fetch(u, i), cache: env.CACHE_API === 'on' ? caches.default : null, kv: env.LAST_GOOD ?? null });
      apps.set(env, app);
    }
    return app.handle(request);
  },
};
