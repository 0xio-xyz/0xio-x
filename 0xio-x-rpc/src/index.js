import { createApp } from './app.js';

const apps = new WeakMap();

export default {
  async fetch(request, env) {
    let app = apps.get(env);
    if (!app) {
      app = createApp({ env, fetchImpl: (u, i) => fetch(u, i) });
      apps.set(env, app);
    }
    return app.handle(request);
  },
};
