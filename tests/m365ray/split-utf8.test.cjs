const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { setImmediate } = require('node:timers/promises');
const { test } = require('node:test');

const prefix = '/admin/api/SplitUtf8Fixture';
const url = 'https://admin.cloud.microsoft' + prefix;
const json = JSON.stringify({ text: 'é € 😀' });
const bytes = new TextEncoder().encode(json);

async function loadBackground(packageName) {
    let capture;
    let receiveMessage;
    const runtime = {
        getURL: (name) => name,
        onMessage: { addListener(listener) { receiveMessage = listener; } }
    };
    const filename = path.join(__dirname, '../..', packageName, 'background.js');
    vm.runInNewContext(fs.readFileSync(filename, 'utf8'), {
        TextDecoder,
        URL,
        console: { log() {}, error: assert.fail },
        setInterval() {},
        setTimeout() {},
        fetch(name) {
            assert.equal(name, 'TrackedRequestPrefixes.json');
            return Promise.resolve({ json: () => [prefix] });
        },
        chrome: {
            runtime,
            webRequest: { onBeforeRequest: { addListener(listener) { capture = listener; } } }
        },
        browser: { runtime }
    }, { filename, timeout: 1000 });
    await setImmediate();

    return (...parts) => {
        const raw = parts.map((part) => ({ bytes: part.slice().buffer }));
        capture({ url, method: 'POST', requestBody: { raw } });
        let response;
        receiveMessage({ type: 'GET_REQUEST_BODY', url }, {}, (value) => { response = value; });
        assert.equal(response.success, true);
        return response.body;
    };
}

for (const packageName of ['M365Ray', 'M365Ray Firefox']) {
    test(packageName + ' raw request body decoding', async (t) => {
        const readBody = await loadBackground(packageName);

        await t.test('one part and empty bodies', () => {
            assert.equal(readBody(bytes), json);
            assert.equal(readBody(), '');
            assert.equal(readBody(new Uint8Array()), '');
        });

        for (let boundary = 0; boundary <= bytes.length; boundary++) {
            await t.test('split at byte ' + boundary, () => {
                assert.equal(readBody(bytes.subarray(0, boundary), bytes.subarray(boundary)), json);
            });
        }

        await t.test('flushes an incomplete trailing sequence', () => {
            assert.equal(readBody(Uint8Array.of(0xf0), Uint8Array.of(0x9f)), '\uFFFD');
        });
    });
}
