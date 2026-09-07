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
    const xhr = {
        open: function(method, u) { xhr._method = method; xhr._url = u },
        send: function() { xhr._sent = true; xhr._readyState = 1 },
        setRequestHeader: function(k, v) { xhr._headers = xhr._headers || {}; xhr._headers[k] = v },
        abort: function() { xhr._aborted = true },
        _fireDone: function() {
            xhr._readyState = 4
            if (xhr._ontimeoutFires) { if (ontimeout) ontimeout(); return }
            if (onreadystatechange) onreadystatechange()
        },
        get readyState() { return xhr._readyState || 0 },
        get status() { return xhr._status || 0 },
        get responseText() { return xhr._responseText || "" },
        set timeout(v) { xhr._timeout = v },
        get timeout() { return xhr._timeout },
        set onreadystatechange(fn) { onreadystatechange = fn },
        set ontimeout(fn) { ontimeout = fn },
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
