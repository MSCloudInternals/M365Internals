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
            const context = vm.createContext({ ...globals, URL, URLSearchParams, TextDecoder, console });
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

            const finishRequest = (request) => onRequestFinished.emit({ request });
            return {
                finishRequest,
                finish(url, postData) {
                    finishRequest({ url, method: 'POST', postData });
                },
                scripts() {
                    return list.children.slice(1).map((row) => row.children[1].children[1].textContent);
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
        let restrictedBodyReads = 0;
        const finishRestrictedRequest = (url) => firstTab.finishRequest({
            url,
            method: 'POST',
            get postData() {
                restrictedBodyReads++;
                return { text: 'out of scope' };
            }
        });
        finishRestrictedRequest('https://example.invalid/admin/api/synthetic');
        assert.equal(restrictedBodyReads, 0, 'untracked hosts are ignored before reading postData');
        firstTab.finish('https://admin.cloud.microsoft/untracked', { text: 'out of scope' });
        assert.equal(messageCount, 1, 'the panels never request a URL-based fallback');
        await assertUnavailable();

        start('later', 10);
        assert.equal(timers.length, 0, 'legacy cleanup cannot leave a stale callback');
        firstTab.finish(url, { text: 'later upload' });
        finishRestrictedRequest('http://admin.cloud.microsoft/admin/api/synthetic');
        assert.equal(restrictedBodyReads, 0, 'HTTP rows are rendered without reading postData');
        assert.deepEqual(firstTab.rows(), [
            '# Request Payload: {\n  "id": "second"\n}',
            '# Request Payload: {\n  "id": "first"\n}',
            '# Request Payload unavailable',
            '# Request Payload: later upload',
            '# Request Payload unavailable'
        ]);
        assert.doesNotMatch(firstTab.scripts().at(-1), / -Body /);
        assert.deepEqual(otherTab.rows(), [
            '# Request Payload: other tab',
            '# Request Payload unavailable'
        ]);
        const formTab = panel(30);
        await new Promise(setImmediate);
        const mimeType = 'application/x-www-form-urlencoded';
        const params = [
            { name: 'id', value: 'second & +' },
            { name: 'empty', value: '' },
            { name: 'id', value: 'first' }
        ];
        formTab.finish(url, { mimeType, params });
        formTab.finishRequest({
            url,
            method: 'POST',
            headers: [{ name: 'Content-Type', value: `${mimeType}; charset=UTF-8; profile=example` }],
            postData: { text: 'id=own+text', params }
        });
        formTab.finish(url, { mimeType, text: '', params });
        formTab.finish(url, { mimeType, text: 'null', params });
        formTab.finish(url, { mimeType, params: [...params, { name: 'missing' }] });
        formTab.finish(url, { mimeType, params: [...params, { name: 'upload', fileName: 'file.txt', value: '' }] });
        formTab.finish(url, { mimeType: 'multipart/form-data', params: [{ name: 'upload', fileName: 'file.txt' }] });
        formTab.finish(url, { mimeType, params: [] });
        formTab.finish(url, {
            mimeType: 'multipart/form-data; boundary=example',
            text: '--example--'
        });
        const multipartHeaders = [{ name: 'Content-Type', value: 'Multipart/Form-Data; boundary=example' }];
        formTab.finishRequest({ url, method: 'POST', headers: multipartHeaders });
        formTab.finishRequest({
            url: 'http://admin.cloud.microsoft/admin/api/synthetic',
            method: 'POST',
            headers: multipartHeaders,
            get postData() {
                assert.fail('HTTP multipart classification must not read postData');
            }
        });

        assert.deepEqual(formTab.rows(), [
            '# Request Payload: id=second+%26+%2B&empty=&id=first',
            '# Request Payload: id=own+text',
            '# Request Payload: ',
            '# Request Payload: null',
            '# Request Payload unavailable',
            '# Request Payload unavailable',
            '# Request Payload unavailable',
            '# Request Payload unavailable',
            '# Request Payload: --example--',
            '# Request Payload unavailable',
            '# Request Payload unavailable'
        ]);
        const scripts = formTab.scripts();
        for (const [index, body] of ['id=second+%26+%2B&empty=&id=first', 'id=own+text', '', 'null'].entries()) {
            assert.ok(scripts[index].includes("\n$Body = @'\n" + body + "\n'@\n"));
            assert.ok(scripts[index].endsWith(" -ContentType 'application/x-www-form-urlencoded' -Body $Body"));
        }
        for (const script of scripts.slice(4)) {
            assert.ok(!script.includes(' -Body '));
        }
        assert.doesNotMatch(scripts[1], /charset|profile/i);
        for (const index of [6, 8, 9, 10]) {
            assert.match(scripts[index], /Request replay unavailable: multipart\/form-data is unsupported\./);
            assert.doesNotMatch(scripts[index], /^Invoke-M365AdminRestMethod\b/m);
        }
        assert.equal(messageCount, 2, 'form rows never request a URL-based fallback');

        const cookie = await runtime.sendMessage({ type: 'GET_COOKIE', cookieName: 'TestCookie' });
        assert.equal(cookie.success, true);
        assert.equal(cookie.value, 'synthetic-cookie');
    });
}
