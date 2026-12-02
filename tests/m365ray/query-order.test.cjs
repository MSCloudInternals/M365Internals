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
