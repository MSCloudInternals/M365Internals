import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { test } from 'node:test';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { ErrorCode } from '@modelcontextprotocol/sdk/types.js';
import { createServer } from '../server.mjs';

const verified = { connected: true, accountVerification: 'Verified', resourceTenantVerification: 'Verified' };
const disconnected = { connected: false, accountVerification: 'Unknown', resourceTenantVerification: 'Unknown' };
const domains = { items: [], truncated: false };

async function start(t) {
  let barrier;
  const config = { module: resolve('synthetic.psd1'), auth: 'browser' };
  const workers = [];
  const server = createServer({ m365: config, purview: config }, (product) => {
    const worker = {
      product, closed: false, calls: [],
      async request(operation) {
        if (this.closed) throw new Error('worker_unavailable');
        this.calls.push(operation);
        if (barrier) {
          const enter = barrier;
          barrier = undefined;
          return new Promise((release, reject) => {
            this.fail = (code) => reject(new Error(code));
            enter({ release, fail: this.fail });
          }).finally(() => { this.fail = undefined; });
        }
        if (operation === 'connect' || operation === 'status') return verified;
        if (operation === 'domains') return domains;
        throw new Error('unexpected operation');
      },
      close() {
        this.closed = true;
        this.fail?.('worker_unavailable');
      },
    };
    workers.push(worker);
    return worker;
  });
  const [local, remote] = InMemoryTransport.createLinkedPair();
  const client = new Client({ name: 'lifecycle', version: '1.0.0' });
  t.after(() => client.close());
  await server.connect(remote);
  await client.connect(local);
  const call = (name) => client.callTool({ name, arguments: {} });
  async function hold(name) {
    const started = new Promise((enter) => { barrier = enter; });
    const pending = call(name);
    const controls = await Promise.race([started, pending]);
    assert.ok(controls.fail, name + ' completed before reaching the worker');
    return { pending, ...controls };
  }
  return { client, server, workers, call, hold };
}

function assertError(result, code) {
  assert.equal(result.isError, true);
  assert.equal(JSON.parse(result.content[0].text).code, code);
}

test('listing and disconnected status start no workers for either provider', async (t) => {
  const { client, workers, call } = await start(t);
  const { tools } = await client.listTools();
  for (const product of ['m365', 'purview']) {
    assert.ok(tools.some(({ name }) => name === product + '_connect'));
    assert.deepEqual((await call(product + '_status')).structuredContent, disconnected);
  }
  for (const operation of ['directory_sync_status', 'service_health', 'message_center_summary', 'backup_service_status']) {
    assert.ok(tools.some(({ name }) => name === 'm365_' + operation));
    assert.ok(!tools.some(({ name }) => name === 'purview_' + operation));
    assertError(await call('m365_' + operation), 'not_connected');
  }
  assert.equal(workers.length, 0);
});

test('a verified Purview session cannot authorize directory sync reads', async (t) => {
  const { workers, call } = await start(t);
  assert.deepEqual((await call('purview_connect')).structuredContent, verified);
  assertError(await call('m365_directory_sync_status'), 'not_connected');
  assert.deepEqual(workers.map((worker) => worker.product), ['purview']);
  assert.deepEqual(workers[0].calls, ['connect']);
});

test('a pending read blocks only its provider and failure allows a retry', async (t) => {
  const { workers, call, hold } = await start(t);
  assert.deepEqual((await call('m365_connect')).structuredContent, verified);
  const read = await hold('m365_domains');
  assertError(await call('m365_status'), 'busy');
  assert.deepEqual((await call('purview_connect')).structuredContent, verified);
  assert.deepEqual(workers.map((worker) => worker.product), ['m365', 'purview']);
  assert.deepEqual(workers[0].calls, ['connect', 'domains']);
  read.fail('response_invalid');
  assertError(await read.pending, 'response_invalid');
  assert.deepEqual((await call('m365_domains')).structuredContent, domains);
});

test('failed reconnect preserves the active worker until a verified replacement takes over', async (t) => {
  const { workers, call, hold } = await start(t);
  assert.deepEqual((await call('purview_connect')).structuredContent, verified);
  const [original] = workers;
  const attempt = await hold('purview_connect');
  attempt.fail('connection_failed');
  assertError(await attempt.pending, 'connection_failed');
  assert.equal(workers[1].closed, true);
  assert.equal(original.closed, false);
  assert.deepEqual((await call('purview_status')).structuredContent, verified);
  assert.deepEqual(original.calls, ['connect', 'status']);

  const retry = await hold('purview_connect');
  assert.equal(original.closed, false);
  retry.release(verified);
  assert.deepEqual((await retry.pending).structuredContent, verified);
  assert.equal(original.closed, true);
  assert.deepEqual((await call('purview_status')).structuredContent, verified);
  assert.deepEqual(workers[2].calls, ['connect', 'status']);
});

test('shutdown closes both active workers and an in-flight reconnect candidate', async (t) => {
  const { server, workers, call, hold } = await start(t);
  assert.deepEqual((await call('m365_connect')).structuredContent, verified);
  assert.deepEqual((await call('purview_connect')).structuredContent, verified);
  const reconnect = await hold('m365_connect');
  const pending = assert.rejects(reconnect.pending, { code: ErrorCode.ConnectionClosed });
  assert.deepEqual(workers.map((worker) => worker.closed), [false, false, false]);
  await server.close();
  await pending;
  assert.deepEqual(workers.map((worker) => worker.closed), [true, true, true]);
});
