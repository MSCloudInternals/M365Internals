let cmdletMapping = [];
const captureLimit = 200;
const capturedRequests = [];
let discardedRequests = 0;
const compiledMappingCache = new WeakMap();
const fallbackCmdlet = 'Invoke-M365AdminRestMethod';
let trackedPrefixes = null;
let captureFiltersFailed = false;
const captureState = document.getElementById('capture-state');
const actionStatus = document.getElementById('action-status');
const clearButton = document.getElementById('clear-btn');
const saveButton = document.getElementById('save-btn');

fetch('CmdletApiMapping.json')
    .then((response) => response.json())
    .then((data) => {
        cmdletMapping = data;
    })
    .catch((error) => console.error('Failed to load mapping', error));

fetch('TrackedRequestPrefixes.json')
    .then((response) => response.json())
    .then((data) => {
        if (!Array.isArray(data) || data.length === 0) {
            throw new Error('No request filters were found.');
        }
        trackedPrefixes = data;
        updateCaptureState();
    })
    .catch((error) => {
        captureFiltersFailed = true;
        updateCaptureState();
        console.error('Failed to load tracked request prefixes', error);
    });

addDisclaimerToUI();
registerCookieCopyButton('copy-rootauth-btn', 'RootAuthToken', 'Copy RootAuthToken');
registerCookieCopyButton('copy-spaauth-btn', 'SPAAuthCookie', 'Copy SPAAuthCookie');
registerCookieCopyButton('copy-oidcauth-btn', 'OIDCAuthCookie', 'Copy OIDCAuthCookie');
registerCookieCopyButton('copy-ajax-btn', 's.AjaxSessionKey', 'Copy s.AjaxSessionKey');
registerCookieCopyButton('copy-routekey-btn', 'x-portal-routekey', 'Copy x-portal-routekey');

chrome.devtools.network.onRequestFinished.addListener((request) => {
    if (!shouldCaptureRequest(request.request.url)) {
        return;
    }

    processRequest(request);
});

function shouldCaptureRequest(requestUrl) {
    try {
        const url = new URL(requestUrl);
        if (url.hostname !== 'admin.cloud.microsoft') {
            return false;
        }

        const requestPath = url.pathname + url.search;
        if (!Array.isArray(trackedPrefixes) || trackedPrefixes.length === 0) {
            return false;
        }

        return trackedPrefixes.some((prefix) => requestPath.startsWith(prefix));
    } catch (error) {
        console.error('Failed to inspect request URL', error);
        return false;
    }
}

function processRequest(request) {
    const headers = {};
    if (request.request.headers) {
        request.request.headers.forEach((header) => {
            headers[header.name.toLowerCase()] = header.value;
        });
    }

    const postData = new URL(request.request.url).protocol === 'https:'
        ? request.request.postData
        : undefined;

    const requestData = {
        method: request.request.method,
        url: request.request.url,
        path: getDisplayPath(request.request.url),
        headers,
        ...readRequestBody(postData, headers['content-type']),
        timestamp: new Date().toISOString()
    };

    Object.assign(requestData, findCmdletMatch(requestData));

    addRequestToUI(requestData);
}

function readRequestBody(postData, contentTypeHeader) {
    const contentType = contentTypeHeader || postData?.mimeType;
    const mediaType = contentType?.split(';', 1)[0].trim().toLowerCase();
    const urlEncoded = mediaType === 'application/x-www-form-urlencoded';

    if (mediaType === 'multipart/form-data') {
        const bodyAvailable = typeof postData?.text === 'string';
        return { body: bodyAvailable ? postData.text : null, bodyAvailable, formContentType: mediaType };
    }

    if (typeof postData?.text === 'string') {
        if (urlEncoded) {
            return { body: postData.text, bodyAvailable: true, formContentType: mediaType };
        }

        try {
            return { body: JSON.parse(postData.text), bodyAvailable: true, rawBody: postData.text, mediaType };
        } catch {
            return { body: postData.text, bodyAvailable: true, mediaType };
        }
    }

    const params = postData?.params;
    if (!urlEncoded || !Array.isArray(params) || params.length === 0) {
        return { body: null, bodyAvailable: false };
    }

    const form = new URLSearchParams();
    for (const param of params) {
        if (typeof param?.name !== 'string' || typeof param.value !== 'string'
            || 'fileName' in param || 'contentType' in param) {
            return { body: null, bodyAvailable: false };
        }
        form.append(param.name, param.value);
    }

    return { body: form.toString(), bodyAvailable: true, formContentType: mediaType };
}

function getDisplayPath(requestUrl) {
    const url = new URL(requestUrl);
    return url.pathname + url.search;
}

// Keep these fixed payloads aligned with Get-M365AdminSearchSetting and Get-M365AdminUserSetting.
const firstRunExperience = [
    'SearchHomepageBannerFirstTime',
    'SearchHomepageBannerReturning',
    'SearchHomepageLearningFeedback',
    'SearchHomepageAnalyticsFirstTime',
    'SearchHomepageAnalyticsReturning'
];
const listUsers = {
    ListAction: -1, SortDirection: 0, SortPropertyName: 'DisplayName', ListContext: null,
    SearchText: '', SelectedView: null, SelectedViewType: null, ServerContext: null
};

function matchesSettingPost(name, { body, formContentType, mediaType }) {
    if (name === 'fixed:TokenWithExpiry') {
        // The cmdlet prepends "=" verbatim. Preserve encoding and reject additional fields.
        return formContentType === 'application/x-www-form-urlencoded'
            && typeof body === 'string' && /^=[^&]+$/.test(body);
    }
    if (formContentType || (mediaType && mediaType !== 'application/json')) {
        return false;
    }
    if (name === 'fixed:FirstRunExperience') {
        return Array.isArray(body) && body.length === firstRunExperience.length
            && firstRunExperience.every((value, index) => body[index] === value);
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
        return false;
    }

    const count = Object.keys(body).length;
    switch (name) {
        case 'fixed:Qnas':
            return count === 2 && typeof body.ServiceType === 'string' && body.ServiceType.length > 0
                && typeof body.Filter === 'string' && body.Filter.length > 0;
        case 'fixed:ContextualAlerts':
            return count === 0;
        case 'fixed:ListUsers':
            return count === Object.keys(listUsers).length
                && Object.entries(listUsers).every(([key, value]) => body[key] === value);
        // Roles derives PrincipalId from the replay session, even for an empty capture.
        default:
            return false;
    }
}

// Get-M365AdminEnhancedRestoreStatus uses these IDs to interpret the filtered counts.
const restoreCountRequests = ['Site', 'Drive', 'Mailbox'].map(unit => ({
    id: 'GetOffboarding' + unit + 'ProtectionUnits',
    url: 'solutions/backupRestore/protectionUnits/microsoft.graph.' + unit.toLowerCase()
        + 'ProtectionUnit/$count?$filter=offboardRequestedDateTime gt 0001-01-01'
}));

function matchesRestoreBatch({ body, formContentType, mediaType }) {
    if (formContentType || (mediaType && mediaType !== 'application/json')
        || !Array.isArray(body?.requests) || Object.keys(body).length !== 1
        || body.requests.length !== restoreCountRequests.length) {
        return false;
    }

    return restoreCountRequests.every(expected => body.requests.some(request =>
        request?.id === expected.id && request.method === 'GET' && Object.keys(request).length === 3
        && typeof request.url === 'string' && request.url.replaceAll('%20', ' ') === expected.url));
}

function findCmdletMatch(data) {
    const fallback = {
        cmdlet: fallbackCmdlet,
        parameters: null,
        switchParameters: new Set(),
        routeParams: {}
    };
    let pathWithSearch;
    try {
        pathWithSearch = getDisplayPath(data.url);
    } catch {
        return fallback;
    }
    const bodyText = getBodyText(data.body);
    const method = data.method.toUpperCase();

    for (const map of cmdletMapping) {
        if ((map.Method || 'GET').toUpperCase() !== method) {
            continue;
        }

        const bindings = matchMapping(compileMapping(map), data.url, pathWithSearch);
        if (!bindings) {
            continue;
        }

        if (Array.isArray(map.MatchBodyIncludes) && !map.MatchBodyIncludes.every((fragment) => bodyText.includes(fragment))) {
            continue;
        }

        if (map.Cmdlet === 'Get-M365AdminEnhancedRestoreStatus'
            && (data.url !== map.ApiUri || !matchesRestoreBatch(data))) {
            continue;
        }

        if (method === 'POST' && ['Get-M365AdminSearchSetting', 'Get-M365AdminUserSetting'].includes(map.Cmdlet)
            && !matchesSettingPost(map.Parameters?.Name, data)) {
            continue;
        }

        if (map.Cmdlet === 'Get-M365AdminGroup' && method === 'POST') {
            const body = data.body;
            if (!body || typeof body !== 'object' || Array.isArray(body) || Object.keys(body).length !== 5
                || body.GroupTypes !== null || body.SearchString !== '' || body.SortDirection !== 0 || body.SortField !== 'GroupName'
                || (body.PageToken !== null && (typeof body.PageToken !== 'string' || body.PageToken.length === 0))) {
                continue;
            }
        }

        return {
            cmdlet: map.Cmdlet,
            parameters: map.Parameters || null,
            switchParameters: new Set(map.SwitchParameters || []),
            ...bindings
        };
    }

    return fallback;
}

function compileMapping(map) {
    // Bindings can differ even when two entries share a method and URI.
    if (compiledMappingCache.has(map)) {
        return compiledMappingCache.get(map);
    }

    const queryBindingKeys = new Set(Object.values(map.Parameters || {})
        .filter(source => source.startsWith('query:')).map(source => source.slice(6).toLowerCase()));

    // URL.pathname encodes braces. Only opt in full, explicitly bound GET segments
    // on bare templates. Match the original URL before URL can fold dot segments.
    const route = /^(https:\/\/admin\.cloud\.microsoft\/[^{}?#]*\/)\{(ProductId|StreamId)\}(\/[^{}?#]+)$/.exec(map.ApiUri);
    if (route && (map.Method || 'GET').toUpperCase() === 'GET' && map.Parameters?.[route[2]] === 'route:' + route[2]) {
        const [, prefix, routeName, suffix] = route;
        const compiled = {
            routeName,
            regex: new RegExp('^' + escapeRegex(prefix) + '([^/?#]+)' +
                escapeRegex(suffix).replaceAll("'", "(?:'|%27)") + '(?:\\?([^#]+))?$'),
            optionalKeys: queryBindingKeys
        };
        compiledMappingCache.set(map, compiled);
        return compiled;
    }

    const mappingUrl = new URL(map.ApiUri);
    const mappingPath = mappingUrl.pathname + mappingUrl.search;
    const placeholderNames = [];
    const regexText = '^' + escapeRegex(mappingPath).replace(/\\\{([^}]+)\\\}/g, (_, name) => {
        placeholderNames.push(name);
        return '([^&?#]+)';
    }) + '$';

    const queryKeys = mappingUrl.search.slice(1).split('&').map(getQueryKey);
    const canReorderQuery = queryKeys.length > 1
        && queryKeys.every((key) => key && !/[{}]/.test(key))
        && new Set(queryKeys).size === queryKeys.length;

    const compiled = {
        queryKeys: canReorderQuery ? queryKeys : null,
        requiredQueryKeys: queryBindingKeys,
        regex: new RegExp(regexText, 'i'),
        placeholderNames
    };
    compiledMappingCache.set(map, compiled);
    return compiled;
}

function matchMapping(compiled, url, pathWithSearch) {
    try {
        if (compiled.routeName) {
            return matchStringRoute(compiled, url);
        }

        const match = compiled.regex.exec(pathWithSearch) || matchReorderedQuery(compiled, pathWithSearch);
        if (!match) {
            return null;
        }
        const routeParams = {};
        compiled.placeholderNames.forEach((name, index) => {
            routeParams[name] = normalizeScalarValue(decodeURIComponent(match[index + 1]));
        });

        const queryParams = new Map();
        if (compiled.requiredQueryKeys.size > 0) {
            for (const [name, value] of new URL(url).searchParams) {
                const key = name.toLowerCase();
                if (!compiled.requiredQueryKeys.has(key)) {
                    continue;
                }
                if (queryParams.has(key) || !value.trim()) {
                    return null;
                }
                queryParams.set(key, normalizeScalarValue(value));
            }
            if (queryParams.size !== compiled.requiredQueryKeys.size) {
                return null;
            }
        }
        return { routeParams, queryParams };
    } catch (error) {
        if (error instanceof URIError) {
            return null;
        }
        throw error;
    }
}

function matchStringRoute(compiled, url) {
    const match = compiled.regex.exec(url);
    if (!match) {
        return null;
    }

    // Mirror ProductId and StreamId validation in the billing and security getters.
    const id = decodeURIComponent(match[1]);
    if (!id || id !== id.trim() || id === '.' || id === '..' || /[/\\%?#\p{Cc}]/u.test(id)) {
        return null;
    }

    // Decode strictly once. URLSearchParams silently repairs malformed input.
    const queryParams = new Map();
    for (const pair of match[2]?.split('&') || []) {
        const separator = pair.indexOf('=');
        if (separator <= 0) {
            return null;
        }
        const key = decodeURIComponent(pair.slice(0, separator).replaceAll('+', ' ')).toLowerCase();
        const value = decodeURIComponent(pair.slice(separator + 1).replaceAll('+', ' '));
        if (!compiled.optionalKeys.has(key) || queryParams.has(key) || !value.trim() || /\p{Cc}/u.test(value)) {
            return null;
        }
        queryParams.set(key, value);
    }

    return { routeParams: { [compiled.routeName]: id }, queryParams };
}

function matchReorderedQuery(compiled, pathWithSearch) {
    const queryStart = pathWithSearch.indexOf('?');
    if (!compiled.queryKeys || queryStart === -1) {
        return null;
    }

    const pairs = pathWithSearch.slice(queryStart + 1).split('&');
    if (pairs.length !== compiled.queryKeys.length) {
        return null;
    }

    const pairsByKey = new Map(pairs.map((pair) => [getQueryKey(pair), pair]));
    if (!compiled.queryKeys.every((key) => pairsByKey.has(key))) {
        return null;
    }

    // Keep the raw pairs and restore template order for literal checks and placeholder captures.
    const orderedQuery = compiled.queryKeys.map((key) => pairsByKey.get(key)).join('&');
    return compiled.regex.exec(pathWithSearch.slice(0, queryStart + 1) + orderedQuery);
}

function getQueryKey(pair) {
    return pair.split('=', 1)[0].toLowerCase();
}

function escapeRegex(value) {
    return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function getBodyText(body) {
    if (body === null || body === undefined) {
        return '';
    }

    return typeof body === 'string' ? body : JSON.stringify(body);
}

function resolveValue(data, sourcePath) {
    if (!sourcePath) {
        return undefined;
    }

    if (sourcePath.startsWith('fixed:')) {
        return normalizeScalarValue(sourcePath.substring(6));
    }

    if (sourcePath === 'form:TokenAudience') {
        return data.body.slice(1);
    }

    if (sourcePath.startsWith('header:')) {
        const headerName = sourcePath.substring(7).toLowerCase();
        return normalizeScalarValue(data.headers ? data.headers[headerName] : undefined);
    }

    if (sourcePath.startsWith('query:')) {
        return data.queryParams?.get(sourcePath.slice(6).toLowerCase());
    }

    if (sourcePath.startsWith('route:')) {
        const routeName = sourcePath.substring(6);
        return data.routeParams ? data.routeParams[routeName] : undefined;
    }

    const parts = sourcePath.split('.');
    let current = data;

    for (const part of parts) {
        if (current === null || current === undefined) {
            return undefined;
        }

        current = current[part];
    }

    return sourcePath.startsWith('body.') ? current : normalizeScalarValue(current);
}

function normalizeScalarValue(value) {
    if (typeof value !== 'string') {
        return value;
    }

    const trimmedValue = value.trim();
    if (/^true$/i.test(trimmedValue)) {
        return true;
    }
    if (/^false$/i.test(trimmedValue)) {
        return false;
    }
    if (/^-?\d+$/.test(trimmedValue)) {
        return Number(trimmedValue);
    }

    return value;
}

function addRequestToUI(data) {
    const list = document.getElementById('request-list');
    const item = document.createElement('div');
    item.className = 'request-item';

    const summary = document.createElement('button');
    summary.type = 'button';
    summary.className = 'request-summary';
    summary.setAttribute('aria-expanded', 'false');

    const methodSpan = document.createElement('span');
    methodSpan.className = `method ${data.method}`;
    methodSpan.textContent = data.method;
    summary.appendChild(methodSpan);

    const labelSpan = document.createElement('span');
    labelSpan.className = 'cmdlet';
    labelSpan.textContent = data.cmdlet;
    summary.appendChild(labelSpan);

    const urlSpan = document.createElement('span');
    urlSpan.className = 'url';
    urlSpan.textContent = data.path;
    summary.appendChild(urlSpan);

    const details = document.createElement('div');
    details.className = 'details';

    const psCode = generatePowerShellCode(data);
    const canCopy = data.cmdlet !== fallbackCmdlet || data.formContentType !== 'multipart/form-data';

    const copyBtn = document.createElement('button');
    copyBtn.className = 'copy-btn';
    copyBtn.textContent = 'Copy PowerShell';
    copyBtn.disabled = !canCopy;

    const codeDiv = document.createElement('div');
    codeDiv.style.marginBottom = '10px';
    codeDiv.style.color = '#9cdcfe';
    codeDiv.style.whiteSpace = 'pre-wrap';
    codeDiv.textContent = psCode;

    const timestampDiv = document.createElement('div');
    timestampDiv.style.color = '#808080';
    timestampDiv.textContent = `# Captured: ${data.timestamp}`;

    const urlDiv = document.createElement('div');
    urlDiv.style.color = '#6a9955';
    urlDiv.textContent = `# Full URL: ${data.url}`;

    details.appendChild(copyBtn);
    details.appendChild(codeDiv);
    details.appendChild(timestampDiv);
    details.appendChild(urlDiv);

    const bodyDiv = document.createElement('div');
    bodyDiv.style.marginTop = '5px';
    bodyDiv.style.color = '#6a9955';
    bodyDiv.style.whiteSpace = 'pre-wrap';
    bodyDiv.textContent = data.bodyAvailable
        ? `# Request Payload: ${typeof data.body === 'string' ? data.body : JSON.stringify(data.body, null, 2)}`
        : ['GET', 'HEAD'].includes(data.method)
            ? '# No request body captured'
            : '# Request Payload unavailable';
    details.appendChild(bodyDiv);

    summary.addEventListener('click', () => {
        summary.setAttribute('aria-expanded', String(details.classList.toggle('open')));
    });

    copyBtn.addEventListener('click', (event) => {
        event.stopPropagation();
        copyToClipboard(psCode, 'select and copy the PowerShell text manually.');
    });

    item.appendChild(summary);
    item.appendChild(details);
    if (capturedRequests.length === captureLimit) {
        capturedRequests.shift();
        // The disclaimer is the first child, followed by captures in arrival order.
        list.children[1].remove();
        discardedRequests++;
    }
    capturedRequests.push(data);
    list.appendChild(item);
    updateCaptureState();
}

function generatePowerShellCode(data) {
    if (data.cmdlet !== fallbackCmdlet) {
        let code = `# ${data.cmdlet}\n${data.cmdlet}`;

        if (data.parameters) {
            for (const [paramName, sourcePath] of Object.entries(data.parameters)) {
                const value = resolveValue(data, sourcePath);
                if (value === undefined || value === null) {
                    continue;
                }

                if (data.switchParameters.has(paramName)) {
                    if (value) {
                        code += ` -${paramName}`;
                    }
                    continue;
                }

                code += ` -${paramName} ${formatPowerShellValue(value)}`;
            }
        }

        return code;
    }

    const url = new URL(data.url);
    const commandTargetName = url.hostname === 'admin.cloud.microsoft' ? 'Path' : 'Uri';
    const commandTargetValue = commandTargetName === 'Path' ? url.pathname + url.search : data.url;
    const commandPrefix = `${fallbackCmdlet} -${commandTargetName} ${formatPowerShellValue(commandTargetValue)} -Method ${formatPowerShellValue(data.method)}`;
    const lines = [
        `# ${fallbackCmdlet}`,
        '# No native M365Internals cmdlet mapping found for this request.'
    ];

    if (url.pathname.startsWith('/fd/msgraph/')) {
        lines.push('# Captured Graph proxy requests often require the originating admin page headers.');
    }

    if (data.formContentType === 'multipart/form-data') {
        lines.push('# Request replay unavailable: multipart/form-data is unsupported.');
        return lines.join('\n');
    }

    // Preserve captured JSON spelling (including quoted scalars and null) when available.
    const body = typeof data.rawBody === 'string' ? data.rawBody : data.body;
    if (body !== null && body !== undefined) {
        const text = typeof body === 'string' ? body : JSON.stringify(body, null, 2);
        lines.push(`$Body = ${formatPowerShellValue(text)}`);
        const contentType = data.formContentType || data.mediaType;
        const contentTypeArgument = contentType && contentType !== 'application/json'
            ? ` -ContentType ${formatPowerShellValue(contentType)}`
            : '';
        lines.push(`${commandPrefix}${contentTypeArgument} -Body $Body`);
    } else {
        if (!['GET', 'HEAD'].includes(data.method)) {
            lines.push('# No request body was captured. Check whether this command needs a body.');
        }
        lines.push(commandPrefix);
    }

    return lines.join('\n');
}

function formatPowerShellValue(value) {
    if (value === null || value === undefined) {
        return '$null';
    }

    if (typeof value === 'boolean') {
        return value ? '$true' : '$false';
    }

    if (typeof value === 'number') {
        return String(value);
    }

    return `'${escapeForSingleQuotedPowerShellString(String(value))}'`;
}

function escapeForSingleQuotedPowerShellString(value) {
    return String(value).replace(/['\u2018-\u201B]/g, (quote) => quote + quote);
}

function addDisclaimerToUI() {
    const list = document.getElementById('request-list');
    const item = document.createElement('div');
    item.className = 'request-item';
    item.style.borderColor = '#007acc';

    const summary = document.createElement('div');
    summary.className = 'request-summary';
    summary.style.backgroundColor = '#1e2e3e';
    summary.style.cursor = 'default';

    const iconSpan = document.createElement('span');
    iconSpan.textContent = 'i';
    iconSpan.style.marginRight = '10px';
    iconSpan.style.color = '#007acc';
    summary.appendChild(iconSpan);

    const titleSpan = document.createElement('span');
    titleSpan.textContent = 'M365Ray maps captured admin.cloud.microsoft requests to M365Internals cmdlets when possible and falls back to Invoke-M365AdminRestMethod otherwise. Verify generated code before running it.';
    titleSpan.style.color = '#cccccc';
    titleSpan.style.fontSize = '11px';
    summary.appendChild(titleSpan);

    item.appendChild(summary);
    if (list.firstChild) {
        list.insertBefore(item, list.firstChild);
    } else {
        list.appendChild(item);
    }
}

function updateCaptureState() {
    const count = capturedRequests.length;
    clearButton.disabled = count === 0;
    saveButton.disabled = count === 0;
    if (captureFiltersFailed) {
        captureState.textContent = 'Request filters could not load. Close and reopen DevTools to try again.';
    } else if (count > 0) {
        captureState.textContent = `${count} captured request${count === 1 ? '' : 's'}`;
        if (discardedRequests > 0) {
            captureState.textContent = `Showing the latest ${count} requests. ${discardedRequests} older request${discardedRequests === 1 ? '' : 's'} discarded.`;
        }
    } else {
        captureState.textContent = 'No requests captured yet. Use the Microsoft 365 admin center in the inspected tab.';
    }
}

clearButton.addEventListener('click', () => {
    capturedRequests.length = 0;
    discardedRequests = 0;
    document.getElementById('request-list').innerHTML = '';
    addDisclaimerToUI();
    updateCaptureState();
    actionStatus.textContent = 'Requests cleared.';
    captureState.tabIndex = -1;
    captureState.focus();
});

saveButton.addEventListener('click', () => {
    let scriptContent = '# M365Ray Generated Script\n';
    scriptContent += '# Best-effort mapping based on the current M365Internals cmdlet catalog.\n';
    scriptContent += '# Review the generated code and authentication context before running it.\n\n';

    capturedRequests.forEach((request) => {
        scriptContent += generatePowerShellCode(request) + '\n\n';
    });

    const blob = new Blob([scriptContent], { type: 'text/plain' });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = 'M365Ray-Script.ps1.txt';
    anchor.click();
    URL.revokeObjectURL(url);
    actionStatus.textContent = 'Script download started.';
});

document.getElementById('danger-zone-toggle').addEventListener('click', (event) => {
    const button = event.currentTarget;
    if (button.textContent.includes('Danger Zone')) {
        button.textContent = 'I understand the security risks';
        button.style.backgroundColor = '#ce9178';
        button.style.color = '#1e1e1e';
        return;
    }

    document.getElementById('danger-zone-content').style.display = 'flex';
    addDangerZoneInfoToUI();
    button.style.display = 'none';
});

function addDangerZoneInfoToUI() {
    const list = document.getElementById('request-list');
    const item = document.createElement('div');
    item.className = 'request-item';
    item.style.borderColor = '#ce9178';

    const summary = document.createElement('div');
    summary.className = 'request-summary';
    summary.style.backgroundColor = '#3e2d2d';

    const iconSpan = document.createElement('span');
    iconSpan.textContent = '!';
    iconSpan.style.marginRight = '10px';
    iconSpan.style.color = '#ce9178';
    summary.appendChild(iconSpan);

    const titleSpan = document.createElement('span');
    titleSpan.textContent = 'Setup M365Internals with captured admin portal cookies';
    titleSpan.style.fontWeight = 'bold';
    titleSpan.style.color = '#ce9178';
    summary.appendChild(titleSpan);

    const details = document.createElement('div');
    details.className = 'details open';

    const codeBlock = document.createElement('div');
    codeBlock.style.color = '#dcdcaa';
    codeBlock.style.whiteSpace = 'pre-wrap';
    codeBlock.style.marginBottom = '10px';
    codeBlock.textContent = `Import-Module M365Internals.psd1\n$RootAuthToken = Read-Host -Prompt "Paste the RootAuthToken cookie value"\n$SPAAuthCookie = Read-Host -Prompt "Paste the SPAAuthCookie cookie value"\n$OIDCAuthCookie = Read-Host -Prompt "Paste the OIDCAuthCookie cookie value"\n$AjaxSessionKey = Read-Host -Prompt "Paste the s.AjaxSessionKey cookie value"\nConnect-M365Portal -RootAuthToken $RootAuthToken -SPAAuthCookie $SPAAuthCookie -OIDCAuthCookie $OIDCAuthCookie -AjaxSessionKey $AjaxSessionKey`;

    const copyBtn = document.createElement('button');
    copyBtn.className = 'copy-btn';
    copyBtn.textContent = 'Copy Code';
    copyBtn.addEventListener('click', (event) => {
        event.stopPropagation();
        copyToClipboard(codeBlock.textContent, 'select and copy the PowerShell text manually.');
    });

    details.appendChild(copyBtn);
    details.appendChild(codeBlock);

    summary.addEventListener('click', () => {
        details.classList.toggle('open');
    });

    item.appendChild(summary);
    item.appendChild(details);
    list.insertBefore(item, list.firstChild);
}

function registerCookieCopyButton(buttonId, cookieName, defaultLabel) {
    const button = document.getElementById(buttonId);
    if (!button) {
        return;
    }

    button.addEventListener('click', () => {
        chrome.runtime.sendMessage({ type: 'GET_COOKIE', cookieName }, (response) => {
            if (response && response.success) {
                copyToClipboard(response.value, 'try copying again from the panel.');
            } else {
                actionStatus.textContent = `${defaultLabel.replace(/^Copy /, '')} was unavailable.`;
            }
        });
    });
}

async function copyToClipboard(text, recovery) {
    try {
        if (!navigator.clipboard?.writeText) {
            throw new Error('Clipboard API unavailable.');
        }
        await navigator.clipboard.writeText(text);
        actionStatus.textContent = 'Copied to clipboard.';
        return;
    } catch {
        // Some DevTools contexts require the legacy clipboard API.
    }

    const previousFocus = document.activeElement;
    const textArea = document.createElement('textarea');
    textArea.value = text;
    textArea.readOnly = true;
    textArea.style.position = 'fixed';
    textArea.style.opacity = '0';
    document.body.appendChild(textArea);
    let copied = false;
    try {
        textArea.select();
        copied = document.execCommand('copy');
    } catch {
        // Report rejection or an unsupported command as a failed copy.
    } finally {
        textArea.remove();
        previousFocus?.focus();
    }

    actionStatus.textContent = copied ? 'Copied to clipboard.' : `Could not copy. Please ${recovery}`;
}
