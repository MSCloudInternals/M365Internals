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

async function loadPanel(packageName) {
    const directory = path.join(__dirname, '../..', packageName);
    const read = (name) => fs.readFileSync(path.join(directory, name), 'utf8').replace(/^\uFEFF/, '');
    const element = { style: {}, dataset: {}, appendChild() {}, addEventListener() {} };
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

for (const packageName of ['M365Ray', 'M365Ray Firefox']) {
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
            ['reverse order', 'canRefreshCache=false&domainName=demo%2Bteam+lab.example']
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
            ['empty placeholder', 'canRefreshCache=false&domainName='],
            ['repeated key replacing required key', 'domainName=demo.example&domainName=other.example'],
            ['repeated key alongside required keys', 'domainName=demo.example&canRefreshCache=false&domainName=other.example'],
            ['extra key', 'canRefreshCache=false&domainName=demo.example&extra=1']
        ]) {
            await t.test(label, () => {
                const data = { url: troubleshootingUrl + '?' + query, method: 'GET' };
                assert.equal(panel.findCmdletMatch(data).cmdlet, fallback);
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
