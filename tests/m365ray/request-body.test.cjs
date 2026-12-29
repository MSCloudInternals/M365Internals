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
        attributes: {},
        listeners: {},
        get firstChild() { return this.children[0] ?? null; },
        insertBefore(child, before) {
            child.parent = this;
            this.children.splice(before ? this.children.indexOf(before) : this.children.length, 0, child);
        },
        appendChild(child) { child.parent = this; this.children.push(child); },
        setAttribute(name, value) { this.attributes[name] = value; },
        addEventListener(name, listener) { this.listeners[name] = listener; },
        classList: { toggle: () => true },
        focus() { this.focused = true; },
        select() {},
        remove() {
            if (this.parent) this.parent.children.splice(this.parent.children.indexOf(this), 1);
        },
        set innerHTML(value) { this.children = []; }
    };
}

for (const packageName of ['M365Ray', 'M365Ray Firefox']) {
    test(`${packageName} keeps payloads on their own finished rows`, { timeout: 2000 }, async () => {
        const root = path.join(__dirname, '..', '..', packageName);
        const read = (file) => readFileSync(path.join(root, file), 'utf8');
        const run = (file, globals) => {
            const context = vm.createContext({ URL, URLSearchParams, TextDecoder, console, ...globals });
            context.window = context;
            if (packageName.endsWith(' Firefox')) {
                vm.runInContext(read('browserShim.js'), context, { timeout: 500 });
            }
            vm.runInContext(read(file), context, { timeout: 500 });
        };
        const manifest = JSON.parse(read('manifest.json').replace(/^\uFEFF/, ''));
        for (const permission of ['storage', 'webRequest']) {
            assert.ok(!manifest.permissions.includes(permission), permission);
        }
        const onMessage = event();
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
            fetch: fetchFile
        });

        function panel(tabId) {
            const list = element();
            const onRequestFinished = event();
            const controls = new Map([['request-list', list]]);
            const copied = [];
            const saved = [];
            const clipboard = { allowed: true };
            run('panel.js', {
                ...browserGlobals({ ...api, devtools: { inspectedWindow: { tabId }, network: { onRequestFinished } } }),
                fetch: fetchFile,
                Blob,
                URL: class extends URL {
                    static createObjectURL(blob) { saved.push(blob); return 'blob:fixture'; }
                    static revokeObjectURL() {}
                },
                navigator: { clipboard: { async writeText(text) {
                    if (!clipboard.allowed) throw new Error('Synthetic clipboard denial');
                    copied.push(text);
                } } },
                document: {
                    body: element(),
                    execCommand: () => false,
                    getElementById(id) {
                        if (!controls.has(id)) controls.set(id, element());
                        return controls.get(id);
                    },
                    createElement: () => ({ ...element(), click() {} })
                }
            });

            const finishRequest = (request) => onRequestFinished.emit({ request });
            return {
                finishRequest,
                controls,
                list,
                copied,
                saved,
                clipboard,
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

        assert.match(firstTab.controls.get('capture-state').textContent, /No requests captured yet/);
        assert.equal(firstTab.controls.get('clear-btn').disabled, true);
        assert.equal(firstTab.controls.get('save-btn').disabled, true);
        const url = 'https://admin.cloud.microsoft/admin/api/synthetic';
        const uxTab = panel(30);
        await new Promise(setImmediate);
        uxTab.finish(url, { text: 'synthetic body' });
        assert.equal(uxTab.controls.get('capture-state').textContent, '1 captured request');
        assert.equal(uxTab.controls.get('save-btn').disabled, false);
        const [summary, details] = uxTab.list.children[1].children;
        assert.equal(summary.type, 'button');
        assert.equal(summary.attributes['aria-expanded'], 'false');
        summary.listeners.click();
        assert.equal(summary.attributes['aria-expanded'], 'true');
        details.children[0].listeners.click({ stopPropagation() {} });
        await new Promise(setImmediate);
        assert.equal(uxTab.copied.length, 1);
        assert.equal(uxTab.controls.get('action-status').textContent, 'Copied to clipboard.');
        uxTab.clipboard.allowed = false;
        details.children[0].listeners.click({ stopPropagation() {} });
        await new Promise(setImmediate);
        assert.equal(uxTab.copied.length, 1);
        assert.match(uxTab.controls.get('action-status').textContent, /^Could not copy\./);
        uxTab.controls.get('clear-btn').listeners.click();
        assert.equal(uxTab.controls.get('action-status').textContent, 'Requests cleared.');
        assert.equal(uxTab.controls.get('save-btn').disabled, true);
        assert.equal(uxTab.controls.get('capture-state').focused, true);

        const dangerTab = panel(41);
        await new Promise(setImmediate);
        const disclaimer = dangerTab.list.children[0];
        const toggle = dangerTab.controls.get('danger-zone-toggle');
        toggle.textContent = 'Danger Zone';
        toggle.listeners.click({ currentTarget: toggle });
        toggle.listeners.click({ currentTarget: toggle });
        const notice = dangerTab.list.children[0];
        for (let i = 0; i < 201; i++) dangerTab.finish(url, { text: `row-${i}-end` });
        dangerTab.controls.get('save-btn').listeners.click();
        const exported = await dangerTab.saved[0].text();
        assert.doesNotMatch(exported, /row-0-end/);
        assert.match(exported, /row-1-end/);
        assert.equal(dangerTab.list.children[0], notice);
        assert.ok(dangerTab.list.children[1] === disclaimer, 'disclaimer removed instead of oldest row');
        assert.equal(dangerTab.list.children.length, 202);
        assert.equal(dangerTab.list.children[2].children[1].children.at(-1).textContent, '# Request Payload: row-1-end');

        const retentionTab = panel(40);
        await new Promise(setImmediate);
        for (let i = 0; i < 202; i++) {
            retentionTab.finish(url, { text: `payload-${i}-end` });
        }
        assert.equal(retentionTab.list.children.length, 201, '200 rows plus the disclaimer');
        assert.match(retentionTab.list.children[0].children[0].children[1].textContent, /M365Ray maps/);
        assert.equal(retentionTab.rows()[0], '# Request Payload: payload-2-end');
        assert.equal(retentionTab.rows().at(-1), '# Request Payload: payload-201-end');
        assert.match(retentionTab.controls.get('capture-state').textContent, /200.*2 older requests discarded/);
        retentionTab.controls.get('save-btn').listeners.click();
        const saved = await retentionTab.saved[0].text();
        assert.doesNotMatch(saved, /payload-[01]-end/);
        assert.ok(saved.indexOf('payload-2-end') < saved.indexOf('payload-201-end'));
        retentionTab.controls.get('clear-btn').listeners.click();
        assert.equal(retentionTab.list.children.length, 1);
        assert.equal(retentionTab.controls.get('save-btn').disabled, true);
        assert.equal(retentionTab.controls.get('clear-btn').disabled, true);
        retentionTab.finish(url, { text: 'after clear' });
        assert.deepEqual(retentionTab.rows(), ['# Request Payload: after clear']);
        assert.equal(retentionTab.controls.get('capture-state').textContent, '1 captured request');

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
        assert.equal(messageCount, 0, 'the panels never request a URL-based fallback');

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
        assert.match(firstTab.scripts().at(-1), /Check whether this command needs a body/);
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
            assert.ok(scripts[index].includes("\n$Body = '" + body + "'\n"));
            assert.ok(scripts[index].endsWith(" -ContentType 'application/x-www-form-urlencoded' -Body $Body"));
        }
        for (const script of scripts.slice(4)) {
            assert.ok(!script.includes(' -Body '));
        }
        assert.doesNotMatch(scripts[1], /charset|profile/i);
        for (const index of [6, 8, 9, 10]) {
            assert.match(scripts[index], /Request replay unavailable: multipart\/form-data is unsupported\./);
            assert.doesNotMatch(scripts[index], /^Invoke-M365AdminRestMethod\b/m);
            assert.equal(formTab.list.children[index + 1].children[1].children[0].disabled, true);
        }
        assert.equal(messageCount, 0, 'form rows never request a URL-based fallback');

        const cookie = await runtime.sendMessage({ type: 'GET_COOKIE', cookieName: 'TestCookie' });
        assert.equal(cookie.success, true);
        assert.equal(cookie.value, 'synthetic-cookie');
    });
}
