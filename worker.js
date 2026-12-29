import { ACTIVITY_HTML } from './worker_activity.js';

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

    // Discord Activity (Embedded App) & компактное веб-окно управления
    if (url.pathname === '/activity' || url.pathname === '/activity/') {
      return new Response(ACTIVITY_HTML, {
        status: 200,
        headers: {
          'Content-Type': 'text/html; charset=utf-8',
          'Cache-Control': 'no-cache',
          'Content-Security-Policy':
            "default-src 'self' 'unsafe-inline' https: data:; frame-ancestors 'self' https://discord.com https://*.discord.com https://*.discordsays.com;",
        },
      });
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
      const clientIp = request.headers.get('cf-connecting-ip') || '';

      const corsHeaders = {
        'Access-Control-Allow-Origin': url.origin,
        'Vary': 'Origin',
        'Access-Control-Expose-Headers': 'Content-Range, Accept-Ranges, Content-Length',
      };

      const upgrade = request.headers.get('Upgrade');
      if (upgrade && upgrade.toLowerCase() === 'websocket') {
        try {
          const wsHeaders = new Headers(request.headers);
          wsHeaders.delete('host');
          wsHeaders.delete('cf-connecting-ip');
          if (clientIp) {
            wsHeaders.set('X-Real-IP', clientIp);
            wsHeaders.set('X-Forwarded-For', clientIp);
          }
          return await fetch(upstreamUrl, {
            method: request.method,
            headers: wsHeaders,
          });
        } catch (err) {
          return new Response(JSON.stringify({ detail: 'WebSocket upstream unavailable' }), {
            status: 502,
            headers: { 'Content-Type': 'application/json', ...corsHeaders },
          });
        }
      }

      if (request.method === 'OPTIONS') {
        return new Response(null, {
          status: 204,
          headers: {
            ...corsHeaders,
            'Access-Control-Allow-Methods': 'GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS',
            'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Admin-Key, Range',
            'Access-Control-Max-Age': '86400',
          },
        });
      }

      const headers = new Headers(request.headers);
      headers.delete('host');
      headers.delete('cf-connecting-ip');
      if (clientIp) {
        headers.set('X-Real-IP', clientIp);
        headers.set('X-Forwarded-For', clientIp);
      }

      const upstreamReq = new Request(upstreamUrl, {
        method: request.method,
        headers,
        body: request.method === 'GET' || request.method === 'HEAD' ? undefined : request.body,
        redirect: 'manual',
      });

      try {
        const resp = await fetch(upstreamReq);
        const respHeaders = new Headers(resp.headers);
        respHeaders.set('Access-Control-Allow-Origin', url.origin);
        respHeaders.set('Vary', 'Origin');
        respHeaders.set('Access-Control-Expose-Headers', 'Content-Range, Accept-Ranges, Content-Length');

        return new Response(resp.body, {
          status: resp.status,
          statusText: resp.statusText,
          headers: respHeaders,
        });
      } catch (err) {
        return new Response(JSON.stringify({ detail: 'Upstream API unavailable' }), {
          status: 502,
          headers: { 'Content-Type': 'application/json', ...corsHeaders },
        });
      }
    }

    return env.ASSETS.fetch(request);
  },
};
