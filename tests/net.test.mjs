// Tests for the HTTP layer (contents/code/net.js).
// Mocks XMLHttpRequest to drive the promise/callback flow deterministically.

import assert from "node:assert/strict"
import fs from "node:fs"
import vm from "node:vm"
import netPath from "node:path"
import url from "node:url"

const __dirname = url.fileURLToPath(new URL(".", import.meta.url))
const netSource = fs.readFileSync(
    netPath.join(__dirname, "../contents/code/net.js"),
    "utf8"
).replace(/^\.pragma library\s*/m, "")

let passed = 0

function makeFakeXhr() {
    let onreadystatechange = null
    let ontimeout = null
    let onprogress = null
    const xhr = {
        open: function(method, u) { xhr._method = method; xhr._url = u },
        send: function() { xhr._sent = true; xhr._readyState = 1 },
        setRequestHeader: function(k, v) { xhr._headers = xhr._headers || {}; xhr._headers[k] = v },
        abort: function() { xhr._aborted = true },
        getResponseHeader: function(k) {
            return (xhr._responseHeaders && xhr._responseHeaders[k]) || null
        },
        _fireDone: function() {
            xhr._readyState = 4
            if (xhr._ontimeoutFires) { if (ontimeout) ontimeout(); return }
            if (onreadystatechange) onreadystatechange()
        },
        _fireHeaders: function() {
            xhr._readyState = 2
            if (onreadystatechange) onreadystatechange()
        },
        _fireTimeout: function() { if (ontimeout) ontimeout() },
        _fireProgress: function(ev) { if (onprogress) onprogress(ev) },
        get readyState() { return xhr._readyState || 0 },
        get status() { return xhr._status || 0 },
        get responseText() { return xhr._responseText || "" },
        set timeout(v) { xhr._timeout = v },
        get timeout() { return xhr._timeout },
        set onreadystatechange(fn) { onreadystatechange = fn },
        get onreadystatechange() { return onreadystatechange },
        set ontimeout(fn) { ontimeout = fn },
        get ontimeout() { return ontimeout },
        set onprogress(fn) { onprogress = fn },
        get onprogress() { return onprogress },
    }
    return xhr
}

function withContext(setup) {
    // XMLHttpRequest is a constructor with static constants (DONE=4, UNSENT=0, etc.)
    setup.DONE = 4
    setup.UNSENT = 0
    setup.OPENED = 1
    setup.HEADERS_RECEIVED = 2
    setup.LOADING = 3
    const context = {
        XMLHttpRequest: setup,
        Promise: Promise,
        setTimeout: setTimeout,
        clearTimeout: clearTimeout,
        console: console,
    }
    vm.createContext(context)
    vm.runInContext(netSource, context, { filename: "net.js" })
    return context
}

const tests = []

tests.push(function test1() {
    const Fake = function() {
        const xhr = makeFakeXhr()
        setTimeout(() => { xhr._status = 0; xhr._fireDone() }, 5)
        return xhr
    }
    const ctx = withContext(Fake)
    return ctx.httpGet("https://example.com").then(
        () => { throw new Error("expected reject") },
        e => assert.match(e.message, /network/)
    )
})

tests.push(function test2() {
    const Fake = function() { return makeFakeXhr() }
    const ctx = withContext(Fake)
    const handle = ctx.httpGetAsync("https://x")
    assert.equal(typeof handle.abort, "function")
    return Promise.resolve()
})

tests.push(function test3() {
    let captured
    const Fake = function() { const x = makeFakeXhr(); captured = x; return x }
    const ctx = withContext(Fake)
    ctx.httpGetAsync("https://x", () => {}, () => {}, { headers: { "Accept": "application/json" } })
    assert.equal(captured._headers.Accept, "application/json")
    return Promise.resolve()
})

tests.push(function test4() {
    const Fake = function() {
        const xhr = makeFakeXhr()
        setTimeout(() => { xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone() }, 5)
        return xhr
    }
    const ctx = withContext(Fake)
    return new Promise((resolve, reject) => {
        ctx.httpGetAsync("https://x", resolve, reject)
    }).then(result => {
        assert.equal(result.status, 200)
        assert.equal(result.responseText, "ok")
    })
})

tests.push(function test5() {
    const Fake = function() {
        const xhr = makeFakeXhr()
        setTimeout(() => { xhr._status = 500; xhr._fireDone() }, 5)
        return xhr
    }
    const ctx = withContext(Fake)
    return new Promise((resolve, reject) => {
        ctx.httpGetAsync("https://x", () => reject(new Error("should not resolve")), reject)
    }).then(
        () => { throw new Error("expected rejection") },
        e => assert.match(e.message, /http 500/)
    )
})

tests.push(function test6() {
    const Fake = function() { return makeFakeXhr() }
    const ctx = withContext(Fake)
    const handle = ctx.httpGetAsync("https://x", () => {}, () => {})
    handle.abort()
    handle.abort()
    assert.equal(true, true)
    return Promise.resolve()
})

tests.push(function test7() {
    const Fake = function() {
        const xhr = makeFakeXhr()
        setTimeout(() => { xhr._status = 0; xhr._fireDone() }, 5)
        return xhr
    }
    const ctx = withContext(Fake)
    return new Promise((resolve, reject) => {
        ctx.httpGetAsync("https://x", () => reject(new Error("should not resolve")), reject)
    }).then(
        () => { throw new Error("expected rejection") },
        e => assert.match(e.message, /network/)
    )
})

tests.push(function test8() {
    let calledSuccess = false
    let calledError = false
    const Fake = function() { return makeFakeXhr() }
    const ctx = withContext(Fake)
    const handle = ctx.httpGetAsync("https://x",
        () => { calledSuccess = true },
        (e) => { calledError = (e && e.message) || "called" }
    )
    handle.abort()
    const xhr = handle.xhr
    setTimeout(() => { xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone() }, 5)
    return new Promise(r => setTimeout(r, 20)).then(() => {
        assert.equal(calledSuccess, false)
        assert.equal(calledError, "aborted", "onError should be called with 'aborted'")
    })
})

tests.push(function test9() {
    let captured
    const Fake = function() { const x = makeFakeXhr(); captured = x; return x }
    const ctx = withContext(Fake)
    ctx.httpGetAsync("https://x", () => {}, () => {})
    assert.equal(captured._headers.Accept, "application/json",
        "default Accept header sent even without options.headers")
    return Promise.resolve()
})

tests.push(function test10() {
    const Fake = function() { return makeFakeXhr() }
    const ctx = withContext(Fake)
    const p = ctx.httpGet("https://x")
    p.abort()
    return p.then(
        () => { throw new Error("expected reject after abort") },
        e => assert.match(e.message, /aborted/)
    )
})

tests.push(function test11() {
    let captured
    const Fake = function() { const x = makeFakeXhr(); captured = x; return x }
    const ctx = withContext(Fake)
    ctx.httpGetAsync("https://x", () => {}, () => {}, { headers: { "X-Custom": "yes" } })
    assert.equal(captured._headers.Accept, "application/json", "default Accept kept")
    assert.equal(captured._headers["X-Custom"], "yes", "custom header added")
    return Promise.resolve()
})

// === Contrat de settlement unique (F-01/F-02/F-07, Task 1) ===
// exactement UN callback terminal par requête, err.kind partout.

function trackAsync(ctx, opts, captured) {
    const calls = []
    const handle = ctx.httpGetAsync("https://x",
        (r) => calls.push({ type: "success", result: r }),
        (e) => calls.push({ type: "error", err: e }),
        opts)
    if (captured) captured.push(handle.xhr)
    return { calls, handle }
}

// 12: succès → un seul callback, même si des événements tardifs arrivent.
tests.push(function test12() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
    xhr._fireDone()      // événement tardif : ignoré
    xhr._fireTimeout()   // timeout après règlement : ignoré
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "success")
    assert.equal(t.calls[0].result.responseText, "ok")
    return Promise.resolve()
})

// 13: HTTP error → un seul callback, kind "http" + httpStatus.
tests.push(function test13() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    xhr._status = 500; xhr._fireDone()
    xhr._fireDone()
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "error")
    assert.equal(t.calls[0].err.kind, "http")
    assert.equal(t.calls[0].err.httpStatus, 500)
    return Promise.resolve()
})

// 13b: network error → kind "network".
tests.push(function test13b() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    xhr._status = 0; xhr._fireDone()
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "error")
    assert.equal(t.calls[0].err.kind, "network")
    return Promise.resolve()
})

// 14: timeout natif → UNE erreur terminale kind "timeout" (F-11 partiel).
tests.push(function test14() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    xhr._fireTimeout()
    xhr._status = 0; xhr._fireDone() // le DONE post-timeout ne doit RIEN redéclencher
    xhr._fireTimeout()
    assert.equal(t.calls.length, 1, "exactement un callback terminal")
    assert.equal(t.calls[0].type, "error")
    assert.equal(t.calls[0].err.kind, "timeout")
    return Promise.resolve()
})

// 15: abort → kind "aborted", xhr natif aborté, un seul callback.
tests.push(function test15() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    t.handle.abort()
    xhr._status = 0; xhr._fireDone() // DONE post-abort : ignoré
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "error")
    assert.equal(t.calls[0].err.kind, "aborted")
    assert.equal(xhr._aborted, true, "xhr.abort() natif appelé")
    return Promise.resolve()
})

// 16: abort APRÈS succès → aucun callback additionnel (settlement figé).
tests.push(function test16() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
    t.handle.abort()
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "success")
    return Promise.resolve()
})

// 17: Content-Length > cap → too-large AVANT bufferisation + xhr aborté.
tests.push(function test17() {
    const xhr = makeFakeXhr()
    xhr._responseHeaders = { "Content-Length": "5000" }
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx, { maxResponseBytes: 1024 })
    xhr._fireHeaders()
    assert.equal(t.calls.length, 1, "settlement dès HEADERS_RECEIVED")
    assert.equal(t.calls[0].type, "error")
    assert.equal(t.calls[0].err.kind, "too-large")
    assert.equal(xhr._aborted, true, "abort immédiat avant bufferisation")
    xhr._status = 200; xhr._responseText = "x".repeat(5000); xhr._fireDone()
    assert.equal(t.calls.length, 1)
    return Promise.resolve()
})

// 18: sans Content-Length → contrôle sur responseText à DONE.
tests.push(function test18() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx, { maxResponseBytes: 100 })
    xhr._fireHeaders()
    assert.equal(t.calls.length, 0, "pas de header → pas de settlement anticipé")
    xhr._status = 200; xhr._responseText = "x".repeat(200); xhr._fireDone()
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "error")
    assert.equal(t.calls[0].err.kind, "too-large")
    return Promise.resolve()
})

// 18b: sous le cap → succès normal.
tests.push(function test18b() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx, { maxResponseBytes: 100 })
    xhr._status = 200; xhr._responseText = "x".repeat(99); xhr._fireDone()
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "success")
    return Promise.resolve()
})

// 19: Unicode multi-octets → cap compté en OCTETS estimés, pas en UTF-16.
// 100 × "é" = longueur 100 (≤ 150) mais 200 octets UTF-8 (> 150) → too-large.
tests.push(function test19() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx, { maxResponseBytes: 150 })
    xhr._status = 200; xhr._responseText = "é".repeat(100); xhr._fireDone()
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "error")
    assert.equal(t.calls[0].err.kind, "too-large")
    return Promise.resolve()
})

// 19b: Unicode sous le cap en octets → succès.
tests.push(function test19b() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx, { maxResponseBytes: 150 })
    xhr._status = 200; xhr._responseText = "é".repeat(60); xhr._fireDone() // 120 octets
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "success")
    return Promise.resolve()
})

// 20: onprogress > cap → abort too-large avant la fin du téléchargement.
tests.push(function test20() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx, { maxResponseBytes: 100 })
    xhr._fireProgress({ position: 60 })
    assert.equal(t.calls.length, 0, "progress sous le cap : rien")
    xhr._fireProgress({ position: 150 })
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].err.kind, "too-large")
    assert.equal(xhr._aborted, true)
    xhr._status = 200; xhr._fireDone()
    assert.equal(t.calls.length, 1)
    return Promise.resolve()
})

// 21: maxResponseBytes absent (0) → aucun contrôle, gros payload OK.
tests.push(function test21() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    xhr._status = 200; xhr._responseText = "x".repeat(100000); xhr._fireDone()
    assert.equal(t.calls.length, 1)
    assert.equal(t.calls[0].type, "success")
    return Promise.resolve()
})

// 22: handlers détachés sur tout chemin terminal (F-18 partiel).
tests.push(function test22() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const t = trackAsync(ctx)
    xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
    // Sur QML/Qt comme sur le mock : après settlement, plus aucun handler live.
    // Le mock stocke les handlers en closures ; on vérifie le comportement :
    // un nouvel événement ne doit rien déclencher (déjà testé), et les
    // propriétés détachables sont null côté objet.
    assert.ok(xhr.onreadystatechange === undefined || xhr.onreadystatechange === null,
        "onreadystatechange détaché après settlement")
    assert.ok(xhr.ontimeout === undefined || xhr.ontimeout === null,
        "ontimeout détaché après settlement")
    return Promise.resolve()
})

// 23: variante promesse httpGet — err.kind sur network.
tests.push(function test23() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const p = ctx.httpGet("https://x")
    xhr._status = 0; xhr._fireDone()
    return p.then(
        () => { throw new Error("expected reject") },
        e => { assert.equal(e.kind, "network"); assert.match(e.message, /network/) }
    )
})

// 24: httpGet — timeout natif rejects une seule fois avec kind "timeout".
tests.push(function test24() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const p = ctx.httpGet("https://x")
    let settleCount = 0
    p.then(() => { settleCount++ }, () => { settleCount++ })
    xhr._fireTimeout()
    xhr._status = 0; xhr._fireDone()
    return new Promise(r => setTimeout(r, 10)).then(() => {
        assert.equal(settleCount, 1, "promesse réglée une seule fois")
    }).then(() => p.then(
        () => { throw new Error("expected reject") },
        e => assert.equal(e.kind, "timeout")
    ))
})

// 25: httpGet — abort → kind "aborted".
tests.push(function test25() {
    const xhr = makeFakeXhr()
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const p = ctx.httpGet("https://x")
    p.abort()
    return p.then(
        () => { throw new Error("expected reject") },
        e => assert.equal(e.kind, "aborted")
    )
})

// 26: httpGet — cap Content-Length appliqué aussi (F-07).
tests.push(function test26() {
    const xhr = makeFakeXhr()
    xhr._responseHeaders = { "Content-Length": "999999" }
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const p = ctx.httpGet("https://x", { maxResponseBytes: 1024 })
    xhr._fireHeaders()
    return p.then(
        () => { throw new Error("expected reject") },
        e => { assert.equal(e.kind, "too-large"); assert.equal(xhr._aborted, true) }
    )
})

const names = [
    "httpGet status=0 → Network error",
    "httpGetAsync returns Promise with .abort()",
    "httpGetAsync sends Accept header",
    "httpGetAsync resolves on 200",
    "httpGetAsync rejects on HTTP error",
    "httpGetAsync abort() doesn't throw",
    "httpGetAsync status=0 → Network error",
    "httpGetAsync abort() notifies via onError('aborted')",
    "httpGetAsync default Accept header sent",
    "httpGet promise rejects with 'aborted' on abort()",
    "httpGetAsync merges custom headers with defaults",
    "settlement unique: succès → 1 callback, événements tardifs ignorés",
    "settlement unique: HTTP error → 1 callback, kind=http",
    "settlement unique: network → kind=network",
    "settlement unique: timeout natif → 1 erreur kind=timeout (F-11)",
    "settlement unique: abort → kind=aborted + xhr natif aborté",
    "settlement unique: abort après succès → aucun rappel",
    "cap F-07: Content-Length > cap → too-large avant bufferisation",
    "cap F-07: sans Content-Length → contrôle responseText",
    "cap F-07: payload sous le cap → succès",
    "cap F-07: Unicode multi-octets compté en octets",
    "cap F-07: Unicode sous le cap → succès",
    "cap F-07: onprogress > cap → abort too-large",
    "cap F-07: maxResponseBytes absent → pas de contrôle",
    "detach F-18: handlers null après settlement",
    "httpGet: kind=network sur erreur transport",
    "httpGet: timeout natif → 1 reject kind=timeout",
    "httpGet: abort → kind=aborted",
    "httpGet: cap Content-Length → too-large",
]

async function run() {
    for (let i = 0; i < tests.length; i++) {
        try {
            await tests[i]()
            console.log("  ✓ " + names[i])
            passed++
        } catch (e) {
            console.error("  ✗ " + names[i] + ": " + e.message)
            process.exit(1)
        }
    }
    console.log("net tests passed (" + passed + " asserts)")
}

run()
