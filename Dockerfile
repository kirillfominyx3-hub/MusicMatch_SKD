# ============================================================
# Multi-stage Dockerfile для Go-бэкенда MusicMatch
# Включает Go 1.24+, Python3, ffmpeg и yt-dlp (актуальный бинарник)
# ============================================================

FROM golang:alpine AS builder

ENV GOTOOLCHAIN=auto
WORKDIR /src
COPY backend_go/go.mod backend_go/go.sum ./
RUN go mod download

COPY backend_go/ ./
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /out/musicmatch-server .

# ------------------------------------------------------------
# Runtime образ
# ------------------------------------------------------------
FROM alpine:3.20

RUN apk add --no-cache \
    ca-certificates \
    ffmpeg \
    python3 \
    py3-pip \
    nodejs \
    curl \
    unzip \
    tzdata \
    && curl -L https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -o /usr/local/bin/yt-dlp \
    && chmod a+rx /usr/local/bin/yt-dlp \
    && mkdir -p /etc/yt-dlp/plugins \
    && curl -fsSL https://github.com/Brainicism/bgutil-ytdlp-pot-provider/releases/latest/download/bgutil-ytdlp-pot-provider.zip -o /tmp/bgutil-pot.zip \
    && unzip -q /tmp/bgutil-pot.zip -d /etc/yt-dlp/plugins \
    && rm -f /tmp/bgutil-pot.zip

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

CMD ["sh", "-c", "mkdir -p /app/data/chat_uploads /app/data/audio_cache && ln -sfn /app/data/chat_uploads /app/chat_uploads && ln -sfn /app/data/audio_cache /app/audio_cache && exec /app/musicmatch-server"]
