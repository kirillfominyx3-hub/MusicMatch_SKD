import test from 'node:test';
import assert from 'node:assert/strict';
import {
  classifyChangedServices,
  parseLsRemoteSha,
} from './auto_deploy.mjs';

test('parseLsRemoteSha extracts 40-char commit SHA', () => {
  assert.equal(
    parseLsRemoteSha('a3f109d1234567890abcdef1234567890abcdef1\trefs/heads/main\n'),
    'a3f109d1234567890abcdef1234567890abcdef1'
  );
  assert.equal(parseLsRemoteSha(''), '');
  assert.equal(parseLsRemoteSha('invalid-line'), '');
});

test('classifyChangedServices detects backend_go and discord_bot changes cleanly', () => {
  assert.deepEqual(
    classifyChangedServices(['README.md', 'lib/main.dart']),
    []
  );
  assert.deepEqual(
    classifyChangedServices(['backend_go/handlers/music_vk.go']).map((s) => s.name),
    ['musicmatch-api']
  );
  assert.deepEqual(
    classifyChangedServices(['discord_bot/src/commands.js']).map((s) => s.name),
    ['discord-bot']
  );
  assert.deepEqual(
    classifyChangedServices([
      'backend_go/main.go',
      'discord_bot/src/musicApi.js',
    ]).map((s) => s.name),
    ['musicmatch-api', 'discord-bot']
  );
});
