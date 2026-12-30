# ============================================================
# Multi-stage Dockerfile для Go-бэкенда MusicMatch (root build)
# Включает Go, Python3, Node.js, ffmpeg, yt-dlp[default,curl-cffi,deno] и bgutil-pot
# ============================================================

FROM golang:alpine AS builder

ENV GOTOOLCHAIN=auto
WORKDIR /src
COPY backend_go/go.mod backend_go/go.sum ./
RUN go mod download

COPY backend_go/ ./
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /out/musicmatch-server .

# ------------------------------------------------------------
# Runtime образ (Debian Bookworm Slim — glibc для bgutil-pot и curl_cffi)
# ------------------------------------------------------------
FROM debian:bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    ffmpeg \
    python3 \
    python3-pip \
    nodejs \
    curl \
    unzip \
    tzdata \
    && rm -rf /var/lib/apt/lists/* \
    && pip3 install --no-cache-dir --break-system-packages -U --pre "yt-dlp[default,curl-cffi,deno]" \
    && curl -fsSL https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/latest/download/bgutil-pot-linux-x86_64 -o /usr/local/bin/bgutil-pot \
    && chmod a+rx /usr/local/bin/bgutil-pot \
    && mkdir -p /etc/yt-dlp/plugins/bgutil-ytdlp-pot-provider /root/.config/yt-dlp \
    && curl -fsSL https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/latest/download/bgutil-ytdlp-pot-provider-rs.zip -o /tmp/pot.zip \
    && unzip -q /tmp/pot.zip -d /etc/yt-dlp/plugins/bgutil-ytdlp-pot-provider \
    && ln -sfn /etc/yt-dlp/plugins /root/.config/yt-dlp/plugins \
    && rm -f /tmp/pot.zip

WORKDIR /app
RUN mkdir -p /app/data /app/audio_cache

COPY --from=builder /out/musicmatch-server /app/musicmatch-server

ENV PORT=8000 \
    DB_PATH=/app/data/musicmatch.db \
    YTDLP_PATH=/usr/local/bin/yt-dlp \
    TRUST_PROXY=true

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD curl -fsS http://127.0.0.1:8000/health || exit 1

CMD ["sh", "-c", "mkdir -p /app/data/chat_uploads /app/data/audio_cache && ln -sfn /app/data/chat_uploads /app/chat_uploads && ln -sfn /app/data/audio_cache /app/audio_cache && (/usr/local/bin/bgutil-pot server --host 127.0.0.1 --port 4416 >/dev/null 2>&1 &) && sleep 0.5 && exec /app/musicmatch-server"]
