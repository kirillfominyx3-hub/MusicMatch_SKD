const MAX_HISTORY = 25;
const VALID_LOOP_MODES = ['off', 'track', 'queue'];
export const MAX_QUEUE_SIZE = 200;
export const QUEUE_LIMIT_MESSAGE = `Очередь заполнена: максимум ${MAX_QUEUE_SIZE} треков на сервер.`;

export class QueueLimitError extends RangeError {
  constructor(message = QUEUE_LIMIT_MESSAGE) {
    super(message);
    this.name = 'QueueLimitError';
    this.code = 'QUEUE_LIMIT';
  }
}

export class GuildQueue {
  constructor(guildId, { nowFn = () => Date.now() } = {}) {
    this.guildId = String(guildId);
    this._now = nowFn;
    this.current = null;
    this.queue = [];
    this.history = [];
    this.volume = 100;
    this.loopMode = 'off';
    this.paused = false;
    this.startedAtMs = null;
    this.pausedAtMs = null;
    this.accumulatedPausedMs = 0;
    this.textChannelId = null;
  }

  get totalTracks() {
    return this.queue.length + (this.current ? 1 : 0);
  }

  get isFull() {
    return this.totalTracks >= MAX_QUEUE_SIZE;
  }

  _pushHistory(track) {
    if (!track) return;
    this.history.push({ ...track });
    if (this.history.length > MAX_HISTORY) {
      this.history.splice(0, this.history.length - MAX_HISTORY);
    }
  }

  _resetTiming() {
    this.paused = false;
    this.startedAtMs = null;
    this.pausedAtMs = null;
    this.accumulatedPausedMs = 0;
  }

  enqueue(track, { playNow = false } = {}) {
    if (!track || !track.videoId) {
      throw new Error('Track must have a valid videoId');
    }
    const item = { ...track };

    if (!this.current) {
      this.current = item;
      this._resetTiming();
      return { startedImmediately: true, position: 0, track: item };
    }

    if (playNow) {
      this._pushHistory(this.current);
      this.current = item;
      this._resetTiming();
      return { startedImmediately: true, position: 0, track: item };
    }

    if (this.isFull) {
      throw new QueueLimitError();
    }

    this.queue.push(item);
    return { startedImmediately: false, position: this.queue.length, track: item };
  }

  enqueueMany(tracks) {
    if (!Array.isArray(tracks) || tracks.length === 0) {
      return {
        startedImmediately: false,
        added: 0,
        skipped: 0,
        limitReached: false,
        message: '',
      };
    }
    const valid = tracks.filter((t) => t && t.videoId).map((t) => ({ ...t }));
    if (valid.length === 0) {
      return {
        startedImmediately: false,
        added: 0,
        skipped: 0,
        limitReached: false,
        message: '',
      };
    }

    let startedImmediately = false;
    let added = 0;
    let limitReached = false;
    for (const track of valid) {
      try {
        const res = this.enqueue(track);
        added += 1;
        if (res.startedImmediately) {
          startedImmediately = true;
        }
      } catch (err) {
        if (err instanceof QueueLimitError) {
          limitReached = true;
          break;
        }
        throw err;
      }
    }
    const skipped = valid.length - added;
    return {
      startedImmediately,
      added,
      skipped,
      limitReached,
      message: limitReached ? QUEUE_LIMIT_MESSAGE : '',
    };
  }

  next({ manualSkip = false } = {}) {
    if (this.current) {
      if (this.loopMode === 'track' && !manualSkip) {
        this._resetTiming();
        return this.current;
      }

      this._pushHistory(this.current);

      if (this.loopMode === 'queue') {
        this.queue.push({ ...this.current });
      }
    }

    this.current = this.queue.length > 0 ? this.queue.shift() : null;
    this._resetTiming();
    return this.current;
  }

  previous() {
    if (this.history.length === 0) {
      return null;
    }
    const prevTrack = this.history.pop();
    if (this.current) {
      this.queue.unshift({ ...this.current });
    }
    this.current = prevTrack;
    this._resetTiming();
    return this.current;
  }

  shuffle(randomFn = Math.random) {
    for (let i = this.queue.length - 1; i > 0; i -= 1) {
      const j = Math.floor(randomFn() * (i + 1));
      [this.queue[i], this.queue[j]] = [this.queue[j], this.queue[i]];
    }
    return this.queue;
  }

  remove(oneBasedIndex) {
    const idx = Number(oneBasedIndex);
    if (!Number.isInteger(idx) || idx < 1 || idx > this.queue.length) {
      return null;
    }
    const [removed] = this.queue.splice(idx - 1, 1);
    return removed || null;
  }

  clear() {
    const count = this.queue.length;
    this.queue = [];
    return count;
  }

  stop() {
    this.current = null;
    this.queue = [];
    this._resetTiming();
  }

  setLoop(mode) {
    const normalized = String(mode || '').trim().toLowerCase();
    if (!VALID_LOOP_MODES.includes(normalized)) {
      throw new RangeError(`Unsupported loop mode: ${mode}`);
    }
    this.loopMode = normalized;
    return this.loopMode;
  }

  cycleLoop() {
    const idx = VALID_LOOP_MODES.indexOf(this.loopMode);
    this.loopMode = VALID_LOOP_MODES[(idx + 1) % VALID_LOOP_MODES.length];
    return this.loopMode;
  }

  setVolume(value) {
    const num = Number(value);
    if (!Number.isFinite(num)) {
      return this.volume;
    }
    this.volume = Math.max(0, Math.min(200, Math.round(num)));
    return this.volume;
  }

  markStarted() {
    this.startedAtMs = this._now();
    this.paused = false;
    this.pausedAtMs = null;
    this.accumulatedPausedMs = 0;
  }

  markPaused(isPaused) {
    const flag = Boolean(isPaused);
    if (flag && !this.paused) {
      this.paused = true;
      this.pausedAtMs = this._now();
    } else if (!flag && this.paused) {
      if (this.pausedAtMs !== null) {
        this.accumulatedPausedMs += Math.max(0, this._now() - this.pausedAtMs);
      }
      this.paused = false;
      this.pausedAtMs = null;
    }
  }

  getPositionSeconds() {
    if (!this.current || this.startedAtMs === null) {
      return 0;
    }
    const effectiveNow = this.paused && this.pausedAtMs !== null ? this.pausedAtMs : this._now();
    const elapsedMs = Math.max(0, effectiveNow - this.startedAtMs - this.accumulatedPausedMs);
    let sec = Math.floor(elapsedMs / 1000);
    if (this.current.durationSeconds > 0) {
      sec = Math.min(sec, this.current.durationSeconds);
    }
    return sec;
  }

  snapshot() {
    return {
      guildId: this.guildId,
      current: this.current ? { ...this.current } : null,
      queue: this.queue.map((t) => ({ ...t })),
      queueLength: this.queue.length,
      historyLength: this.history.length,
      volume: this.volume,
      loopMode: this.loopMode,
      paused: this.paused,
      positionSeconds: this.getPositionSeconds(),
      textChannelId: this.textChannelId,
    };
  }
}

export class QueueRegistry {
  constructor() {
    this._queues = new Map();
  }

  get(guildId) {
    return this._queues.get(String(guildId)) || null;
  }

  getOrCreate(guildId, options = {}) {
    const key = String(guildId);
    let queue = this._queues.get(key);
    if (!queue) {
      queue = new GuildQueue(key, options);
      this._queues.set(key, queue);
    }
    return queue;
  }

  has(guildId) {
    return this._queues.has(String(guildId));
  }

  delete(guildId) {
    return this._queues.delete(String(guildId));
  }

  values() {
    return this._queues.values();
  }

  entries() {
    return this._queues.entries();
  }

  get size() {
    return this._queues.size;
  }
}
