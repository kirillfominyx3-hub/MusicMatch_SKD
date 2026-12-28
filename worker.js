const API_ORIGIN = 'https://musicmatch-api-production-3f1c14cc.up.railway.app';

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const isLocal = url.hostname === 'localhost' || url.hostname === '127.0.0.1';
    if (!isLocal && (url.protocol === 'http:' || url.hostname === 'www.musicmatch.bond')) {
      url.protocol = 'https:';
      if (url.hostname === 'www.musicmatch.bond') {
        url.hostname = 'musicmatch.bond';
      }
      return Response.redirect(url.toString(), 301);
    }

    // Динамический конфиг: направляет браузер через same-origin /api прокси Cloudflare,
    // чтобы обходить блокировки/таймауты провайдеров до *.up.railway.app и убрать CORS preflight.
    if (url.pathname === '/server_config.json') {
      const apiUrl = isLocal ? 'http://127.0.0.1:8000' : `${url.origin}/api`;
      return new Response(
        JSON.stringify({
          updated_at: new Date().toISOString(),
          api_url: apiUrl,
        }),
        {
          status: 200,
          headers: {
            'Content-Type': 'application/json; charset=utf-8',
            'Cache-Control': 'no-store',
          },
        },
      );
    }

    // Same-origin прокси для API, стриминга аудио (Range) и WebSocket чата
    if (url.pathname === '/api' || url.pathname.startsWith('/api/')) {
      const targetPath = url.pathname.slice(4) || '/';
      const upstreamUrl = `${API_ORIGIN}${targetPath}${url.search}`;

      const upgrade = request.headers.get('Upgrade');
      if (upgrade && upgrade.toLowerCase() === 'websocket') {
        return fetch(upstreamUrl, request);
      }

      if (request.method === 'OPTIONS') {
        return new Response(null, {
          status: 204,
          headers: {
            'Access-Control-Allow-Origin': url.origin,
            'Access-Control-Allow-Methods': 'GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS',
            'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Admin-Key, Range',
            'Access-Control-Max-Age': '86400',
          },
        });
      }

      const headers = new Headers(request.headers);
      headers.delete('host');
      headers.delete('cf-connecting-ip');

      const upstreamReq = new Request(upstreamUrl, {
        method: request.method,
        headers,
        body: request.method === 'GET' || request.method === 'HEAD' ? undefined : request.body,
        redirect: 'follow',
      });

      const resp = await fetch(upstreamReq);
      const respHeaders = new Headers(resp.headers);
      respHeaders.set('Access-Control-Allow-Origin', url.origin);
      respHeaders.set('Vary', 'Origin');

      return new Response(resp.body, {
        status: resp.status,
        statusText: resp.statusText,
        headers: respHeaders,
      });
    }

    return env.ASSETS.fetch(request);
  },
};
