.pragma library

const XHR_TIMEOUT_MS = 8000
const DEFAULT_HEADERS = { "Accept": "application/json" }

function applyHeaders(xhr, options) {
    const headers = Object.assign({}, DEFAULT_HEADERS, (options && options.headers) || {})
    for (const k in headers) {
        try { xhr.setRequestHeader(k, headers[k]) } catch (e) {}
    }
}

function httpGet(url, options) {
    const xhr = new XMLHttpRequest()
    const timeoutMs = (options && options.timeoutMs) || XHR_TIMEOUT_MS
    const onTimeout = options && options.onTimeout
    let timedOut = false

    xhr.open("GET", url)
    xhr.timeout = timeoutMs
    xhr.ontimeout = function() {
        timedOut = true
        if (onTimeout) onTimeout()
    }
    applyHeaders(xhr, options)

    let aborted = false
    let settled = false
    let deferredReject = null
    const promise = new Promise((resolve, reject) => {
        deferredReject = reject
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            if (aborted || settled) return
            settled = true
            if (timedOut) { reject(new Error("timeout")); return }
            if (xhr.status === 0) { reject(new Error("network")); return }
            if (xhr.status < 200 || xhr.status >= 300) {
                const httpErr = new Error("http " + xhr.status)
                httpErr.httpStatus = xhr.status
                reject(httpErr); return
            }
            resolve({ status: xhr.status, responseText: xhr.responseText })
        }
    })
    promise.abort = function() {
        if (aborted) return
        aborted = true
        try { xhr.abort() } catch (e) {}
        // Fire reject pour libérer les callers en attente (cleanup, retry reset).
        if (!settled && deferredReject) { settled = true; deferredReject(new Error("aborted")) }
    }
    xhr.send()
    return promise
}

function httpGetAsync(url, onSuccess, onError, options) {
    const xhr = new XMLHttpRequest()
    const timeoutMs = (options && options.timeoutMs) || XHR_TIMEOUT_MS
    const onTimeout = options && options.onTimeout
    let timedOut = false
    let aborted = false
    let settled = false

    xhr.open("GET", url)
    xhr.timeout = timeoutMs
    xhr.ontimeout = function() {
        timedOut = true
        if (onTimeout) onTimeout()
    }
    applyHeaders(xhr, options)

    function abort() {
        if (aborted) return
        aborted = true
        try { xhr.abort() } catch (e) {}
        // Notifier le caller (cohérent avec les autres error paths).
        if (!settled && onError) { settled = true; onError(new Error("aborted")) }
    }

    xhr.onreadystatechange = function() {
        if (xhr.readyState !== XMLHttpRequest.DONE) return
        if (aborted || settled) return
        settled = true
        if (timedOut) return
        if (xhr.status === 0) { if (onError) onError(new Error("network")); return }
        if (xhr.status < 200 || xhr.status >= 300) {
            if (onError) {
                const httpErr = new Error("http " + xhr.status)
                // Status numérique exposé pour la classification retryable
                // (Logic.isRetryableHttpStatus) côté PrayerFetcher.
                httpErr.httpStatus = xhr.status
                onError(httpErr)
            }
            return
        }
        if (onSuccess) onSuccess({ status: xhr.status, responseText: xhr.responseText })
    }
    xhr.send()
    return { abort: abort, xhr: xhr }
}
