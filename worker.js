import { ACTIVITY_HTML } from './worker_activity.js';

const API_ORIGIN = 'https://musicmatch-api-production-eda6995b.up.railway.app';

export default {
  async fetch(request, env, ctx) {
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
          'X-Content-Type-Options': 'nosniff',
          'Referrer-Policy': 'no-referrer',
          'Content-Security-Policy':
            "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' https: data:; connect-src 'self'; object-src 'none'; base-uri 'self'; frame-ancestors 'self' https://discord.com https://*.discord.com https://*.discordsays.com;",
        },
      });
    }

    // Same-origin резолвер ссылок YouTube / Spotify / SoundCloud для /activity (без CORS-ошибок)
    if (url.pathname === '/activity/resolve') {
      const rawUrl = (url.searchParams.get('url') || '').trim();
      const jsonResp = (obj, status = 200) =>
        new Response(JSON.stringify(obj), {
          status,
          headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' },
        });
      if (!rawUrl || !/^https?:\/\//i.test(rawUrl)) {
        return jsonResp({ detail: 'Некорректная ссылка' }, 400);
      }
      let parsed;
      try {
        parsed = new URL(rawUrl);
      } catch {
        return jsonResp({ detail: 'Некорректная ссылка' }, 400);
      }
      if (!parsed.hostname || parsed.username || parsed.password) {
        return jsonResp({ detail: 'Некорректная ссылка' }, 400);
      }
      const host = parsed.hostname.toLowerCase().replace(/^www\./, '');
      const extractYtId = () => {
        if (host === 'youtu.be') {
          const seg = parsed.pathname.split('/').filter(Boolean)[0] || '';
          return /^[A-Za-z0-9_-]{11}$/.test(seg) ? seg : '';
        }
        if (host === 'youtube.com' || host === 'm.youtube.com' || host === 'music.youtube.com') {
          const v = parsed.searchParams.get('v') || '';
          if (/^[A-Za-z0-9_-]{11}$/.test(v)) return v;
          const parts = parsed.pathname.split('/').filter(Boolean);
          if (parts.length >= 2 && (parts[0] === 'shorts' || parts[0] === 'embed' || parts[0] === 'live')) {
            return /^[A-Za-z0-9_-]{11}$/.test(parts[1]) ? parts[1] : '';
          }
        }
        return '';
      };

      const ytId = extractYtId();
      if (ytId) {
        try {
          const oe = await fetch(
            `https://www.youtube.com/oembed?url=${encodeURIComponent(`https://www.youtube.com/watch?v=${ytId}`)}&format=json`,
          );
          if (oe.ok) {
            const meta = await oe.json();
            return jsonResp({
              tracks: [{
                video_id: ytId,
                title: String(meta.title || 'YouTube Track').trim(),
                artist: String(meta.author_name || 'YouTube').trim(),
                thumbnail_url: String(meta.thumbnail_url || `https://i.ytimg.com/vi/${ytId}/hqdefault.jpg`),
                duration_seconds: 0,
                source: 'youtube',
              }],
            });
          }
        } catch {}
        return jsonResp({
          tracks: [{
            video_id: ytId,
            title: `YouTube (${ytId})`,
            artist: 'YouTube',
            thumbnail_url: `https://i.ytimg.com/vi/${ytId}/hqdefault.jpg`,
            duration_seconds: 0,
            source: 'youtube',
          }],
        });
      }

      if (host === 'open.spotify.com') {
        try {
          const oe = await fetch(`https://open.spotify.com/oembed?url=${encodeURIComponent(rawUrl)}`);
          if (oe.ok) {
            const meta = await oe.json();
            return jsonResp({ query: [meta.title, meta.author_name].filter(Boolean).join(' ').trim() });
          }
        } catch {}
        return jsonResp({ detail: 'Не удалось прочитать ссылку Spotify' }, 502);
      }

      if (host === 'soundcloud.com' || host === 'm.soundcloud.com' || host === 'on.soundcloud.com') {
        try {
          const oe = await fetch(`https://soundcloud.com/oembed?format=json&url=${encodeURIComponent(rawUrl)}`);
          if (oe.ok) {
            const meta = await oe.json();
            return jsonResp({ query: [meta.title, meta.author_name].filter(Boolean).join(' ').trim() });
          }
        } catch {}
        return jsonResp({ detail: 'Не удалось прочитать ссылку SoundCloud' }, 502);
      }

      return jsonResp({ detail: 'Неподдерживаемая ссылка' }, 400);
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

      // Cloudflare Edge Cache для публичных GET-ответов (ленты, подсказки, обложки),
      // чтобы 100+ одновременных пользователей обслуживались с CDN без нагрузки на Railway.
      const edgeCacheTTL =
        request.method === 'GET' && !request.headers.get('Range')
          ? targetPath === '/music/artwork'
            ? 86400
            : targetPath === '/music/trending' ||
                targetPath === '/music/vk-hits' ||
                targetPath === '/music/soundcloud-viral' ||
                targetPath === '/music/recommendations'
              ? 120
              : targetPath === '/music/suggest' && !request.headers.get('Authorization')
                ? 60
                : 0
          : 0;
      const cacheKey = edgeCacheTTL > 0 ? new Request(url.toString(), { method: 'GET' }) : null;
      if (cacheKey) {
        const hit = await caches.default.match(cacheKey);
        if (hit) {
          const hitHeaders = new Headers(hit.headers);
          hitHeaders.set('Access-Control-Allow-Origin', url.origin);
          hitHeaders.set('Vary', 'Origin');
          hitHeaders.set('X-Edge-Cache', 'HIT');
          return new Response(hit.body, { status: hit.status, headers: hitHeaders });
        }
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

        const nullBody = [101, 204, 205, 304].includes(resp.status);
        if (cacheKey && !nullBody && resp.status === 200) {
          const cacheHeaders = new Headers(respHeaders);
          cacheHeaders.set('Cache-Control', `public, max-age=${edgeCacheTTL}, s-maxage=${edgeCacheTTL}`);
          cacheHeaders.delete('Set-Cookie');
          const outResp = new Response(resp.body, { status: resp.status, headers: cacheHeaders });
          outResp.headers.set('X-Edge-Cache', 'MISS');
          ctx.waitUntil(caches.default.put(cacheKey, outResp.clone()));
          return outResp;
        }
        return new Response(nullBody ? null : resp.body, {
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

    // Bust legacy immutable browser cache for MaterialIcons-Regular.otf
    if (url.pathname === '/assets/FontManifest.json') {
      const resp = await env.ASSETS.fetch(request);
      if (!resp.ok) return resp;
      const text = await resp.text();
      const busted = text.replaceAll(
        'fonts/MaterialIcons-Regular.otf',
        'fonts/MaterialIcons-Regular.otf?v=2',
      );
      const headers = new Headers(resp.headers);
      headers.set('Content-Type', 'application/json; charset=utf-8');
      headers.set('Cache-Control', 'no-cache');
      return new Response(busted, { status: resp.status, headers });
    }

    if (url.pathname.startsWith('/assets/fonts/')) {
      const resp = await env.ASSETS.fetch(request);
      const headers = new Headers(resp.headers);
      headers.set('Cache-Control', 'public, max-age=0, must-revalidate');
      return new Response(resp.body, {
        status: resp.status,
        statusText: resp.statusText,
        headers,
      });
    }

    return env.ASSETS.fetch(request);
  },
};
