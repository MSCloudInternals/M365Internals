import assert from 'node:assert/strict';
import childProcess, { spawn } from 'node:child_process';
import { EventEmitter, once } from 'node:events';
import { syncBuiltinESMExports } from 'node:module';
import { PassThrough } from 'node:stream';
import { test } from 'node:test';
import { z } from 'zod';
import { Worker } from '../server.mjs';

const id = 'a'.repeat(32);
const frame = (record) => Buffer.from(JSON.stringify(record) + '\n');
const request = (operation, args = {}) => JSON.stringify({ id, operation, arguments: args });

// Keep chunk boundaries and stream failures deterministic without starting a process.
function syntheticWorker(t) {
  const child = Object.assign(new EventEmitter(), { stdin: new PassThrough(), stdout: new PassThrough() });
  const spawn = t.mock.method(childProcess, 'spawn', () => child);
  syncBuiltinESMExports();
  try {
    const worker = new Worker('m365', {});
    t.after(() => worker.close());
    return worker;
  } finally {
    spawn.mock.restore();
    syncBuiltinESMExports();
  }
}

function assertClean(worker) {
  assert.equal(worker.pending, undefined);
  assert.equal(worker.buffer.length, 0);
}

test('split UTF-8 and CRLF survive framing, and a known worker error allows reuse', async (t) => {
  const worker = syntheticWorker(t);
  const { stdin, stdout } = worker.child;
  const first = worker.request('read', {}, z.string(), 5000);
  stdout.write(frame({ id: JSON.parse(stdin.read()).id, ok: false, error: 'not_connected' }));
  await assert.rejects(first, { message: 'not_connected' });
  assertClean(worker);

  const next = worker.request('read', {}, z.string(), 5000);
  const data = '東京 🌐';
  const line = Buffer.from(JSON.stringify({ id: JSON.parse(stdin.read()).id, ok: true, data }) + '\r\n');
  const split = line.indexOf('🌐') + 1;
  stdout.write(line.subarray(0, split));
  stdout.write(line.subarray(split));
  assert.equal(await next, data);
  assertClean(worker);
  assert.equal(worker.closed, false);
});

test('malformed responses close the worker and discard buffered bytes', async (t) => {
  for (const invalid of [
    () => Buffer.from('{\n'),
    () => frame(null),
    (id) => frame([{ id, ok: true, data: {} }]),
    () => frame({ id: 'wrong', ok: true, data: {} }),
    (id) => frame({ id, ok: 1, data: {} }),
    (id) => frame({ id, ok: true, error: 'invalid_request' }),
    (id) => frame({ id, ok: true, data: {}, extra: true }),
    (id) => frame({ id, ok: false, error: 'unknown' }),
    (id) => Buffer.concat([frame({ id, ok: true, data: {} }), Buffer.from('more')]),
    (id) => Buffer.from(`{"id":"${id}","ok":true,"data":"\xff"}\n`, 'latin1'),
  ]) {
    const worker = syntheticWorker(t);
    const pending = worker.request('read', {}, z.unknown(), 5000);
    worker.child.stdout.write(invalid(JSON.parse(worker.child.stdin.read()).id));
    await assert.rejects(pending, { message: 'response_invalid' });
    assert.equal(worker.closed, true);
    assertClean(worker);
  }
});

test('response limit is 256 KiB including the newline, measured across chunks', async (t) => {
  for (const size of [256 * 1024, 256 * 1024 + 1]) {
    const worker = syntheticWorker(t);
    const pending = worker.request('read', {}, z.string(), 5000);
    const record = { id: JSON.parse(worker.child.stdin.read()).id, ok: true, data: '🌐' };
    record.data += 'a'.repeat(size - frame(record).length);
    const line = frame(record);
    worker.child.stdout.write(line.subarray(0, -2));
    worker.child.stdout.write(line.subarray(-2));
    if (size === 256 * 1024) assert.equal(await pending, record.data);
    else await assert.rejects(pending, { message: 'response_invalid' });
    assertClean(worker);
  }
});

test('invalid and oversized requests write nothing and leave the worker usable', async (t) => {
  const worker = syntheticWorker(t);
  const { stdin, stdout } = worker.child;
  const value = '🌐'.padEnd(16384 - request('read', { value: '' }).length, 'é');
  for (const [op, args] of [['read', { value: value + 'a' }], [['read'], {}], ['read', [{}]], ['read', { n: 1n }]]) {
    await assert.rejects(worker.request(op, args, z.string(), 5000), { message: 'invalid_request' });
    assert.equal(stdin.read(), null);
    assertClean(worker);
  }
  const pending = worker.request('read', { value }, z.string(), 5000);
  const line = stdin.read().toString();
  assert.equal(line.length, 16384 + 1);
  stdout.write(frame({ id: JSON.parse(line).id, ok: true, data: 'ok' }));
  assert.equal(await pending, 'ok');
  assertClean(worker);
});

test('stdout errors and cancellation release a partial frame and settle once', async (t) => {
  for (const reason of ['worker_unavailable', 'cancelled']) {
    const worker = syntheticWorker(t);
    const controller = new AbortController();
    const pending = worker.request('read', {}, z.string(), 5000, controller.signal);
    worker.child.stdout.write('{"partial"');
    if (reason === 'cancelled') controller.abort();
    worker.child.stdout.emit('error', new Error('stream error'));
    await assert.rejects(pending, { message: reason });
    assert.equal(worker.closed, true);
    assertClean(worker);
  }
});

for (const [service, read] of [['m365', 'domains'], ['purview', 'ediscovery_cases']]) {
  test(`disconnected ${service} worker validates raw JSON and preserves date-like strings`, async () => {
    const status = request('status');
    const invalid = [
      '{', 'null', '1', `[${status}]`, status.replace('id', 'ID'), status.replace(id, 'ABC'),
      status.replace(',"operation":"status"', ''), status.replace('}', '}, "extra":1'),
      status.replace('{', '{"id":"duplicate",'), status.replace('{', '{/*comment*/'),
      request(['status']), request(null), request('status', [{}]), request('status', null),
      request('status', { padding: 'x'.repeat(16384) }),
    ];
    const caseId = '2026-01-02T03:04:05Z';
    const value = '🌐'.padEnd(16384 - request(read, { value: '' }).length, 'é');
    const lines = [...invalid, request(read, { value }), status, request(read, { caseId })];
    // Dot-source to inspect the last decoded argument after EOF without connecting.
    const child = spawn(process.env.MSCI_PWSH || 'pwsh', [
      '-NoLogo', '-NoProfile', '-NonInteractive', '-Command',
      '. ./worker.ps1; [Console]::WriteLine($arguments.caseId.GetType().Name); [Console]::WriteLine($arguments.caseId)',
    ], {
      cwd: new URL('../', import.meta.url),
      env: { ...process.env, MSCI_WORKER_SERVICE: service },
      timeout: 10000,
    });
    let stdout = '', stderr = '';
    child.stdout.setEncoding('utf8').on('data', (chunk) => { stdout += chunk; });
    child.stderr.setEncoding('utf8').on('data', (chunk) => { stderr += chunk; });
    child.stdin.end(lines.join('\n') + '\n');
    const [code] = await once(child, 'close');
    assert.equal(code, 0, stderr);
    const output = stdout.trimEnd().split(/\r?\n/);
    assert.deepEqual(output.splice(-2), ['String', caseId]);
    assert.equal(output.length, lines.length);
    const replies = output.map((line) => JSON.parse(line));
    for (const reply of replies.splice(0, invalid.length)) {
      assert.equal(reply.ok, false);
      assert.equal(reply.error, 'invalid_request');
    }
    const disconnected = { id, ok: false, error: 'not_connected' };
    assert.deepEqual(replies, [disconnected, { id, ok: true, data: {
      connected: false, accountVerification: 'Unknown', resourceTenantVerification: 'Unknown',
    } }, disconnected]);
  });
}
