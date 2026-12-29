import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { setTimeout as delay } from 'node:timers/promises';
import { mkdtemp, readFile, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { Worker, toolRequestOptions } from '../server.mjs';
import { z } from 'zod';

const fixture = fileURLToPath(new URL('./portal-fixture.psm1', import.meta.url));
const server = fileURLToPath(new URL('../server.mjs', import.meta.url));
const pwsh = process.env.MSCI_PWSH || 'pwsh';
const clientEnv = {
  ...Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith('MSCI_'))),
  MSCI_PWSH: pwsh,
};

async function start(t, env = {}) {
  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [server],
    env: { ...clientEnv, ...env },
    stderr: 'pipe',
  });
  let stderr = '';
  transport.stderr?.on('data', (chunk) => { stderr += chunk.toString(); });
  const client = new Client({ name: 'integration-fixture', version: '1.0.0' });
  t.after(async () => {
    await client.close();
    assert.doesNotMatch(stderr, /fixture.secret|fixture.*canary/);
  });
  await client.connect(transport);
  return client;
}

const call = (client, name, args = {}) => client.callTool({ name, arguments: args }, undefined, toolRequestOptions);
const verified = { connected: true, accountVerification: 'Verified', resourceTenantVerification: 'Verified' };
const summaryReads = ['directory_sync_status', 'service_health', 'message_center_summary', 'backup_service_status'];

test('lists schemas without importing modules or starting sign-in', async (t) => {
  const client = await start(t, { MSCI_M365_MODULE: '/unavailable/module.psd1' });
  const { tools } = await client.listTools();
  assert.equal(tools.length, 12);
  assert.ok(tools.every(({ name }) => name.startsWith('m365_')));
  const directory = tools.find(({ name }) => name === 'm365_directory_count');
  const flag = tools.find(({ name }) => name === 'm365_tenant_flag');
  const restore = tools.find(({ name }) => name === 'm365_enhanced_restore_status');
  const summaries = summaryReads.map((operation) => tools.find(({ name }) => name === 'm365_' + operation));
  for (const tool of [directory, flag, restore, ...summaries]) {
    assert.equal(tool.annotations.readOnlyHint, true);
    assert.equal(tool.inputSchema.additionalProperties, false);
    assert.equal(tool.outputSchema.additionalProperties, false);
  }
  assert.deepEqual(directory.inputSchema.required, ['resource']);
  assert.deepEqual(directory.inputSchema.properties.resource.enum, ['users', 'devices', 'unlicensedUsers']);
  assert.deepEqual(directory.outputSchema.required, ['resource', 'count']);
  assert.equal(directory.outputSchema.properties.count.type, 'integer');
  assert.equal(directory.outputSchema.properties.count.minimum, 0);
  assert.equal(directory.outputSchema.properties.count.maximum, Number.MAX_SAFE_INTEGER);
  const flagName = { type: 'string', enum: ['reportsPrivacyEnabled', 'unifiedStorageQuotaEligible', 'hasObjectsWithDirSyncErrors'] };
  assert.deepEqual(flag.inputSchema.required, ['name']);
  assert.deepEqual(flag.inputSchema.properties, { name: flagName });
  assert.deepEqual(flag.outputSchema.required, ['name', 'value']);
  assert.deepEqual(flag.outputSchema.properties, { name: flagName, value: { type: 'boolean' } });
  assert.deepEqual(restore.inputSchema.properties, {});
  assert.deepEqual(restore.outputSchema.required, ['siteOffboardingCount', 'driveOffboardingCount', 'mailboxOffboardingCount']);
  const safeCount = { type: 'integer', minimum: 0, maximum: Number.MAX_SAFE_INTEGER };
  const noControls = { type: 'string', pattern: '^[^\\u0000-\\u001f\\u007f-\\u009f]*$' };
  const statusText = (maxLength) => ({
    type: 'string', maxLength, allOf: [noControls, { type: 'string', pattern: '\\S' }],
  });
  const shapes = [
    {
      isDirSyncEnabled: { type: 'boolean' },
      isSyncNormal: { type: 'boolean' },
      isPasswordSyncEnabled: { type: 'boolean' },
      isPasswordSyncNormal: { type: 'boolean' },
      isDirSyncObjectErrors: { type: 'boolean' },
    },
    { statusText: statusText(500), serviceCount: safeCount },
    { unreadMessageCount: safeCount },
    { status: statusText(100), disableReason: { anyOf: [{ ...noControls, maxLength: 200 }, { type: 'null' }] } },
  ];
  for (const [index, tool] of summaries.entries()) {
    assert.deepEqual(tool.inputSchema.properties, {});
    assert.deepEqual(tool.outputSchema.properties, shapes[index]);
    assert.deepEqual(tool.outputSchema.required, Object.keys(shapes[index]));
  }
  assert.deepEqual((await call(client, 'm365_status')).structuredContent, {
    connected: false, accountVerification: 'Unknown', resourceTenantVerification: 'Unknown',
  });
  const disconnected = await call(client, 'm365_domains');
  assert.equal(disconnected.isError, true);
  assert.deepEqual(JSON.parse(disconnected.content[0].text), {
    code: 'not_connected',
    message: 'Call m365_connect before reading tenant data, then retry the read.',
  });
});

test('domains preserve empty lists and alternate names, and reject unusable rows', async (t) => {
  const client = await start(t, { MSCI_M365_MODULE: fixture, MSCI_M365_AUTH: 'browser' });
  assert.deepEqual((await call(client, 'm365_connect')).structuredContent, verified);
  const read = (args) => call(client, 'm365_domains', args);
  assert.deepEqual((await read()).structuredContent, { items: [{ name: 'example.test' }], truncated: false });
  assert.deepEqual((await read()).structuredContent, { items: [], truncated: false });
  assert.deepEqual((await read()).structuredContent, {
    items: [{ name: 'alternate.test' }, { name: 'fallback.test' }], truncated: false,
  });
  await rejectsMalformed(() => read({ limit: 1 }), [
    'missing name beyond limit', 'null row', 'nested row', 'control character', 'overlong name', 'numeric name', 'format character',
  ]);
  assert.deepEqual((await read({ limit: 1 })).structuredContent, { items: [{ name: 'one.test' }], truncated: true });
  assert.deepEqual((await read()).structuredContent, { items: [], truncated: false });
});

async function checkCounts(client) {
  for (const [resource, count] of [['users', 4294967296], ['devices', 0], ['unlicensedUsers', 5], ['unlicensedUsers', 0]]) {
    const result = await call(client, 'm365_directory_count', { resource });
    assert.deepEqual(result.structuredContent, { resource, count });
    assert.deepEqual(JSON.parse(result.content[0].text), { resource, count });
  }
  const restore = await call(client, 'm365_enhanced_restore_status');
  const expected = { siteOffboardingCount: 0, driveOffboardingCount: null, mailboxOffboardingCount: 7 };
  assert.deepEqual(restore.structuredContent, expected);
  assert.deepEqual(JSON.parse(restore.content[0].text), expected);
}

for (const mode of ['browser', 'sso']) {
  test(`connects with the unified M365 ${mode} selector`, async (t) => {
    const client = await start(t, { MSCI_M365_MODULE: fixture, MSCI_M365_AUTH: mode });
    assert.deepEqual((await call(client, 'm365_connect')).structuredContent, verified);
    await checkCounts(client);
  });
}

const invalidReads = [
  ['directory_count', {}],
  ['directory_count', { Resource: 'users' }],
  ['directory_count', { resource: 'Users' }],
  ['directory_count', { resource: 'unlicensedusers' }],
  ['directory_count', { resource: 'groups' }],
  ['directory_count', { resource: ['users'] }],
  ['directory_count', { resource: 'users', raw: true }],
  ['tenant_flag', {}],
  ['tenant_flag', { Name: 'reportsPrivacyEnabled' }],
  ['tenant_flag', { name: 'ReportsPrivacyEnabled' }],
  ['tenant_flag', { name: 'unifiedStorageQuotaEligibility' }],
  ['tenant_flag', { name: 'directorySyncManagement' }],
  ['tenant_flag', { name: 'hasObjectsWithDirSyncErrors\u0000' }],
  ['tenant_flag', { name: ['reportsPrivacyEnabled'] }],
  ['tenant_flag', { name: null }],
  ['tenant_flag', { name: 'reportsPrivacyEnabled', raw: true }],
  ['tenant_flag', { name: 'unifiedStorageQuotaEligible', keys: [] }],
  ['enhanced_restore_status', { raw: true }],
  ...summaryReads.flatMap((operation) => [
    [operation, { raw: true }],
    [operation, { name: 'CurrentUser' }],
    [operation, { top: 1 }],
    [operation, { keys: [] }],
  ]),
];

test('M365 reads reject invalid arguments independently in PowerShell', async (t) => {
  const worker = new Worker('m365', { pwsh, module: fixture, auth: 'browser' });
  t.after(() => worker.close());
  const request = (operation, args) => worker.request(operation, args, z.unknown(), 5000);
  assert.deepEqual(await request('connect', {}), verified);
  for (const [operation, args] of invalidReads) {
    await assert.rejects(request(operation, args), /^Error: invalid_request$/);
  }
});

test('Purview worker rejects M365 summaries and tenant flags even with a shared fixture', async (t) => {
  const worker = new Worker('purview', { pwsh, module: fixture, auth: 'browser' });
  t.after(() => worker.close());
  const request = (operation, args = {}) => worker.request(operation, args, z.unknown(), 5000);
  assert.deepEqual(await request('connect'), verified);
  await assert.rejects(request('tenant_flag', { name: 'reportsPrivacyEnabled' }), /^Error: invalid_request$/);
  for (const operation of summaryReads) {
    await assert.rejects(request(operation), /^Error: invalid_request$/);
  }
});

async function rejectsMalformed(read, cases) {
  for (const reason of cases) {
    const result = await read();
    assert.equal(result.isError, true, reason);
    assert.equal(result.structuredContent, undefined, reason);
    assert.deepEqual(result.content, [{ type: 'text', text: JSON.stringify({
      code: 'response_invalid', message: 'The portal response did not match the expected shape.',
    }) }], reason);
    assert.doesNotMatch(JSON.stringify(result), /fixture.secret|canary/);
  }
}

async function checkSummary(read, expected) {
  const result = await read();
  assert.ok(!result.isError);
  assert.deepEqual(result.structuredContent, expected);
  assert.deepEqual(result.content, [{ type: 'text', text: JSON.stringify(result.structuredContent) }]);
  assert.doesNotMatch(JSON.stringify(result), /fixture.secret|canary/);
}

test('M365 tenant flags return only the requested Boolean and withhold results on drift over stdio', async (t) => {
  const client = await start(t, { MSCI_M365_MODULE: fixture });
  const flag = (name) => call(client, 'm365_tenant_flag', { name });
  const privacy = () => flag('reportsPrivacyEnabled');
  assert.equal(JSON.parse((await privacy()).content[0].text).code, 'not_connected');
  assert.deepEqual((await call(client, 'm365_connect')).structuredContent, verified);

  for (const [name, first] of [['reportsPrivacyEnabled', true], ['hasObjectsWithDirSyncErrors', false]]) {
    const read = () => flag(name);
    await checkSummary(read, { name, value: first });
    await checkSummary(read, { name, value: !first });
    await rejectsMalformed(read, ['null', 'string', 'number', 'singleton array', 'multiple results', 'object']);
    const failure = await read();
    assert.equal(failure.isError, true);
    assert.equal(failure.structuredContent, undefined);
    assert.equal(JSON.parse(failure.content[0].text).code, 'request_failed');
    assert.doesNotMatch(JSON.stringify(failure), /fixture.secret|canary/);
  }

  const name = 'unifiedStorageQuotaEligible';
  const quota = () => flag(name);
  await checkSummary(quota, { name, value: false });
  await checkSummary(quota, { name, value: true });
  await rejectsMalformed(quota, [
    'null envelope', 'scalar envelope', 'singleton array envelope', 'multiple results', 'missing isEligible',
    'wrong case', 'null flag', 'string flag', 'numeric flag', 'singleton array flag', 'object flag',
  ]);
  const drift = await privacy();
  assert.equal(drift.isError, true);
  assert.equal(drift.structuredContent, undefined);
  assert.equal(JSON.parse(drift.content[0].text).code, 'identity_unverified');
  assert.doesNotMatch(JSON.stringify(drift), /fixture.secret|canary|reportsPrivacyEnabled/);
  assert.equal((await call(client, 'm365_status')).structuredContent.connected, false);
  assert.equal(JSON.parse((await quota()).content[0].text).code, 'not_connected');
});

test('M365 directory sync exposes only Boolean flags and withholds results on drift over stdio', async (t) => {
  const client = await start(t, { MSCI_M365_MODULE: fixture });
  const sync = () => call(client, 'm365_directory_sync_status');
  assert.equal(JSON.parse((await sync()).content[0].text).code, 'not_connected');
  assert.deepEqual((await call(client, 'm365_connect')).structuredContent, verified);
  await checkSummary(sync, {
    isDirSyncEnabled: true, isSyncNormal: false, isPasswordSyncEnabled: true,
    isPasswordSyncNormal: false, isDirSyncObjectErrors: true,
  });
  await checkSummary(sync, {
    isDirSyncEnabled: false, isSyncNormal: false, isPasswordSyncEnabled: false,
    isPasswordSyncNormal: false, isDirSyncObjectErrors: false,
  });
  await rejectsMalformed(sync, [
    'null envelope', 'singleton array envelope', 'multiple results', 'missing flag', 'wrong case',
    'null flag', 'string flag', 'numeric flag', 'singleton array flag', 'multiple flag values', 'object flag',
  ]);
  const failure = await sync();
  assert.equal(failure.isError, true);
  assert.equal(failure.structuredContent, undefined);
  assert.equal(JSON.parse(failure.content[0].text).code, 'request_failed');
  assert.doesNotMatch(JSON.stringify(failure), /fixture.secret|canary/);
  const drift = await sync();
  assert.equal(drift.isError, true);
  assert.equal(drift.structuredContent, undefined);
  assert.equal(JSON.parse(drift.content[0].text).code, 'identity_unverified');
  assert.doesNotMatch(JSON.stringify(drift), /fixture.secret|canary|isDirSyncEnabled/);
  assert.equal((await call(client, 'm365_status')).structuredContent.connected, false);
  assert.equal(JSON.parse((await sync()).content[0].text).code, 'not_connected');
});

test('M365 summaries expose only validated fields over stdio', async (t) => {
  const client = await start(t, { MSCI_M365_MODULE: fixture });
  assert.deepEqual((await call(client, 'm365_connect')).structuredContent, verified);
  const health = () => call(client, 'm365_service_health');
  const messages = () => call(client, 'm365_message_center_summary');
  const backup = () => call(client, 'm365_backup_service_status');

  await checkSummary(health, { statusText: 'Service healthy', serviceCount: 31 });
  await checkSummary(health, { statusText: 'x'.repeat(500), serviceCount: 0 });
  await checkSummary(health, { statusText: 'Service healthy', serviceCount: 1 });
  await rejectsMalformed(health, [
    'null envelope', 'array envelope', 'missing text', 'null text', 'blank text', 'long text', 'array text',
    'numeric text', 'missing services', 'null services', 'object services', 'string services',
    'embedded newline', 'C1 control in text', 'BOM-only text',
  ]);
  await checkSummary(health, { statusText: '正常 👩‍💻', serviceCount: 31 });

  for (const unreadMessageCount of [4294967296, 0, Number.MAX_SAFE_INTEGER]) {
    await checkSummary(messages, { unreadMessageCount });
  }
  await rejectsMalformed(messages, [
    'null envelope', 'array envelope', 'missing count', 'null count', 'negative Int64', 'unsafe integer',
    'negative Int32', 'double', 'string', 'boolean', 'singleton array',
  ]);
  const failure = await messages();
  assert.equal(failure.isError, true);
  assert.equal(failure.structuredContent, undefined);
  assert.deepEqual(JSON.parse(failure.content[0].text), {
    code: 'request_failed', message: 'The portal operation could not be completed.',
  });
  assert.doesNotMatch(JSON.stringify(failure), /fixture.secret|canary/);

  await checkSummary(backup, { status: 'disabled', disableReason: 'Policy' });
  await checkSummary(backup, { status: 'enabled', disableReason: null });
  await checkSummary(backup, { status: 'x'.repeat(100), disableReason: 'y'.repeat(200) });
  await checkSummary(backup, { status: 'disabled', disableReason: '' });
  await rejectsMalformed(backup, [
    'null wrapper', 'array wrapper', 'missing serviceStatus', 'null serviceStatus', 'array serviceStatus',
    'missing status', 'null status', 'blank status', 'long status', 'array status', 'boolean status',
    'missing reason', 'long reason', 'array reason', 'numeric reason', 'object reason',
    'missing RawData', 'null RawData', 'array RawData',
    'NUL in status', 'C1 control in status', 'tab in reason', 'DEL in reason', 'C1 control in reason',
  ]);
  await checkSummary(backup, { status: 'Désactivé', disableReason: '策略 🔒' });
  const drift = await backup();
  assert.equal(JSON.parse(drift.content[0].text).code, 'identity_unverified');
  assert.equal(drift.structuredContent, undefined);
  assert.equal((await call(client, 'm365_status')).structuredContent.connected, false);
});

test('M365 count reads reject malformed results and withhold data on session drift over stdio', async (t) => {
  const client = await start(t, { MSCI_M365_MODULE: fixture });
  const users = () => call(client, 'm365_directory_count', { resource: 'users' });
  const restore = () => call(client, 'm365_enhanced_restore_status');
  for (const result of [await users(), await restore()]) {
    assert.equal(JSON.parse(result.content[0].text).code, 'not_connected');
  }
  assert.deepEqual((await call(client, 'm365_connect')).structuredContent, verified);
  for (const [operation, args] of invalidReads) {
    assert.equal((await call(client, 'm365_' + operation, args)).isError, true);
  }
  await checkCounts(client);
  assert.deepEqual((await users()).structuredContent, { resource: 'users', count: Number.MAX_SAFE_INTEGER });
  assert.deepEqual((await restore()).structuredContent, {
    siteOffboardingCount: null, driveOffboardingCount: null, mailboxOffboardingCount: null,
  });
  assert.deepEqual((await restore()).structuredContent, {
    siteOffboardingCount: 0, driveOffboardingCount: 2147483647, mailboxOffboardingCount: 7,
  });
  await rejectsMalformed(users, [
    'null report', 'missing raw', 'missing value', 'object with Value', 'singleton array', 'decimal text',
    'inconsistent value', 'negative', 'boolean', 'fraction', 'unsafe integer', 'string value', 'Int64 overflow',
  ]);
  await rejectsMalformed(() => call(client, 'm365_directory_count', { resource: 'devices' }), ['negative device count']);
  const unlicensed = () => call(client, 'm365_directory_count', { resource: 'unlicensedUsers' });
  for (const type of ['Int64', 'Int32']) {
    const result = await unlicensed();
    assert.equal(result.isError, true, type);
    assert.equal(Object.hasOwn(result, 'structuredContent'), false, type);
    assert.equal(result.content.length, 1, type);
    assert.equal(result.content[0].type, 'text', type);
    assert.deepEqual(JSON.parse(result.content[0].text), {
      code: 'count_unavailable',
      message: 'The Microsoft 365 admin center did not provide an unlicensed user count.',
    }, type);
  }
  await rejectsMalformed(unlicensed, [
    'singleton array', 'other negative', 'only value is -1', 'only raw is -1',
    'string value', 'string raw', 'floating-point value', 'floating-point raw', 'array raw', 'missing raw',
  ]);
  const providerError = await unlicensed();
  assert.equal(JSON.parse(providerError.content[0].text).code, 'request_failed', 'provider exception text');
  assert.deepEqual((await unlicensed()).structuredContent, { resource: 'unlicensedUsers', count: 0 });
  await rejectsMalformed(restore, [
    'null summary', 'missing count', 'array summary', 'negative', 'boolean', 'fraction',
    'string', 'singleton array', 'object', 'Int32 overflow',
  ]);
  const drift = await call(client, 'm365_directory_count', { resource: 'devices' });
  assert.equal(JSON.parse(drift.content[0].text).code, 'identity_unverified');
  assert.equal(drift.structuredContent, undefined);
  assert.equal((await call(client, 'm365_status')).structuredContent.connected, false);
});

test('isolates services, opaque cursors, failed reconnects and session drift over stdio', async (t) => {
  const temp = await mkdtemp(join(tmpdir(), 'msci-mcp-test-'));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const fail = join(temp, 'fail-next');
  const client = await start(t, {
    MSCI_M365_MODULE: fixture, MSCI_M365_AUTH: 'passkey', MSCI_M365_PASSKEY: join(temp, 'unused'),
    MSCI_PURVIEW_MODULE: fixture, MSCI_PURVIEW_PROFILE: fail,
  });
  const { tools } = await client.listTools();
  assert.equal(tools.length, 18);
  assert.ok(!tools.some(({ name }) => name === 'purview_tenant_flag'));
  assert.ok(tools.find(({ name }) => name === 'purview_audit_history').inputSchema.properties.cursor);
  assert.equal((await call(client, 'm365_connect', { key: 'client-supplied' })).isError, true);
  assert.deepEqual((await call(client, 'm365_connect')).structuredContent, verified);
  assert.deepEqual((await call(client, 'purview_connect')).structuredContent, verified);
  assert.equal((await call(client, 'purview_device_health')).structuredContent.last30Days, 5);
  await checkCounts(client);
  const user = (await call(client, 'm365_current_user')).structuredContent;
  assert.equal(user.principalName, 'admin@example.test');
  assert.equal(user.displayName, 'A𠮷B ' + 'x'.repeat(194));
  assert.equal((await call(client, 'm365_domains')).structuredContent.items[0].name, 'example.test');
  assert.deepEqual((await call(client, 'm365_domains')).structuredContent.items, []);

  const first = (await call(client, 'purview_audit_history', { limit: 1 })).structuredContent;
  assert.equal(first.items[0].id, 'first');
  assert.match(first.nextCursor, /^[a-f0-9]{32}$/);
  assert.doesNotMatch(JSON.stringify(first), /fixture.secret/);
  await writeFile(fail, '');
  const failed = await call(client, 'purview_connect');
  assert.equal(failed.isError, true);
  assert.doesNotMatch(JSON.stringify(failed), /canary/);
  assert.deepEqual((await call(client, 'purview_status')).structuredContent, verified);
  assert.equal((await call(client, 'purview_audit_history', { cursor: first.nextCursor, limit: 1 })).isError, true);
  const continuation = { cursor: first.nextCursor };
  for (const malformed of [
    'missing token', 'null response', 'non-boolean page flag', 'missing records',
    'oversized page', 'non-object record', 'contradictory page count', 'provider rejects response',
  ]) {
    const incomplete = await call(client, 'purview_audit_history', continuation);
    assert.equal(incomplete.isError, true, malformed);
    assert.deepEqual(JSON.parse(incomplete.content[0].text), {
      code: 'response_invalid',
      message: 'The audit page was incomplete. Retry the same cursor while the connection remains active.',
    }, malformed);
  }
  const retry = await call(client, 'purview_audit_history', continuation);
  assert.ok(!retry.isError, JSON.stringify(retry.content));
  const next = retry.structuredContent;
  assert.equal(next.items[0].id, 'second');
  assert.equal(next.nextCursor, null);
  const expired = await call(client, 'purview_audit_history', continuation);
  assert.equal(expired.isError, true);
  assert.equal(JSON.parse(expired.content[0].text).code, 'cursor_expired');

  const pending = (await call(client, 'purview_audit_history', { limit: 1 })).structuredContent;
  await rm(fail);
  assert.deepEqual((await call(client, 'purview_connect')).structuredContent, verified);
  assert.equal((await call(client, 'purview_audit_history', { cursor: pending.nextCursor })).isError, true);
  assert.equal((await call(client, 'purview_ediscovery_cases', { caseId: 'drift' })).isError, true);
  assert.equal((await call(client, 'purview_status')).structuredContent.connected, false);
  assert.deepEqual((await call(client, 'm365_status')).structuredContent, verified);
  assert.equal((await call(client, 'm365_disconnect')).structuredContent.connected, false);
  assert.equal((await call(client, 'm365_current_user')).isError, true);
});

test('worker rejects extra result fields and abandons a cancelled exchange', async (t) => {
  const temp = await mkdtemp(join(tmpdir(), 'msci-worker-test-'));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const script = join(temp, 'fake.ps1');
  await writeFile(script, [
    '$request = ConvertFrom-Json ([Console]::ReadLine())',
    "if ($request.operation -eq 'slow') { Start-Sleep -Seconds 30 }",
    "[Console]::WriteLine((@{id=$request.id;ok=$true;data=@{allowed='yes';Token='secret-fixture'}} | ConvertTo-Json -Compress))",
  ].join('\n'));
  const cfg = { pwsh, module: fixture, auth: 'browser' };
  const schema = z.object({ allowed: z.string() }).strict();
  const malformed = new Worker('m365', cfg, script);
  t.after(() => malformed.close());
  await assert.rejects(malformed.request('read', {}, schema, 5000), /^Error: response_invalid$/);
  assert.equal(malformed.closed, true);

  const slow = new Worker('m365', cfg, script);
  t.after(() => slow.close());
  const controller = new AbortController();
  const request = slow.request('slow', {}, schema, 5000, controller.signal);
  controller.abort();
  await assert.rejects(request, /^Error: cancelled$/);
  await assert.rejects(slow.request('read', {}, schema, 5000), /^Error: worker_unavailable$/);

  const timed = new Worker('m365', cfg, script);
  t.after(() => timed.close());
  await assert.rejects(timed.request('slow', {}, schema, 50), /^Error: timeout$/);
  assert.equal(timed.closed, true);
});

test('stdin EOF releases a connected stdio server', { timeout: 10000 }, async (t) => {
  const child = spawn(process.execPath, [server], {
    env: { ...clientEnv, MSCI_M365_MODULE: fixture, MSCI_M365_AUTH: 'passkey', MSCI_M365_PASSKEY: fixture },
    stdio: ['pipe', 'pipe', 'ignore'],
  });
  t.after(() => child.kill());
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  const send = (message) => child.stdin.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\n');
  send({ id: 1, method: 'initialize', params: { protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name: 'eof-test', version: '1' } } });
  assert.equal(JSON.parse((await lines.next()).value).id, 1);
  send({ method: 'notifications/initialized' });
  send({ id: 2, method: 'tools/call', params: { name: 'm365_connect', arguments: {} } });
  const reply = JSON.parse((await lines.next()).value);
  assert.equal(reply.id, 2);
  assert.deepEqual(reply.result.structuredContent, verified);
  const exited = once(child, 'exit');
  child.stdin.end();
  const [code] = await exited;
  assert.equal(code, 0);
});

test('worker cancellation terminates a spawned process in its group', { skip: process.platform !== 'linux', timeout: 10000 }, async (t) => {
  const temp = await mkdtemp(join(tmpdir(), 'msci-group-test-'));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const marker = join(temp, 'pid');
  const script = join(temp, 'descendant.ps1');
  await writeFile(script, [
    '$null = [Console]::ReadLine()',
    "$child = Start-Process -FilePath '/bin/sleep' -ArgumentList '60' -PassThru",
    "[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'pid'), [string]$child.Id)",
    'Start-Sleep -Seconds 60',
  ].join('\n'));
  const worker = new Worker('m365', { pwsh, module: fixture, auth: 'browser' }, script);
  t.after(() => worker.close());
  const controller = new AbortController();
  const result = worker.request('slow', {}, z.object({}), 8000, controller.signal);
  const rejection = assert.rejects(result, /^Error: cancelled$/);
  let pid;
  for (let i = 0; i < 50 && !pid; i++) {
    try { pid = Number(await readFile(marker, 'utf8')); }
    catch { await delay(50); }
  }
  assert.ok(pid);
  controller.abort();
  await rejection;
  for (let i = 0; i < 50; i++) {
    let state;
    try { state = (await readFile('/proc/' + pid + '/stat', 'utf8')).split(') ')[1][0]; }
    catch (error) {
      // A process can exit after its procfs file was opened but before it is read.
      if (error.code === 'ENOENT' || error.code === 'ESRCH') return;
      throw error;
    }
    if (state === 'Z') return;
    await delay(50);
  }
  assert.fail('worker descendant remained running');
});
