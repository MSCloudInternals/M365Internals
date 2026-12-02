chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (message.type === 'GET_REQUEST_BODY') {
        // The DevTools HAR entry has no dependable shared ID with webRequest.
        sendResponse({ success: false, error: 'Request body unavailable' });
        return true;
    }

    if (message.type === 'GET_COOKIE') {
        const cookieApi = typeof browser !== 'undefined' ? browser.cookies : chrome.cookies;
        cookieApi.getAll({ domain: 'admin.cloud.microsoft', name: message.cookieName })
            .then((cookies) => {
                const cookie = cookies.find((entry) => entry.name === message.cookieName) || cookies[0];
                if (cookie) {
                    sendResponse({ success: true, value: cookie.value });
                } else {
                    sendResponse({ success: false, error: 'Cookie not found' });
                }
            })
            .catch((error) => {
                sendResponse({ success: false, error: error.message });
            });
        return true;
    }
});

console.log('M365Ray Firefox background initialized');
