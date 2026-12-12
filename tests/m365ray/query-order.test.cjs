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

    test(packageName + ' retains POST-backed read mappings', async () => {
        const panel = await loadPanel(packageName);
        for (const [route, cmdlet, name] of [
            ['/admin/api/searchadminapi/firstrunexperience/get', 'Get-M365AdminSearchSetting', 'FirstRunExperience'],
            ['/admin/api/searchadminapi/Qnas', 'Get-M365AdminSearchSetting', 'Qnas'],
            ['/admin/api/users/contextualalerts', 'Get-M365AdminUserSetting', 'ContextualAlerts'],
            ['/admin/api/Users/ListUsers', 'Get-M365AdminUserSetting', 'ListUsers'],
            ['/admin/api/users/getuserroles', 'Get-M365AdminUserSetting', 'Roles'],
            ['/admin/api/users/tokenWithExpiry', 'Get-M365AdminUserSetting', 'TokenWithExpiry'],
        ]) {
            const url = 'https://admin.cloud.microsoft' + route;
            const post = panel.findCmdletMatch({ url, method: 'POST' });
            assert.equal(post.cmdlet, cmdlet, route);
            assert.equal(post.parameters.Name, 'fixed:' + name, route);
            assert.equal(panel.findCmdletMatch({ url, method: 'GET' }).cmdlet, fallback, route);
        }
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
