import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { test } from 'node:test';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { ErrorCode } from '@modelcontextprotocol/sdk/types.js';
import { createServer, toolRequestOptions } from '../server.mjs';

const verified = { connected: true, accountVerification: 'Verified', resourceTenantVerification: 'Verified' };
const disconnected = { connected: false, accountVerification: 'Unknown', resourceTenantVerification: 'Unknown' };
const domains = { items: [], truncated: false };
const tenantFlags = ['reportsPrivacyEnabled', 'unifiedStorageQuotaEligible', 'hasObjectsWithDirSyncErrors'];

async function start(t) {
  let barrier;
  const config = { module: resolve('synthetic.psd1'), auth: 'browser' };
  const workers = [];
  const server = createServer({ m365: config, purview: config }, (product) => {
    const worker = {
      product, closed: false, calls: [],
      async request(operation, args, output, timeout) {
        if (this.closed) throw new Error('worker_unavailable');
        this.calls.push(operation);
        if (barrier) {
          const enter = barrier;
          barrier = undefined;
          return new Promise((release, reject) => {
            this.fail = (code) => reject(new Error(code));
            enter({ args, output, timeout, release, fail: this.fail });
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
  const call = (name, args = {}) => client.callTool({ name, arguments: args }, undefined, toolRequestOptions);
  async function hold(name, args = {}) {
    const started = new Promise((enter) => { barrier = enter; });
    const pending = call(name, args);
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
  assert.equal(tools.filter(({ name }) => name.startsWith('m365_')).length, 12);
  for (const product of ['m365', 'purview']) {
    assert.ok(tools.some(({ name }) => name === product + '_connect'));
    assert.deepEqual((await call(product + '_status')).structuredContent, disconnected);
  }
  for (const operation of ['directory_sync_status', 'service_health', 'message_center_summary', 'backup_service_status']) {
    assert.ok(tools.some(({ name }) => name === 'm365_' + operation));
    assert.ok(!tools.some(({ name }) => name === 'purview_' + operation));
    assertError(await call('m365_' + operation), 'not_connected');
  }
  assert.ok(tools.some(({ name }) => name === 'm365_tenant_flag'));
  assert.ok(!tools.some(({ name }) => name === 'purview_tenant_flag'));
  for (const name of tenantFlags) {
    assertError(await call('m365_tenant_flag', { name }), 'not_connected');
  }
  assert.equal(workers.length, 0);
});

test('a verified Purview session cannot authorize directory sync or tenant flag reads', async (t) => {
  const { workers, call } = await start(t);
  assert.deepEqual((await call('purview_connect')).structuredContent, verified);
  assertError(await call('m365_directory_sync_status'), 'not_connected');
  assertError(await call('m365_tenant_flag', { name: 'reportsPrivacyEnabled' }), 'not_connected');
  assert.deepEqual(workers.map((worker) => worker.product), ['purview']);
  assert.deepEqual(workers[0].calls, ['connect']);
});

test('tenant flag reads validate the echoed name, preserve false and stop after disconnect', async (t) => {
  const { workers, call, hold } = await start(t);
  assert.deepEqual((await call('m365_connect')).structuredContent, verified);
  for (const name of tenantFlags) {
    const read = await hold('m365_tenant_flag', { name });
    assert.deepEqual(read.args, { name });
    const other = tenantFlags.find((flag) => flag !== name);
    assert.equal(read.output.safeParse({ name: other, value: false }).success, false);
    assert.equal(read.output.safeParse({ name, value: 'false' }).success, false);
    assert.equal(read.output.safeParse({ name, value: false, raw: true }).success, false);
    read.release(read.output.parse({ name, value: false }));
    const result = await read.pending;
    assert.deepEqual(result.structuredContent, { name, value: false });
    assert.deepEqual(JSON.parse(result.content[0].text), result.structuredContent);
  }
  assert.deepEqual((await call('m365_disconnect')).structuredContent, disconnected);
  assertError(await call('m365_tenant_flag', { name: 'reportsPrivacyEnabled' }), 'not_connected');
  assert.equal(workers.length, 1);
  assert.equal(workers[0].closed, true);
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

test('a failed initial M365 connection is discarded before retry', async (t) => {
  const { workers, call, hold } = await start(t);
  for (const code of ['connection_failed', 'identity_unverified']) {
    const attempt = await hold('m365_connect');
    attempt.fail(code);
    assertError(await attempt.pending, code);
    assert.equal(workers.at(-1).closed, true);
    assert.deepEqual((await call('m365_status')).structuredContent, disconnected);
  }
  assert.deepEqual((await call('m365_connect')).structuredContent, verified);
  assert.equal(workers.length, 3);
  assert.deepEqual((await call('m365_domains')).structuredContent, domains);
  assert.deepEqual(workers[2].calls, ['connect', 'domains']);
});

test('timed-out reconnect preserves the active worker until a verified replacement takes over', async (t) => {
  const { workers, call, hold } = await start(t);
  assert.deepEqual((await call('purview_connect')).structuredContent, verified);
  const [original] = workers;
  const attempt = await hold('purview_connect');
  assert.equal(attempt.timeout, 150_000);
  assert.equal(toolRequestOptions.timeout, attempt.timeout + 15_000);
  attempt.fail('timeout');
  assertError(await attempt.pending, 'timeout');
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
