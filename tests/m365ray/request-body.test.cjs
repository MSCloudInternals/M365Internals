const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

function event() {
    const listeners = [];
    return {
        addListener: (listener) => listeners.push(listener),
        emit: (...args) => listeners.map((listener) => listener(...args))
    };
}

function element() {
    return {
        children: [],
        style: {},
        dataset: {},
        appendChild(child) { this.children.push(child); },
        addEventListener() {}
    };
}

for (const packageName of ['M365Ray', 'M365Ray Firefox']) {
    test(`${packageName} keeps payloads on their own finished rows`, { timeout: 2000 }, async () => {
        const root = path.join(__dirname, '..', '..', packageName);
        const read = (file) => readFileSync(path.join(root, file), 'utf8');
        const run = (file, globals) => {
            const context = vm.createContext({ ...globals, URL, TextDecoder, console });
            context.window = context;
            if (packageName.endsWith(' Firefox')) {
                vm.runInContext(read('browserShim.js'), context, { timeout: 500 });
            }
            vm.runInContext(read(file), context, { timeout: 500 });
        };
        const onMessage = event();
        const onBeforeRequest = event();
        const timers = [];
        let messageCount = 0;
        const runtime = {
            getURL: (file) => file,
            onMessage,
            sendMessage(message, callback) {
                messageCount++;
                const reply = new Promise((resolve) => onMessage.emit(message, {}, resolve));
                if (callback) reply.then(callback);
                return reply;
            }
        };
        const fetchFile = async (file) => ({ json: async () => JSON.parse(read(file).replace(/^\uFEFF/, '')) });
        const api = {
            runtime,
            webRequest: { onBeforeRequest },
            cookies: {
                getAll({ name }, callback) {
                    const cookies = [{ name, value: 'synthetic-cookie' }];
                    if (callback) callback(cookies);
                    return Promise.resolve(cookies);
                }
            }
        };
        const browserGlobals = (extensionApi) => packageName.endsWith(' Firefox')
            ? { browser: extensionApi }
            : { chrome: extensionApi };

        run('background.js', {
            ...browserGlobals(api),
            fetch: fetchFile,
            setTimeout: (callback) => timers.push(callback),
            setInterval: (callback) => timers.push(callback)
        });

        function panel(tabId) {
            const list = element();
            const onRequestFinished = event();
            run('panel.js', {
                ...browserGlobals({ ...api, devtools: { inspectedWindow: { tabId }, network: { onRequestFinished } } }),
                fetch: fetchFile,
                document: {
                    getElementById: (id) => id === 'request-list' ? list : element(),
                    createElement: element
                }
            });

            return {
                finish(url, postData) {
                    onRequestFinished.emit({ request: { url, method: 'POST', postData } });
                },
                rows() {
                    return list.children.slice(1).map((row) => row.children[1].children.at(-1).textContent);
                }
            };
        }

        const firstTab = panel(10);
        const otherTab = panel(20);
        await new Promise(setImmediate);

        const url = 'https://admin.cloud.microsoft/admin/api/synthetic';
        const start = (requestId, tabId) => onBeforeRequest.emit({
            url, method: 'POST', requestId, tabId, requestBody: { formData: { requestId: [requestId] } }
        });
        async function assertUnavailable() {
            const reply = await runtime.sendMessage({ type: 'GET_REQUEST_BODY', url });
            assert.equal(reply.success, false);
            assert.match(reply.error, /unavailable/i);
            assert.equal(Object.hasOwn(reply, 'body'), false);
        }
        await assertUnavailable();
        start('first', 10);
        start('second', 10);
        start('other', 20);

        firstTab.finish(url, { text: '{"id":"second"}' });
        firstTab.finish(url, { text: '{"id":"first"}' });
        otherTab.finish(url, { text: 'other tab' });
        firstTab.finish(url);
        otherTab.finish(url, { params: [{ name: 'id', value: 'partial' }] });
        firstTab.finish('https://example.invalid/admin/api/synthetic', { text: 'out of scope' });
        firstTab.finish('https://admin.cloud.microsoft/untracked', { text: 'out of scope' });
        assert.equal(messageCount, 1, 'the panels never request a URL-based fallback');
        await assertUnavailable();

        start('later', 10);
        assert.equal(timers.length, 0, 'legacy cleanup cannot leave a stale callback');
        firstTab.finish(url, { text: 'later upload' });
        assert.deepEqual(firstTab.rows(), [
            '# Request Payload: {\n  "id": "second"\n}',
            '# Request Payload: {\n  "id": "first"\n}',
            '# Request Payload unavailable',
            '# Request Payload: later upload'
        ]);
        assert.deepEqual(otherTab.rows(), [
            '# Request Payload: other tab',
            '# Request Payload unavailable'
        ]);
        const cookie = await runtime.sendMessage({ type: 'GET_COOKIE', cookieName: 'TestCookie' });
        assert.equal(cookie.success, true);
        assert.equal(cookie.value, 'synthetic-cookie');
    });
}
