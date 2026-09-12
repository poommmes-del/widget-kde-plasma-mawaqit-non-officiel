.pragma library

const XHR_TIMEOUT_MS = 8000
const DEFAULT_HEADERS = { "Accept": "application/json" }

function applyHeaders(xhr, options) {
    const headers = Object.assign({}, DEFAULT_HEADERS, (options && options.headers) || {})
    for (const k in headers) {
        try { xhr.setRequestHeader(k, headers[k]) } catch (e) {}
    }
}

// Estimation du poids en octets UTF-8 d'une chaîne JS (UTF-16).
// Un .length UTF-16 est une borne INSUFFISANTE pour du contenu multi-octets
// ("é" = 1 unité UTF-16, 2 octets UTF-8) : on compte les octets exactement,
// ce qui reste O(n) sans allocation.
function utf8ByteLength(s) {
    let n = 0
    for (let i = 0; i < s.length; i++) {
        const c = s.charCodeAt(i)
        if (c < 0x80) n += 1
        else if (c < 0x800) n += 2
        else if (c >= 0xD800 && c <= 0xDBFF) { n += 4; i++ } // paire de surrogates
        else n += 3
    }
    return n
}

// httpGetAsync — XHR GET à settlement unique (F-01/F-02/F-11).
//
// Machine à états : pending → success | error | timeout | aborted | too-large.
// EXACTEMENT UN callback terminal (onSuccess ou onError), toujours :
// tout événement ultérieur (DONE post-abort, timeout après réponse…) est
// ignoré grâce au drapeau `settled`. Sur chaque chemin terminal on détache
// les handlers XHR (F-18) et on ne conserve aucune référence de réponse.
//
// options.maxResponseBytes (0 = pas de cap, F-07) :
//   - header Content-Length > cap → abort immédiat à HEADERS_RECEIVED ;
//   - onprogress position/loaded > cap → abort ;
//   - contrôle final sur le poids UTF-8 estimé de responseText.
//
// err.kind : "timeout" | "aborted" | "network" | "http" | "too-large".
// abort(reason) accepte une raison optionnelle : TimeoutTimer passe
// "timeout" à l'expiration, un abandon explicatif (changement de mosquée)
// reste "aborted".
function httpGetAsync(url, onSuccess, onError, options) {
    const xhr = new XMLHttpRequest()
    const timeoutMs = (options && options.timeoutMs) || XHR_TIMEOUT_MS
    const onTimeoutOption = options && options.onTimeout
    const maxBytes = (options && options.maxResponseBytes) || 0
    let settled = false

    xhr.open("GET", url)
    xhr.timeout = timeoutMs
    applyHeaders(xhr, options)

    function detach() {
        try { xhr.onreadystatechange = null } catch (e) {}
        try { xhr.ontimeout = null } catch (e) {}
        try { xhr.onprogress = null } catch (e) {}
    }

    function fail(kind, message, httpStatus) {
        if (settled) return
        settled = true
        detach()
        if (!onError) return
        const err = new Error(message)
        err.kind = kind
        if (httpStatus !== undefined) err.httpStatus = httpStatus
        onError(err)
    }

    function failTooLarge() {
        const wasSettled = settled
        fail("too-large", "response too large")
        if (!wasSettled) { try { xhr.abort() } catch (e) {} }
    }

    xhr.ontimeout = function() {
        if (settled) return
        if (onTimeoutOption) { try { onTimeoutOption() } catch (e) {} }
        fail("timeout", "timeout")
    }

    xhr.onprogress = function(ev) {
        if (settled || maxBytes <= 0) return
        const pos = ev ? (ev.position !== undefined ? ev.position : ev.loaded) : undefined
        if (pos !== undefined && pos > maxBytes) failTooLarge()
    }

    xhr.onreadystatechange = function() {
        if (settled) return
        // Contrôle Content-Length dès HEADERS_RECEIVED : abort avant bufferisation.
        if (maxBytes > 0 && xhr.readyState >= 2) {
            let contentLength = 0
            try { contentLength = parseInt(xhr.getResponseHeader("Content-Length"), 10) } catch (e) {}
            if (contentLength > maxBytes) { failTooLarge(); return }
        }
        if (xhr.readyState !== XMLHttpRequest.DONE) return
        if (xhr.status === 0) { fail("network", "network"); return }
        if (xhr.status < 200 || xhr.status >= 300) {
            // Status numérique exposé pour la classification retryable
            // (Logic.isRetryableHttpStatus) côté PrayerFetcher.
            fail("http", "http " + xhr.status, xhr.status)
            return
        }
        const text = xhr.responseText || ""
        if (maxBytes > 0 && utf8ByteLength(text) > maxBytes) { failTooLarge(); return }
        if (settled) return
        settled = true
        detach()
        if (onSuccess) onSuccess({ status: xhr.status, responseText: text })
    }

    function abort(reason) {
        if (settled) return
        const kind = reason || "aborted"
        fail(kind, kind)
        try { xhr.abort() } catch (e) {}
    }

    xhr.send()
    return { abort: abort, xhr: xhr }
}

// Variante promesse de httpGetAsync (mêmes contrats : settlement unique,
// err.kind, maxResponseBytes). `.abort()` rejette la promesse une seule fois.
function httpGet(url, options) {
    let deferredResolve = null
    let deferredReject = null
    const promise = new Promise((resolve, reject) => {
        deferredResolve = resolve
        deferredReject = reject
    })
    const handle = httpGetAsync(url,
        function(result) { deferredResolve(result) },
        function(err) { deferredReject(err) },
        options
    )
    promise.abort = function() { handle.abort() }
    return promise
}
