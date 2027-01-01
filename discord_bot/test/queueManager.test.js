import test from 'node:test';
import assert from 'node:assert/strict';
import {
  GuildQueue,
  QueueRegistry,
  MAX_QUEUE_SIZE,
  QueueLimitError,
  QUEUE_LIMIT_MESSAGE,
} from '../src/queueManager.js';

function makeTrack(id, durationSeconds = 180) {
  return {
    videoId: id,
    title: `Track ${id}`,
    artist: `Artist ${id}`,
    thumbnailUrl: `https://example.com/${id}.jpg`,
    durationSeconds,
    source: 'youtube',
    requestedBy: 'Tester',
  };
}

test('GuildQueue enqueue, playNow, and QueueRegistry', () => {
  const registry = new QueueRegistry();
  const q = registry.getOrCreate('guild-1');
  assert.equal(registry.size, 1);
  assert.equal(registry.get('guild-1'), q);

  const r1 = q.enqueue(makeTrack('v1'));
  assert.equal(r1.startedImmediately, true);
  assert.equal(r1.position, 0);
  assert.equal(q.current.videoId, 'v1');
  assert.equal(q.queue.length, 0);

  const r2 = q.enqueue(makeTrack('v2'));
  assert.equal(r2.startedImmediately, false);
  assert.equal(r2.position, 1);
  assert.equal(q.queue.length, 1);

  const r3 = q.enqueue(makeTrack('v3'), { playNow: true });
  assert.equal(r3.startedImmediately, true);
  assert.equal(q.current.videoId, 'v3');
  assert.equal(q.history.length, 1);
  assert.equal(q.history[0].videoId, 'v1');
  assert.equal(q.queue[0].videoId, 'v2');
});

test('GuildQueue enqueueMany adds batch cleanly', () => {
  const q = new GuildQueue('guild-batch');
  const res = q.enqueueMany([makeTrack('a'), makeTrack('b'), null, makeTrack('c')]);
  assert.equal(res.startedImmediately, true);
  assert.equal(res.added, 3);
  assert.equal(q.current.videoId, 'a');
  assert.deepEqual(
    q.queue.map((t) => t.videoId),
    ['b', 'c']
  );

  const res2 = q.enqueueMany([makeTrack('d')]);
  assert.equal(res2.startedImmediately, false);
  assert.equal(res2.added, 1);
  assert.equal(q.queue.length, 3);
});

test('GuildQueue next respects loopMode off, track, and queue plus history cap', () => {
  const q = new GuildQueue('guild-loop');
  q.enqueueMany([makeTrack('t1'), makeTrack('t2')]);

  // loopMode = off
  assert.equal(q.next().videoId, 't2');
  assert.equal(q.history.length, 1);
  assert.equal(q.history[0].videoId, 't1');

  // loopMode = track repeats current on natural next()
  q.setLoop('track');
  assert.equal(q.next().videoId, 't2');
  assert.equal(q.current.videoId, 't2');
  assert.equal(q.history.length, 1);

  // manualSkip advances even in loop track mode
  q.enqueue(makeTrack('t3'));
  assert.equal(q.next({ manualSkip: true }).videoId, 't3');
  assert.equal(q.history.at(-1).videoId, 't2');

  // loopMode = queue pushes finished track to back of queue
  q.setLoop('queue');
  q.enqueue(makeTrack('t4'));
  assert.equal(q.next().videoId, 't4');
  assert.equal(q.queue.at(-1).videoId, 't3');
  assert.equal(q.next().videoId, 't3');
  assert.equal(q.queue.at(-1).videoId, 't4');

  // history cap of 25
  for (let i = 0; i < 40; i += 1) {
    q.next();
  }
  assert.equal(q.history.length, 25);
});

test('GuildQueue previous restores history and puts current back at front', () => {
  const q = new GuildQueue('guild-prev');
  assert.equal(q.previous(), null);

  q.enqueueMany([makeTrack('p1'), makeTrack('p2'), makeTrack('p3')]);
  q.next(); // current = p2, history = [p1], queue = [p3]
  assert.equal(q.current.videoId, 'p2');

  const prev = q.previous();
  assert.equal(prev.videoId, 'p1');
  assert.deepEqual(
    q.queue.map((t) => t.videoId),
    ['p2', 'p3']
  );
  assert.equal(q.history.length, 0);
});

test('GuildQueue shuffle, remove, clear, cycleLoop, and setVolume clamping', () => {
  const q = new GuildQueue('guild-ops');
  q.enqueueMany([makeTrack('1'), makeTrack('2'), makeTrack('3'), makeTrack('4')]);

  // Deterministic shuffle
  q.shuffle(() => 0);
  assert.equal(q.queue.length, 3);
  assert.deepEqual(
    [...q.queue.map((t) => t.videoId)].sort(),
    ['2', '3', '4']
  );

  // Remove invalid indices
  assert.equal(q.remove(0), null);
  assert.equal(q.remove(99), null);
  assert.equal(q.remove(1.5), null);

  // Remove valid 1-based index
  const removed = q.remove(2);
  assert.ok(removed);
  assert.equal(q.queue.length, 2);

  // Clear queue keeps current playing
  const cleared = q.clear();
  assert.equal(cleared, 2);
  assert.equal(q.queue.length, 0);
  assert.equal(q.current.videoId, '1');

  // Loop cycling and validation
  assert.equal(q.loopMode, 'off');
  assert.equal(q.cycleLoop(), 'track');
  assert.equal(q.cycleLoop(), 'queue');
  assert.equal(q.cycleLoop(), 'off');
  assert.throws(() => q.setLoop('invalid'), RangeError);

  // Volume clamping 0..200
  assert.equal(q.setVolume(-50), 0);
  assert.equal(q.setVolume(350), 200);
  assert.equal(q.setVolume(74.6), 75);
  assert.equal(q.setVolume('not-a-number'), 75);
});

test('GuildQueue enforces defensive queue size limit with a clear message', () => {
  const q = new GuildQueue('guild-limit');
  assert.equal(MAX_QUEUE_SIZE, 200);

  const bigBatch = Array.from({ length: 250 }, (_, i) => makeTrack(`limit-${i}`));
  const first = q.enqueueMany(bigBatch);
  assert.equal(first.startedImmediately, true);
  assert.equal(first.added, MAX_QUEUE_SIZE);
  assert.equal(first.skipped, 50);
  assert.equal(first.limitReached, true);
  assert.equal(first.message, QUEUE_LIMIT_MESSAGE);
  assert.equal(q.totalTracks, MAX_QUEUE_SIZE);
  assert.equal(q.queue.length, MAX_QUEUE_SIZE - 1);

  const overflow = q.enqueueMany([makeTrack('overflow')]);
  assert.equal(overflow.added, 0);
  assert.equal(overflow.skipped, 1);
  assert.equal(overflow.limitReached, true);
  assert.equal(overflow.message, QUEUE_LIMIT_MESSAGE);
  assert.equal(q.totalTracks, MAX_QUEUE_SIZE);

  assert.throws(
    () => q.enqueue(makeTrack('single-overflow')),
    (err) => err instanceof QueueLimitError && err.message === QUEUE_LIMIT_MESSAGE
  );

  // playNow replaces the current track without growing the queue
  const replaced = q.enqueue(makeTrack('play-now'), { playNow: true });
  assert.equal(replaced.startedImmediately, true);
  assert.equal(q.current.videoId, 'play-now');
  assert.equal(q.totalTracks, MAX_QUEUE_SIZE);
});

test('GuildQueue elapsed timer tracks play/pause intervals accurately', () => {
  let fakeNow = 10_000;
  const q = new GuildQueue('guild-time', { nowFn: () => fakeNow });
  q.enqueue(makeTrack('song', 120));

  assert.equal(q.getPositionSeconds(), 0);
  q.markStarted();

  fakeNow += 30_000;
  assert.equal(q.getPositionSeconds(), 30);

  // Pause for 20 seconds — elapsed should freeze at 30s
  q.markPaused(true);
  fakeNow += 20_000;
  assert.equal(q.getPositionSeconds(), 30);

  // Resume and play 15 more seconds -> 45s total
  q.markPaused(false);
  fakeNow += 15_000;
  assert.equal(q.getPositionSeconds(), 45);

  // Clamps to durationSeconds
  fakeNow += 200_000;
  assert.equal(q.getPositionSeconds(), 120);

  const snap = q.snapshot();
  assert.equal(snap.guildId, 'guild-time');
  assert.equal(snap.positionSeconds, 120);
  assert.equal(snap.paused, false);
  assert.equal(snap.current.videoId, 'song');
});
