const { execFileSync } = require('node:child_process');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { setImmediate } = require('node:timers/promises');
const { test } = require('node:test');

const troubleshootingUrl = 'https://admin.cloud.microsoft/admin/api/Domains/CheckIsTroubleshootingAllowed';
const literalUrl = 'https://admin.cloud.microsoft/admin/api/QueryOrderFixture';
const fallback = 'Invoke-M365AdminRestMethod';

test('shared extension assets and data have byte parity', () => {
    for (const file of ['panel.js', 'panel.css', 'devtools.js', 'CmdletApiMapping.json', 'TrackedRequestPrefixes.json']) {
        const read = packageName => fs.readFileSync(path.join(__dirname, '../..', packageName, file));
        assert.ok(read('M365Ray').equals(read('M365Ray Firefox')), file);
    }
});

async function loadPanel(packageName) {
    const directory = path.join(__dirname, '../..', packageName);
    const read = (name) => fs.readFileSync(path.join(directory, name), 'utf8').replace(/^\uFEFF/, '');
    const element = { style: {}, dataset: {}, appendChild() {}, addEventListener() {}, setAttribute() {} };
    const context = vm.createContext({
        URL,
        console,
        fetch(file) {
            assert.ok(['CmdletApiMapping.json', 'TrackedRequestPrefixes.json'].includes(file));
            return Promise.resolve({ json: () => JSON.parse(read(file)) });
        },
        document: {
            getElementById: () => element,
            createElement: () => ({ ...element })
        },
        chrome: { devtools: { network: { onRequestFinished: { addListener() {} } } } }
    });
    vm.runInContext(read('panel.js'), context, { filename: packageName + '/panel.js' });
    await setImmediate();
    return context;
}

const productUrl = 'https://admin.cloud.microsoft/fd/m365licensing/v3/licensedProducts/{ProductId}/allotments';
const streamUrl = 'https://admin.cloud.microsoft/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/' +
    "uploadedStreams/{StreamId}/microsoft.graph.security.aggregatedAppsDetails(period=duration'P90D')";

for (const packageName of ['M365Ray', 'M365Ray Firefox']) {
    test(packageName + ' maps only the complete EnhancedRestoreStatus batch', async () => {
        const panel = await loadPanel(packageName);
        const url = 'https://admin.cloud.microsoft/fd/msgraph/beta/$batch';
        const cmdlet = 'Get-M365AdminEnhancedRestoreStatus';
        const requests = ['Site', 'Drive', 'Mailbox'].map(unit => ({
            method: 'GET',
            url: 'solutions/backupRestore/protectionUnits/microsoft.graph.' + unit.toLowerCase()
                + 'ProtectionUnit/$count?$filter=offboardRequestedDateTime gt 0001-01-01',
            id: 'GetOffboarding' + unit + 'ProtectionUnits'
        }));
        function match(body, endpoint = url, method = 'POST') {
            const data = panel.readRequestBody({ text: JSON.stringify(body), mimeType: 'application/json' });
            return panel.findCmdletMatch({ ...data, url: endpoint, method }).cmdlet;
        }
        assert.equal(match({ requests: [...requests].reverse() }), cmdlet);
        assert.equal(match({ requests: requests.map(r => ({ ...r, url: r.url.replaceAll(' ', '%20') })) }), cmdlet);

        const [site, drive, mailbox] = requests;
        for (const [label, body] of [
            ['unfiltered counts', { requests: requests.map(r => ({ ...r, url: r.url.split('?')[0] })) }],
            ['missing request', { requests: [site, drive] }],
            ['extra request', { requests: [...requests, site] }],
            ['duplicate request', { requests: [site, drive, drive] }],
            ['unstructured text', JSON.stringify({ requests })],
            ['extra batch property', { requests, extra: true }],
            ['non-array requests', { requests: { site, drive, mailbox } }],
            ['null request', { requests: [site, drive, null] }]
        ]) {
            assert.equal(match(body), fallback, label);
        }
        for (const replacement of [
            { ...site, method: 'POST' }, { url: site.url, id: site.id }, { ...site, id: drive.id },
            { ...site, headers: { Prefer: 'synthetic' } },
            { ...site, url: site.url.replace(' gt ', ' lt ') },
            { ...site, url: site.url.replace('0001-01-01', '2025-01-01') },
            { ...site, url: site.url + '&$top=1' }, { ...site, url: 'other/' + site.url }
        ]) {
            assert.equal(match({ requests: [replacement, drive, mailbox] }), fallback, JSON.stringify(replacement));
        }
        assert.equal(match({ requests }, url.replace('/beta/', '/v1.0/')), fallback);
        assert.equal(match({ requests }, url.replace('admin.cloud.microsoft', 'example.invalid')), fallback);
        assert.equal(match({ requests }, url + '#other'), fallback);
        assert.equal(match({ requests }, url, 'GET'), fallback);
    });

    test(packageName + ' exports bound IDs and optional query strings without scalar coercion', async () => {
        const panel = await loadPanel(packageName);
        const billing = "Get-M365AdminBillingSetting -Name 'LicensedProductAllotments'";
        const security = "Get-M365AdminSecuritySetting -Name 'CloudAppDiscoveryAggregatedAppsDetails'";
        for (const [url, expected] of [
            [productUrl.replace('{ProductId}', '000123'), billing + " -ProductId '000123'"],
            [productUrl.replace('{ProductId}', 'false') + '?allotmentSourceState=001',
                billing + " -ProductId 'false' -AllotmentSourceState '001'"],
            [productUrl.replace('{ProductId}', 'false') + '?AllotmentSOURCEState=001',
                billing + " -ProductId 'false' -AllotmentSourceState '001'"],
            [productUrl.replace('{ProductId}', 'A%20B+C%26D%27s') +
                '?allotmentSourceType=Paid%2Btrial&allotmentSourceState=false&allotmentSourceOwnerType=Org+%26+Team',
                billing + " -ProductId 'A B+C&D''s' -AllotmentSourceOwnerType 'Org & Team'" +
                " -AllotmentSourceState 'false' -AllotmentSourceType 'Paid+trial'"],
            [streamUrl.replace('{StreamId}', 'true'), security + " -StreamId 'true'"],
            [streamUrl.replace('{StreamId}', '00042') + '?%24filter=category+eq+%27A%2BB+%26+C=D%2520%27',
                security + " -StreamId '00042' -Filter 'category eq ''A+B & C=D%20'''"],
            [streamUrl.replace('{StreamId}', 'a%2Bb-%E2%98%83').replaceAll("'", '%27') + '?$filter=0007',
                security + " -StreamId 'a+b-☃' -Filter '0007'"]
        ]) {
            panel.processRequest({ request: { url, method: 'GET' } });
            const captured = vm.runInContext('capturedRequests.at(-1).data', panel);
            assert.equal(panel.generatePowerShellCode(captured).split('\n')[1], expected, url);
        }
    });

    test(packageName + ' rejects ambiguous paths, malformed values and undeclared query keys', async () => {
        const panel = await loadPanel(packageName);
        const reject = (url, method = 'GET') => assert.equal(panel.findCmdletMatch({ url, method }).cmdlet, fallback, url);
        for (const [template, placeholder, key] of [
            [productUrl, '{ProductId}', 'allotmentSourceType'], [streamUrl, '{StreamId}', '$filter']
        ]) {
            const url = template.replace(placeholder, 'abc');
            reject(url, 'POST');
            reject(url.replace('https:', 'http:'));
            reject(url.replace('admin.cloud.microsoft', 'admin.cloud.microsoft.example'));
            reject(url.replace('admin.cloud.microsoft', 'admin.cloud.microsoft:8080'));
            reject(url.replace('/fd/', '/fd/other/../'));
            reject(url + '/');
            reject(url + '#fragment');
            for (const id of ['', 'a/b', 'a%2Fb', 'a\\b', 'a%5Cb', '.', '%2e%2e', '%252f', '%23', '%3F',
                '%20', '%20abc', 'abc%20', '%00', '%C2%85', '%', '%GG', '%C3%28']) {
                reject(template.replace(placeholder, id));
            }
            for (const query of [key, key + '=', key + '=+', key + '=%0D', key + '=%', key + '=%C3%28',
                key + '=a&' + key + '=b', key + '=a&extra=1', key + '=a&', 'other=1', '%GG=1']) {
                reject(url + '?' + query);
            }
        }
        reject('invalid URL');
        const stream = streamUrl.replace('{StreamId}', 'abc');
        reject(stream.replace('P90D', 'P30D'));
        reject(stream.replace('microsoft.graph', 'microsoftXgraph'));
        reject(stream + '?$filter=a&%24filter=b');
        reject(stream + '?$filter=a&%24FILTER=b');
        reject(stream + '?allotmentSourceType=a');
        reject(productUrl.replace('{ProductId}', 'abc') + '?$filter=x');
    });

    test(packageName + ' requires exact bindings and keeps optional keys local to each mapping', async () => {
        const panel = await loadPanel(packageName);
        const billing = vm.runInContext("cmdletMapping.find(map => map.Parameters?.Name === 'fixed:LicensedProductAllotments')", panel);
        const url = productUrl.replace('{ProductId}', '001');
        const match = (url) => panel.findCmdletMatch({ url, method: 'GET' }).cmdlet;
        assert.equal(match(url + '?allotmentSourceState=ok'), billing.Cmdlet);
        panel.fixtureMappings = [
            { ...billing, Parameters: { ProductId: 'route:Other' } },
            { ...billing, ApiUri: productUrl.replace('{ProductId}', 'pre-{ProductId}') },
            { ...billing, Cmdlet: 'Restricted', Parameters: { ProductId: 'route:ProductId' } }
        ];
        vm.runInContext('cmdletMapping = fixtureMappings', panel);
        assert.equal(match(url), 'Restricted');
        assert.equal(match(url + '?allotmentSourceState=ok'), fallback);
        assert.equal(match(url.replace('001', 'pre-001') + '?allotmentSourceState=ok'), fallback);

        const template = productUrl.replace('{ProductId}', '{ItemId}');
        panel.fixtureMappings = [
            { ...billing, ApiUri: template, Parameters: { ItemId: 'route:itemId' } },
            { ...billing, ApiUri: template, Cmdlet: 'ByItem', Parameters: { ItemId: 'route:ItemId' } }
        ];
        vm.runInContext('cmdletMapping = fixtureMappings', panel);
        assert.equal(match(url), 'ByItem');
        assert.equal(panel.findCmdletMatch({ url, method: 'GET' }).routeParams.ItemId, '001');
        assert.equal(match(url.replace('001', '%2e%2e')), fallback);
        assert.equal(match(url.replace('001', 'a%2Fb')), fallback);
    });

    test(packageName + ' matches request methods and preserves group pagination', async () => {
        const panel = await loadPanel(packageName);
        const bookingsUrl = 'https://admin.cloud.microsoft/admin/api/settings/apps/bookings';
        const write = { url: bookingsUrl, method: 'POST', body: { Enabled: true } };
        assert.equal(panel.findCmdletMatch({ url: bookingsUrl, method: 'get' }).cmdlet, 'Get-M365AdminAppSetting');
        assert.equal(panel.findCmdletMatch(write).cmdlet, fallback);
        const exportedWrite = panel.generatePowerShellCode({ ...write, ...panel.findCmdletMatch(write) });
        assert.match(exportedWrite, /"Enabled": true/);
        assert.match(exportedWrite, /-Method 'POST' -Body \$Body/);

        const groupsUrl = 'https://admin.cloud.microsoft/admin/api/groups/GetGroups';
        const defaults = { PageToken: null, GroupTypes: null, SearchString: '', SortDirection: 0, SortField: 'GroupName' };
        const groups = (body) => ({ url: groupsUrl, method: 'POST', body });
        const first = groups(defaults);
        assert.equal(panel.generatePowerShellCode({ ...first, ...panel.findCmdletMatch(first) }),
            '# Get-M365AdminGroup\nGet-M365AdminGroup');
        const second = groups({ ...defaults, PageToken: '00123' });
        assert.equal(panel.generatePowerShellCode({ ...second, ...panel.findCmdletMatch(second) }),
            "# Get-M365AdminGroup\nGet-M365AdminGroup -PageToken '00123'");
        const quoted = groups({ ...defaults, PageToken: "ascii'left\u2018right\u2019" });
        assert.equal(panel.generatePowerShellCode({ ...quoted, ...panel.findCmdletMatch(quoted) }),
            "# Get-M365AdminGroup\nGet-M365AdminGroup -PageToken 'ascii''left\u2018\u2018right\u2019\u2019'");

        for (const unsupported of [null, { ...defaults, PageToken: '' }, { ...defaults, SearchString: 'test' },
            { ...defaults, PageSize: 5 }]) {
            assert.equal(panel.findCmdletMatch(groups(unsupported)).cmdlet, fallback);
        }
    });

    test(packageName + ' preserves POST-backed read payloads', async () => {
        const panel = await loadPanel(packageName);
        const firstRun = ['SearchHomepageBannerFirstTime', 'SearchHomepageBannerReturning',
            'SearchHomepageLearningFeedback', 'SearchHomepageAnalyticsFirstTime', 'SearchHomepageAnalyticsReturning'];
        const list = { ListAction: -1, SortDirection: 0, SortPropertyName: 'DisplayName', ListContext: null,
            SearchText: '', SelectedView: null, SelectedViewType: null, ServerContext: null };
        const qnas = { ServiceType: '001', Filter: "Draft's" };
        const form = 'application/x-www-form-urlencoded';
        const audience = 'https%3A%2F%2Fexample.invalid%2F';
        for (const [route, valid, expected, invalid, mimeType = 'application/json'] of [
            ['searchadminapi/firstrunexperience/get', firstRun, "Get-M365AdminSearchSetting -Name 'FirstRunExperience'",
                [[], firstRun.slice(1), [...firstRun].reverse()]],
            ['searchadminapi/Qnas', qnas,
                "Get-M365AdminSearchSetting -Name 'Qnas' -QnasServiceType '001' -QnasFilter 'Draft''s'",
                [{}, { ...qnas, Extra: true }, { ...qnas, Filter: '' }, { ...qnas, ServiceType: 1 }]],
            ['users/contextualalerts', {}, "Get-M365AdminUserSetting -Name 'ContextualAlerts'", [[], { id: 1 }]],
            ['Users/ListUsers', list, "Get-M365AdminUserSetting -Name 'ListUsers'",
                [{}, { ...list, SearchText: 'test' }, { ...list, Page: 1 }, { ...list, SortDirection: '0' }]],
            ['users/getuserroles', undefined, undefined, [{}, { PrincipalId: 'other', UserSecurityGroups: [] }]],
            ['users/tokenWithExpiry', '=' + audience, "Get-M365AdminUserSetting -Name 'TokenWithExpiry' -TokenAudience '" + audience + "'",
                ['=', 'audience=x', '=x&y=z', '=x&=y'], form]
        ]) {
            const url = 'https://admin.cloud.microsoft/admin/api/' + route;
            const request = (body, type = mimeType) => ({
                url, method: 'POST', ...panel.readRequestBody({
                    text: mimeType === form ? body : JSON.stringify(body), mimeType: type
                })
            });
            if (expected) {
                const data = request(valid);
                const mapping = panel.findCmdletMatch(data);
                assert.equal(panel.generatePowerShellCode({ ...data, ...mapping }).split('\n')[1], expected);
                assert.equal(panel.findCmdletMatch(request(valid, 'text/plain')).cmdlet, fallback);
            }
            assert.equal(panel.findCmdletMatch({ url, method: 'GET' }).cmdlet, fallback, route);
            assert.equal(panel.findCmdletMatch({ url, method: 'POST' }).cmdlet, fallback, route);
            for (const body of invalid) {
                const data = request(body);
                const mapping = panel.findCmdletMatch(data);
                assert.equal(mapping.cmdlet, fallback, route);
                assert.match(panel.generatePowerShellCode({ ...data, ...mapping }), / -Body \$Body$/);
            }
        }
    });

    test(packageName + ' fallback bodies parse as one literal with exact contents', async () => {
        const panel = await loadPanel(packageName);
        const payload = "\r\n'@\nWrite-Output unexpected\n@'\n‘’‚‛ $($x) ` 😀\r\n";
        const fixtures = [];
        function add(data, expected) {
            const script = panel.generatePowerShellCode({
                url: literalUrl, method: 'POST', cmdlet: fallback, ...data
            });
            fixtures.push({ script, expected });
        }
        add({ body: payload }, payload);
        const object = { [payload]: payload };
        add({ body: object }, JSON.stringify(object, null, 2));
        for (const text of ['', 'null', JSON.stringify(payload), '{"id":9007199254740993}', JSON.stringify(object)]) {
            add(panel.readRequestBody({ text }), text);
        }
        execFileSync('pwsh', ['-NoProfile', '-NonInteractive', '-File', path.join(__dirname, 'assert-fallback.ps1')],
            { stdio: 'inherit', env: { ...process.env, M365RAY_FIXTURES: JSON.stringify(fixtures) }, timeout: 10000 });
    });

    test(packageName + ' troubleshooting mapping', async (t) => {
        const panel = await loadPanel(packageName);
        for (const [label, query] of [
            ['template order', 'domainName=demo%2Bteam+lab.example&canRefreshCache=false'],
            ['reverse order', 'canRefreshCache=false&domainName=demo%2Bteam+lab.example'],
            ['mixed case in template order', 'DomainName=demo%2Bteam+lab.example&CANREFRESHCACHE=false'],
            ['mixed case in reverse order', 'CanRefreshCache=false&DOMAINNAME=demo%2Bteam+lab.example']
        ]) {
            await t.test(label, () => {
                const data = { url: troubleshootingUrl + '?' + query, method: 'GET' };
                const mapping = panel.findCmdletMatch(data);
                assert.equal(mapping.cmdlet, 'Get-M365AdminDomain');
                assert.deepEqual({ ...mapping.routeParams }, {
                    DomainName: 'demo+team+lab.example',
                    CanRefreshCache: false
                });
                assert.equal(
                    panel.generatePowerShellCode({ ...data, ...mapping }),
                    "# Get-M365AdminDomain\nGet-M365AdminDomain -TroubleshootingAllowed -DomainName 'demo+team lab.example' -CanRefreshCache $false"
                );
            });
        }

        for (const [label, query] of [
            ['missing key', 'domainName=demo.example'],
            ['invalid encoding', 'domainName=%FF&canRefreshCache=false'],
            ['empty placeholder', 'canRefreshCache=false&domainName='],
            ['repeated key replacing required key', 'domainName=demo.example&domainName=other.example'],
            ['case variant replacing required key', 'domainName=demo.example&DomainName=other.example'],
            ['repeated key alongside required keys', 'domainName=demo.example&canRefreshCache=false&domainName=other.example'],
            ['extra key', 'canRefreshCache=false&domainName=demo.example&extra=1']
        ]) {
            await t.test(label, () => {
                const data = { url: troubleshootingUrl + '?' + query, method: 'GET' };
                assert.equal(panel.findCmdletMatch(data).cmdlet, fallback);
            });
        }
    });

    test(packageName + ' exports mixed-case DNS health bindings with false and zero', async () => {
        const panel = await loadPanel(packageName);
        const url = troubleshootingUrl.replace('CheckIsTroubleshootingAllowed', 'CheckDnsHealth')
            + '?DNSHEALTHCHECKSCENARIO=0&CanRefreshCache=false&OVERRIDESKIP=false&DomainName=demo.example';
        panel.processRequest({ request: { url, method: 'GET' } });
        const captured = vm.runInContext('capturedRequests.at(-1).data', panel);
        assert.equal(panel.generatePowerShellCode(captured).split('\n')[1],
            "Get-M365AdminDomain -DnsHealth -DomainName 'demo.example' -OverrideSkip $false"
            + " -CanRefreshCache $false -DnsHealthCheckScenario 0");
    });

    test(packageName + ' falls back when a matching template has no unique required query binding', async (t) => {
        const panel = await loadPanel(packageName);
        panel.fixtureMappings = [
            { ApiUri: literalUrl + '?mode=fixed&MODE={Value}', Cmdlet: 'Duplicate',
                Parameters: { Value: 'query:mode' } },
            { ApiUri: literalUrl + '?value={Value}', Cmdlet: 'Missing',
                Parameters: { Value: 'query:missing' } }
        ];
        vm.runInContext('cmdletMapping = fixtureMappings', panel);

        for (const query of ['mode=fixed&MODE=demo', 'value=demo']) {
            await t.test(query, () => {
                const data = { url: literalUrl + '?' + query, method: 'GET' };
                const mapping = panel.findCmdletMatch(data);
                assert.equal(mapping.cmdlet, fallback);
                assert.ok(panel.generatePowerShellCode({ ...data, ...mapping }).endsWith(
                    "-Path '/admin/api/QueryOrderFixture?" + query + "' -Method 'GET'"));
            });
        }
    });

    test(packageName + ' literal values and repeated template keys', async () => {
        const panel = await loadPanel(packageName);
        panel.fixtureMappings = [
            { ApiUri: literalUrl + '?mode=fixed&value={Value}', Cmdlet: 'DistinctKeys' },
            { ApiUri: literalUrl + '?mode=fixed&mode={Value}', Cmdlet: 'RepeatedKey' }
        ];
        vm.runInContext('cmdletMapping = fixtureMappings', panel);

        for (const [query, cmdlet] of [
            ['value=demo&mode=FIXED', 'DistinctKeys'],
            ['value=demo&mode=wrong', fallback],
            ['mode=fixed&mode=demo', 'RepeatedKey'],
            ['mode=demo&mode=fixed', fallback]
        ]) {
            const data = { url: literalUrl + '?' + query, method: 'GET' };
            const mapping = panel.findCmdletMatch(data);
            assert.equal(mapping.cmdlet, cmdlet, query);
            if (cmdlet !== fallback) {
                assert.equal(mapping.routeParams.Value, 'demo', query);
            }
        }
    });
}
