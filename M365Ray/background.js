chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (message.type === 'GET_REQUEST_BODY') {
        // The DevTools HAR entry has no dependable shared ID with webRequest.
        sendResponse({ success: false, error: 'Request body unavailable' });
        return true;
    }

    if (message.type === 'GET_COOKIE') {
        chrome.cookies.getAll(
            {
                domain: 'admin.cloud.microsoft',
                name: message.cookieName
            },
            (cookies) => {
                if (chrome.runtime.lastError) {
                    sendResponse({ success: false, error: chrome.runtime.lastError.message });
                    return;
                }

                const cookie = cookies.find((entry) => entry.name === message.cookieName) || cookies[0];
                if (cookie) {
                    sendResponse({ success: true, value: cookie.value });
                } else {
                    sendResponse({ success: false, error: 'Cookie not found' });
                }
            }
        );
        return true;
    }
});

console.log('M365Ray background service worker initialized');
