import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { toolRequestOptions } from '../server.mjs';
import { z } from 'zod';

const wantM365 = Boolean(process.env.MSCI_M365_AUTH && process.env.MSCI_M365_AUTH !== 'off');
const wantPurview = Boolean(process.env.MSCI_PURVIEW_MODULE);
if (!wantM365 && !wantPurview) {
  console.error('Configure at least one lab provider before running the live smoke test.');
  process.exit(1);
}
const env = { ...process.env };
if (!wantM365) env.MSCI_M365_AUTH = 'off';
const client = new Client({ name: 'mscloudinternals-live-smoke', version: '1.0.0' });
const transport = new StdioClientTransport({
  command: process.execPath,
  args: [fileURLToPath(new URL('../server.mjs', import.meta.url))],
  env,
  stderr: 'ignore',
});
let phase = 'initialize';

class ToolError extends Error {}

const safeCodes = new Set([
  'busy', 'cancelled', 'configuration_error', 'connection_failed', 'count_unavailable',
  'cursor_expired', 'identity_unverified', 'invalid_request', 'not_connected', 'request_failed',
  'response_invalid', 'timeout', 'worker_unavailable',
]);

async function call(name, args = {}) {
  phase = name;
  if (name === 'm365_directory_count') phase += '.' + args.resource;
  if (name === 'm365_tenant_flag') phase += '.' + args.name;
  const started = performance.now();
  let result;
  try {
    result = await client.callTool({ name, arguments: args }, undefined, toolRequestOptions);
  } finally {
    if (process.env.MSCI_LIVE_TIMINGS === '1') {
      console.error(JSON.stringify({ phase, elapsedMs: Math.round(performance.now() - started) }));
    }
  }
  if (result.isError) {
    const code = (() => {
      try {
        const value = JSON.parse(result.content[0]?.text ?? '{}').code;
        return safeCodes.has(value) ? value : 'tool_error';
      } catch { return 'tool_error'; }
    })();
    throw new ToolError(code);
  }
  return result.structuredContent;
}

function reportFailure(error) {
  const code = error instanceof ToolError ? error.message : 'smoke_failed';
  console.error(JSON.stringify({ phase, code }));
  process.exitCode = 1;
}

async function directoryCount(resource) {
  try {
    const result = await call('m365_directory_count', { resource });
    assert.equal(result.resource, resource);
    assert.ok(Number.isSafeInteger(result.count) && result.count >= 0);
    return result.count;
  } catch (error) {
    if (resource === 'unlicensedUsers' && error instanceof ToolError && error.message === 'count_unavailable') {
      return 'unavailable';
    }
    throw error;
  }
}

async function directorySyncStatusCheck() {
  const result = await call('m365_directory_sync_status');
  z.strictObject({
    isDirSyncEnabled: z.boolean(),
    isSyncNormal: z.boolean(),
    isPasswordSyncEnabled: z.boolean(),
    isPasswordSyncNormal: z.boolean(),
    isDirSyncObjectErrors: z.boolean(),
  }).parse(result);
  return 'passed';
}

async function tenantFlagCheck(name) {
  const result = await call('m365_tenant_flag', { name });
  z.strictObject({ name: z.literal(name), value: z.boolean() }).parse(result);
  return 'passed';
}

async function restoreCounts() {
  const result = await call('m365_enhanced_restore_status');
  const counts = {};
  for (const key of ['siteOffboardingCount', 'driveOffboardingCount', 'mailboxOffboardingCount']) {
    const value = result[key];
    assert.ok(value === null || (Number.isInteger(value) && value >= 0 && value <= 2147483647));
    counts[key] = value;
  }
  return counts;
}

const count = z.int().nonnegative();
const healthText = (max) => z.string().max(max).refine((value) => !/\p{Cc}/u.test(value));
const nonblank = (max) => healthText(max).regex(/\S/);

async function serviceCount() {
  const result = await call('m365_service_health');
  return z.strictObject({ statusText: nonblank(500), serviceCount: count }).parse(result).serviceCount;
}

async function unreadMessageCount() {
  const result = await call('m365_message_center_summary');
  return z.strictObject({ unreadMessageCount: count }).parse(result).unreadMessageCount;
}

async function backupServiceStatusCheck() {
  const result = await call('m365_backup_service_status');
  z.strictObject({ status: nonblank(100), disableReason: healthText(200).nullable() }).parse(result);
  return 'passed';
}

async function checkRead(read) {
  try {
    return await read();
  } catch (error) {
    reportFailure(error);
    return 'failed';
  }
}

const verify = (status) => {
  assert.equal(status.connected, true);
  assert.equal(status.accountVerification, 'Verified');
  assert.equal(status.resourceTenantVerification, 'Verified');
};
const receipt = {};
try {
  await client.connect(transport);
  if (wantM365) {
    verify(await call('m365_connect'));
    const user = await call('m365_current_user');
    const domains = await call('m365_domains', { limit: 5 });
    receipt.m365 = {
      verified: true,
      principalPresent: Boolean(user.id),
      domainRows: domains.items.length,
      directoryCounts: {},
    };
    for (const resource of ['users', 'devices', 'unlicensedUsers']) {
      receipt.m365.directoryCounts[resource] = await directoryCount(resource);
    }
    receipt.m365.directorySyncStatusCheck = await checkRead(directorySyncStatusCheck);
    receipt.m365.tenantFlagChecks = {};
    for (const name of ['reportsPrivacyEnabled', 'unifiedStorageQuotaEligible', 'hasObjectsWithDirSyncErrors']) {
      receipt.m365.tenantFlagChecks[name] = await checkRead(() => tenantFlagCheck(name));
    }
    receipt.m365.restoreCounts = await checkRead(restoreCounts);
    receipt.m365.serviceCount = await checkRead(serviceCount);
    receipt.m365.unreadMessageCount = await checkRead(unreadMessageCount);
    receipt.m365.backupServiceStatusCheck = await checkRead(backupServiceStatusCheck);
    verify(await call('m365_status'));
    const disconnected = { connected: false, accountVerification: 'Unknown', resourceTenantVerification: 'Unknown' };
    assert.deepEqual(await call('m365_disconnect'), disconnected);
    assert.deepEqual(await call('m365_status'), disconnected);
    receipt.m365.disconnected = true;
  }
  if (wantPurview) {
    verify(await call('purview_connect'));
    const device = await call('purview_device_health');
    const cases = await call('purview_ediscovery_cases', { limit: 5 });
    const first = await call('purview_audit_history', { limit: 1 });
    const second = first.nextCursor ? await call('purview_audit_history', { cursor: first.nextCursor }) : null;
    verify(await call('purview_status'));
    const firstId = first.items[0]?.id;
    const secondId = second?.items[0]?.id;
    const distinct = Boolean(firstId && secondId && firstId !== secondId);
    if (process.env.MSCI_LIVE_REQUIRE_AUDIT_CONTINUATION === '1') {
      phase = 'purview_audit_continuation';
      assert.ok(second && distinct);
    }
    receipt.purview = {
      verified: true,
      deviceCounts: Object.values(device).filter(Number.isInteger).length,
      caseRows: cases.items.length,
      auditFirstRows: first.items.length,
      auditContinuation: Boolean(second),
      auditSecondRows: second?.items.length ?? 0,
      distinctAuditJobs: second ? distinct : null,
    };
  }
  console.log(JSON.stringify(receipt));
} catch (error) {
  reportFailure(error);
} finally {
  await client.close();
}
