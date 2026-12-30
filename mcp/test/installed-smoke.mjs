import { isDeepStrictEqual } from 'node:util';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { toolRequestOptions } from '../server.mjs';

const scratch = mkdtempSync(join(realpathSync(tmpdir()), 'msci-installed-'));
const checkout = join(scratch, 'checkout with spaces');
const mcp = join(checkout, 'mcp');
const disconnected = { connected: false, accountVerification: 'Unknown', resourceTenantVerification: 'Unknown' };

function installFixture(withBridge) {
  const module = join(checkout, 'M365Internals');
  const bridge = 'internal/functions/M365McpBridge.ps1';
  // Keep the fixture two directories below the checkout so its relative bridge import works.
  mkdirSync(join(module, 'test'), { recursive: true });
  mkdirSync(join(module, 'internal/functions'), { recursive: true });
  copyFileSync(new URL('./portal-fixture.psm1', import.meta.url), join(module, 'test/portal-fixture.psm1'));
  if (withBridge) {
    copyFileSync(new URL('../../M365Internals/' + bridge, import.meta.url), join(module, bridge));
  } else {
    // The fixture dot-sources this file. An empty script leaves both private entries absent.
    writeFileSync(join(module, bridge), '');
  }
  writeFileSync(join(module, 'M365Internals.psd1'),
    "@{ ModuleVersion = '1.0.0'; RootModule = 'test/portal-fixture.psm1' }\n");
}

async function smoke(withBridge) {
  const cwd = join(scratch, withBridge ? 'client' : 'legacy client');
  mkdirSync(cwd);
  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [join(mcp, 'server.mjs')],
    cwd,
    env: {
      HOME: cwd, USERPROFILE: cwd, TMPDIR: scratch, TEMP: scratch, TMP: scratch,
      POWERSHELL_TELEMETRY_OPTOUT: '1', POWERSHELL_UPDATECHECK: 'Off',
      MSCI_PWSH: process.env.MSCI_PWSH || 'pwsh',
    },
    stderr: 'pipe',
  });
  let stderr = '';
  transport.stderr.on('data', (chunk) => { stderr += chunk; });
  const client = new Client({ name: 'installed-smoke', version: '1.0.0' });
  const errors = [];
  client.onerror = (error) => errors.push(error);
  async function check(name, expected, args = {}) {
    const result = await client.callTool({ name, arguments: args }, undefined, toolRequestOptions);
    assert.doesNotMatch(JSON.stringify(result), /fixture-secret|canary/);
    assert.ok(!result.isError, name);
    assert.deepEqual(result.structuredContent, expected, name);
    assert.deepEqual(result.content, [{ type: 'text', text: JSON.stringify(result.structuredContent) }], name);
  }

  try {
    await client.connect(transport);
    const { tools } = await client.listTools();
    assert.deepEqual(tools.map(({ name }) => name).sort(), [
      'm365_backup_service_status', 'm365_connect', 'm365_current_user', 'm365_directory_count',
      'm365_directory_sync_status', 'm365_disconnect', 'm365_domains', 'm365_enhanced_restore_status',
      'm365_message_center_summary', 'm365_service_health', 'm365_status', 'm365_tenant_flag',
    ]);
    await check('m365_status', disconnected);

    installFixture(withBridge);
    const verified = { connected: true, accountVerification: 'Verified', resourceTenantVerification: 'Verified' };
    await check('m365_connect', verified);
    await check('m365_domains', { items: [{ name: 'example.test' }], truncated: false });
    await check('m365_domains', { items: [], truncated: false });
    await check('m365_domains', { items: [{ name: 'alternate.test' }, { name: 'fallback.test' }], truncated: false });
    await check('m365_directory_sync_status', {
      isDirSyncEnabled: true,
      isSyncNormal: false,
      isPasswordSyncEnabled: true,
      isPasswordSyncNormal: false,
      isDirSyncObjectErrors: true,
    });
    for (const [name, value] of [
      ['reportsPrivacyEnabled', true],
      ['unifiedStorageQuotaEligible', false],
      ['hasObjectsWithDirSyncErrors', false],
    ]) {
      await check('m365_tenant_flag', { name, value }, { name });
    }
    await check('m365_service_health', { statusText: 'Service healthy', serviceCount: 31 });
    await check('m365_message_center_summary', { unreadMessageCount: 4294967296 });
    await check('m365_backup_service_status', { status: 'disabled', disableReason: 'Policy' });
    // The device fixture returns zero, then invalid data, then replaces the session.
    const args = { resource: 'devices' };
    await check('m365_directory_count', { ...args, count: 0 }, args);
    for (const [code, message] of [
      ['response_invalid', 'The portal response did not match the expected shape.'],
      ['identity_unverified', 'The active account and tenant could not both be verified. Reconnect and try again.'],
    ]) {
      const result = await client.callTool({ name: 'm365_directory_count', arguments: args }, undefined, toolRequestOptions);
      assert.equal(result.isError, true);
      assert.ok(result.structuredContent === undefined, code);
      const expected = [{ type: 'text', text: JSON.stringify({ code, message }) }];
      assert.ok(isDeepStrictEqual(result.content, expected), code);
    }
    await check('m365_status', disconnected);
    await check('m365_connect', verified);
    await check('m365_disconnect', disconnected);
    await check('m365_status', disconnected);
  } finally {
    await client.close();
    assert.deepEqual(errors, []);
    assert.equal(stderr, '');
  }
}

try {
  mkdirSync(mcp, { recursive: true });
  for (const file of ['package.json', 'package-lock.json', 'server.mjs', 'worker.ps1']) {
    copyFileSync(new URL('../' + file, import.meta.url), join(mcp, file));
  }
  execFileSync(process.execPath, [
    process.env.npm_execpath, 'ci', '--omit=dev', '--ignore-scripts', '--offline', '--no-audit', '--no-fund',
  ], { cwd: mcp, stdio: 'inherit' });
  await smoke(true);
  rmSync(join(checkout, 'M365Internals'), { recursive: true, maxRetries: 3 });
  await smoke(false);
} finally {
  rmSync(scratch, { recursive: true, force: true, maxRetries: 3 });
}
console.log('Installed M365 stdio smoke passed.');
