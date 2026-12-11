// Tests de la couche HTTP (contents/code/net.js).
//
// Le mock est volontairement FIDÈLE à QQmlXMLHttpRequest tel que mesuré sur
// Qt 6.11.2. L'ancien mock exposait `timeout`, `ontimeout` et `onprogress` :
// il modelait donc un navigateur, alors que la production tourne sur QML.
// Résultat : les tests named « timeout natif » et « onprogress » passaient
// en vérifiant du code INEXÉJUTABLE en production (aucun des trois n'existe
// sur QQmlXMLHttpRequest). Toute divergence du mock est désormais un défaut.
//
// Faits mesurés qui pilotent ce fichier :
//   1. `"timeout" in xhr === false` et `ontimeout` n'est jamais dispatché.
//   2. `onprogress` n'existe pas ; le seul crochet incrémental est
//      `onreadystatechange` en readyState 3 (LOADING), où `responseText`
//      est déjà lisible et croît à chaque chunk.
//   3. `getResponseHeader` d'un en-tête absent renvoie `""` (pas `null`),
//      donc `parseInt("")` → NaN.
//   4. Les redirects sont suivis SANS PRÉVENIR ; `responseURL` porte l'URL
//      finale.
//   5. Le moteur JS de QML n'expose NI setTimeout NI clearTimeout. Le
//      contexte VM ci-dessous ne les fournit donc PAS : si net.js
//      réintroduisait une garde JavaScript, tous les tests casseraient au
//      lieu de passer au vert sur du code mort.

import { test } from "node:test"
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

function makeQtXhr() {
    let onreadystatechange = null
    const xhr = {
        // Défaut Qt >= 6.6 : responseURL présent, égal à l'URL initiale.
        // Les tests de redirect absent le remettent explicitement à undefined.
        _responseURL: "https://mawaqit.net/x",
        open: function(method, u) { xhr._method = method; xhr._url = u; xhr._readyState = 1 },
        send: function() { xhr._sent = true; xhr._readyState = 1 },
        setRequestHeader: function(k, v) { xhr._headers = xhr._headers || {}; xhr._headers[k] = v },
        // Qt remet readyState à UNSENT et redéclenche onreadystatechange.
        abort: function() {
            xhr._aborted = true
            xhr._readyState = 0
            if (onreadystatechange) onreadystatechange()
        },
        getResponseHeader: function(k) {
            const h = xhr._responseHeaders || {}
            return Object.prototype.hasOwnProperty.call(h, k) ? h[k] : ""
        },
        get responseURL() { return xhr._responseURL },
        get readyState() { return xhr._readyState || 0 },
        get status() { return xhr._status || 0 },
        get responseText() { return xhr._responseText || "" },
        set onreadystatechange(fn) { onreadystatechange = fn },
        get onreadystatechange() { return onreadystatechange },
        // VOLONTAIREMENT ABSENTS, comme sur le vrai Qt :
        //   timeout, ontimeout, onprogress
        _fire: function(rs) { xhr._readyState = rs; if (onreadystatechange) onreadystatechange() },
        _fireHeaders: function() { xhr._fire(2) },
        // Chunk reçu : readyState 3, responseText déjà élargi.
        _fireLoading: function(chunk) {
            xhr._responseText = (xhr._responseText || "") + chunk
            xhr._fire(3)
        },
        _fireDone: function() { xhr._readyState = 4; if (onreadystatechange) onreadystatechange() },
    }
    return xhr
}

// Contexte VM SANS setTimeout/clearTimeout : le moteur QML ne les expose pas.
function withContext(setup) {
    setup.DONE = 4
    setup.UNSENT = 0
    setup.OPENED = 1
    setup.HEADERS_RECEIVED = 2
    setup.LOADING = 3
    const context = {
        XMLHttpRequest: setup,
        Promise: Promise,
        console: console,
    }
    vm.createContext(context)
    vm.runInContext(netSource, context, { filename: "net.js" })
    return context
}

function ctxWith(xhr) {
    const Fake = function() { return xhr }
    return withContext(Fake)
}

// Construit un contexte + une fonction de tracking du règlement.
// NET-01 : allowedHosts est OBLIGATOIRE côté transport — le défaut du
// helper le fournit, sauf si le test le surcharge explicitement
// (y compris `allowedHosts: []`/`null` pour le fail-closed).
function track(opts) {
    const xhr = makeQtXhr()
    const ctx = ctxWith(xhr)
    const calls = []
    const mergedOpts = Object.assign(
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] }, opts || {})
    const handle = ctx.httpGetAsync("https://mawaqit.net/x",
        (r) => calls.push({ type: "success", result: r }),
        (e) => calls.push({ type: "error", err: e }),
        mergedOpts)
    return { xhr, ctx, calls, handle }
}

const TWO_MB = 2 * 1024 * 1024

// === Surface de l'API ===

test("httpGetAsync retourne un handle {abort, id} et n'expose PAS le XHR", () => {
    const { handle } = track()
    assert.equal(typeof handle.abort, "function")
    assert.equal(typeof handle.id, "number")
    assert.equal("xhr" in handle, false,
        "le handle ne doit pas exposer le XHR : il pinnait responseText")
})

test("aucun en-tête Accept implicite (DEFAULT_HEADERS supprimé)", () => {
    // L'ancien DEFAULT_HEADERS envoyait `Accept: application/json` sur les
    // deux fetches HTML, où un 406 est classé non-retryable.
    const { xhr } = track()
    assert.equal(xhr._headers.Accept, undefined,
        "aucun Accept ne doit partir si l'appelant n'en demande pas")
})

test("les en-têtes fournis par l'appelant sont transmis", () => {
    const { xhr } = track({ headers: { "Accept": "text/html", "X-Custom": "yes" } })
    assert.equal(xhr._headers.Accept, "text/html")
    assert.equal(xhr._headers["X-Custom"], "yes")
})

test("Accept-Encoding: identity est posé dès qu'un plafond est configuré", () => {
    // Sans identity, QNAM décompresse le gzip et Content-Length décrit les
    // octets FIL : le contrôle d'en-tête devient un indice faux.
    const { xhr } = track({ maxResponseBytes: 1024 })
    assert.equal(xhr._headers["Accept-Encoding"], "identity")
})

test("une URL non https est refusée sans émettre de requête", () => {
    const xhr = makeQtXhr()
    const ctx = ctxWith(xhr)
    const calls = []
    const handle = ctx.httpGetAsync("http://mawaqit.net/fr/x", () => {}, (e) => calls.push(e))
    assert.equal(xhr._sent, undefined, "aucun send() ne doit partir")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
    assert.equal(typeof handle.abort, "function")
})

// === I-1 : drapeau `settled` du handle (settlement synchrone) ===
// L'appelant doit pouvoir savoir, AU RETOUR de l'appel, si la requête est
// déjà réglée : sinon il publie un handle mort et arme un timer dont
// l'abort ne concerne plus rien.

test("le handle expose settled=false tant que la requête est en vol", () => {
    const { handle } = track()
    assert.equal(handle.settled, false,
        "requête en vol : le settlement n'est pas encore arrivé")
})

test("une URL non https règle le handle de façon SYNCHRONE (settled=true)", () => {
    const xhr = makeQtXhr()
    const ctx = ctxWith(xhr)
    const calls = []
    const handle = ctx.httpGetAsync("http://mawaqit.net/fr/x", () => {}, (e) => calls.push(e))
    assert.equal(calls.length, 1)
    assert.equal(handle.settled, true,
        "onError a déjà tourné au retour de l'appel")
})

test("abort() réglé : settled passe à true", () => {
    const { handle } = track()
    handle.abort("timeout")
    assert.equal(handle.settled, true)
})

// === Redirects ===

test("responseURL en http → network, corps rejeté", () => {
    const xhr = makeQtXhr()
    xhr._responseURL = "http://127.0.0.1:8124/plain"
    const ctx = ctxWith(xhr)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net/x", r => calls.push(r), e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    xhr._status = 200
    xhr._responseText = "FINAL_DESTINATION"
    xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
    assert.match(calls[0].message, /insecure redirect/)
})

test("responseURL en https est accepté", () => {
    const xhr = makeQtXhr()
    xhr._responseURL = "https://mawaqit.net/fr/x"
    const ctx = ctxWith(xhr)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net/x", r => calls.push(r), e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    xhr._status = 200
    xhr._responseText = "ok"
    xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].responseText, "ok")
})

// === NET-01/NET-02 : allowlist d'hôtes (initiale + redirect) ===

function redirectCall(responseURL) {
    const xhr = makeQtXhr()
    xhr._responseURL = responseURL
    const ctx = ctxWith(xhr)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net/x", r => calls.push(r), e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    xhr._status = 200
    xhr._responseText = "FINAL"
    xhr._fireDone()
    return calls
}

test("NET-01 : redirect https vers un hôte hors allowlist → network, corps rejeté", () => {
    const calls = redirectCall("https://evil.example/fr/x")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
    assert.match(calls[0].message, /insecure redirect/)
})

test("NET-01 : redirect avec userinfo (mawaqit.net@evil) → network", () => {
    const calls = redirectCall("https://mawaqit.net@evil.example/fr/x")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
})

test("NET-01 : redirect vers port non 443 → network", () => {
    const calls = redirectCall("https://mawaqit.net:8443/fr/x")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
})

test("NET-01 : redirect vers la casse WWW.MAWAQIT.NET → accepté", () => {
    const calls = redirectCall("https://WWW.MAWAQIT.NET/fr/x")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].responseText, "FINAL")
})

test("NET-02 : responseURL absent ou vide → network (fail-closed)", () => {
    for (const absent of [undefined, null, ""]) {
        const calls = redirectCall(absent)
        assert.equal(calls.length, 1, "responseURL=" + String(absent))
        assert.equal(calls[0].kind, "network", "responseURL=" + String(absent))
    }
})

test("NET-01 : URL initiale hors allowlist → rejet synchrone, aucun send()", () => {
    const xhr = makeQtXhr()
    const ctx = ctxWith(xhr)
    const calls = []
    const handle = ctx.httpGetAsync("https://127.0.0.1/x", () => {}, e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    assert.equal(xhr._sent, undefined)
    assert.equal(xhr._url, undefined, "open() ne doit même pas être appelé")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
    assert.equal(handle.settled, true)
})

test("NET-01 : URL initiale avec userinfo → rejetée", () => {
    const xhr = makeQtXhr()
    const ctx = ctxWith(xhr)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net@evil.example/x", () => {}, e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    assert.equal(xhr._sent, undefined)
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
})

test("NET-01 : allowedHosts absent/vide/null → fail-closed, aucun send()", () => {
    const variants = [undefined, null, [], "mawaqit.net", 42]
    for (const hosts of variants) {
        const xhr = makeQtXhr()
        const ctx = ctxWith(xhr)
        const calls = []
        const opts = hosts === undefined ? {} : { allowedHosts: hosts }
        ctx.httpGetAsync("https://mawaqit.net/x", () => {}, e => calls.push(e), opts)
        assert.equal(xhr._sent, undefined, "allowedHosts=" + JSON.stringify(hosts))
        assert.equal(calls.length, 1, "allowedHosts=" + JSON.stringify(hosts))
        assert.equal(calls[0].kind, "network", "allowedHosts=" + JSON.stringify(hosts))
    }
})

test("D3/NET-17 : la variante promesse httpGet() est supprimée", () => {
    const { ctx } = track()
    assert.equal(typeof ctx.httpGet, "undefined",
        "httpGet() inutilisé en production : seul httpGetAsync subsiste")
})

// === NET-07 : en-têtes interdits / invalides ===

test("NET-07 : Authorization/Host/Cookie et valeur CRLF ne partent jamais", () => {
    const { xhr } = track({ headers: {
        "Authorization": "Bearer secret",
        "Host": "evil.example",
        "Cookie": "session=1",
        "Connection": "keep-alive",
        "Content-Length": "5",
        "X-Injected": "a\r\nInjected: b",
        "Accept": "text/html",
    } })
    assert.equal(xhr._headers.Authorization, undefined)
    assert.equal(xhr._headers.Host, undefined)
    assert.equal(xhr._headers.Cookie, undefined)
    assert.equal(xhr._headers.Connection, undefined)
    assert.equal(xhr._headers["Content-Length"], undefined)
    assert.equal(xhr._headers["X-Injected"], undefined)
    assert.equal(xhr._headers.Accept, "text/html")
})

test("NET-07 : 'Accept-Encoding ' (espace final) est ignoré comme identity", () => {
    const { xhr, trace } = (() => {
        const t = track({ headers: { "Accept-Encoding ": "gzip", "X-Ok": "1" } })
        return { xhr: t.xhr, trace: null }
    })()
    assert.equal(xhr._headers["Accept-Encoding"], "identity")
    assert.notEqual(xhr._headers["Accept-Encoding "], "gzip")
    assert.equal(xhr._headers["X-Ok"], "1")
})

// === NET-08 : Content-Type ===

test("NET-08 : Content-Type hors expectedContentTypes → network ; résultat expose contentType", () => {
    const bad = track({ expectedContentTypes: ["application/json"] })
    bad.xhr._responseHeaders = { "Content-Type": "text/html; charset=utf-8" }
    bad.xhr._status = 200; bad.xhr._responseText = "x"; bad.xhr._fireDone()
    assert.equal(bad.calls.length, 1)
    assert.equal(bad.calls[0].type, "error")
    assert.equal(bad.calls[0].err.kind, "network")

    const good = track({ expectedContentTypes: ["application/json"] })
    good.xhr._responseHeaders = { "Content-Type": "application/json; charset=utf-8" }
    good.xhr._status = 200; good.xhr._responseText = "{}"; good.xhr._fireDone()
    assert.equal(good.calls.length, 1)
    assert.equal(good.calls[0].type, "success")
    assert.equal(good.calls[0].result.contentType, "application/json")
    assert.equal(good.calls[0].result.finalUrl, "https://mawaqit.net/x")
})

test("NET-08 : Content-Type absent toléré même avec expectedContentTypes", () => {
    const { xhr, calls } = track({ expectedContentTypes: ["application/json"] })
    xhr._status = 200; xhr._responseText = "{}"; xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success")
})

// === NET-15 : Retry-After ===

test("NET-15 : Retry-After delta-seconds exposé en err.retryAfterMs", () => {
    const { xhr, calls } = track()
    xhr._responseHeaders = { "Retry-After": "120" }
    xhr._fireHeaders()
    xhr._status = 429; xhr._responseText = ""; xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].err.kind, "http")
    assert.equal(calls[0].err.httpStatus, 429)
    assert.equal(calls[0].err.retryAfterMs, 120000)
})

// === NET-09 : LOADING fail-closed ===

test("NET-09 : responseText qui lève en LOADING → too-large (fail-closed)", () => {
    const xhr = makeQtXhr()
    Object.defineProperty(xhr, "responseText", {
        configurable: true,
        get() { throw new Error("illisible") },
    })
    const ctx = ctxWith(xhr)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net/x", () => {}, e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    xhr._fire(3)
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "too-large")
})

// === Settlement unique ===

test("succès : un seul callback, les événements tardifs sont ignorés", () => {
    const { xhr, calls } = track()
    xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
    xhr._fireDone()
    xhr._fireLoading("plus tard")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success")
    assert.equal(calls[0].result.status, 200)
    assert.equal(calls[0].result.responseText, "ok")
})

test("erreur HTTP : kind=http + httpStatus", () => {
    const { xhr, calls } = track()
    xhr._status = 500; xhr._fireDone()
    xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].err.kind, "http")
    assert.equal(calls[0].err.httpStatus, 500)
    assert.match(calls[0].err.message, /http 500/)
})

test("statut 0 : kind=network", () => {
    const { xhr, calls } = track()
    xhr._status = 0; xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].err.kind, "network")
})

test("abort : kind=aborted + xhr.abort() natif appelé", () => {
    const { xhr, calls, handle } = track()
    handle.abort()
    xhr._status = 0; xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].err.kind, "aborted")
    assert.equal(xhr._aborted, true)
})

test("abort après succès : aucun callback supplémentaire", () => {
    const { xhr, calls, handle } = track()
    xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
    handle.abort()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success")
})

test("double abort ne déclenche qu'un seul terminal", () => {
    const { calls, handle } = track()
    handle.abort()
    handle.abort()
    handle.abort()
    assert.equal(calls.length, 1, "un double abort ne doit pas doubler le callback")
    assert.equal(calls[0].err.kind, "aborted")
})

test("le transport est démonté AVANT la notification", () => {
    // PrayerFetcher ouvre une seconde connexion depuis onError : on ne veut
    // pas que la requête rejetée continue de diffuser en parallèle.
    const xhr = makeQtXhr()
    const ctx = ctxWith(xhr)
    let abortedWhenNotified = null
    ctx.httpGetAsync("https://mawaqit.net/x", () => {},
        () => { abortedWhenNotified = xhr._aborted === true },
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    const handle = ctx.httpGetAsync("https://mawaqit.net/x", () => {},
        () => { abortedWhenNotified = xhr._aborted === true },
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    handle.abort()
    assert.equal(abortedWhenNotified, true,
        "xhr.abort() doit avoir été appelé avant onError")
})

test("un onError qui lève n'empêche pas le démontage", () => {
    const xhr = makeQtXhr()
    const ctx = ctxWith(xhr)
    const handle = ctx.httpGetAsync("https://mawaqit.net/x", () => {},
        () => { throw new Error("callback cassé") },
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    try { handle.abort() } catch (e) { /* l'exception de l'appelant est normale */ }
    assert.equal(xhr._aborted, true, "le démontage a eu lieu malgré l'exception")
})

// === Catalogue des raisons d'abort ===

test("abort(\"timeout\") produit kind=timeout", () => {
    const { calls, handle } = track()
    handle.abort("timeout")
    assert.equal(calls.length, 1)
    assert.equal(calls[0].err.kind, "timeout")
})

test("abort() avec une raison hors catalogue retombe sur \"aborted\"", () => {
    // Le message atterrit dans des Labels d'interface : l'appelant ne doit
    // pas pouvoir arbitrer un kind libre.
    const { calls, handle } = track()
    handle.abort('piege"><script>alert(1)</script>')
    assert.equal(calls.length, 1)
    assert.equal(calls[0].err.kind, "aborted")
    assert.equal(calls[0].err.message, "aborted")
})

test("M1 : les clés HÉRITÉES d'Object.prototype ne sont pas des kinds valides", () => {
    // Le filtre `KINDS[reason] ? reason : "aborted"` est un lookup truthy :
    // "constructor", "toString", "hasOwnProperty", "__proto__", "valueOf"
    // passaient (propriétés héritées, jamais absentes) et un kind arbitraire
    // aurait fini dans les Labels d'UI. La garde doit tester une propriété
    // PROPRE (Object.prototype.hasOwnProperty.call), pas la simple vérité.
    for (const reason of ["constructor", "toString", "hasOwnProperty", "__proto__", "valueOf"]) {
        const { calls, handle } = track()
        handle.abort(reason)
        assert.equal(calls.length, 1)
        assert.equal(calls[0].err.kind, "aborted", "kind pour la raison « " + reason + " »")
        assert.equal(calls[0].err.message, "aborted", "message pour la raison « " + reason + " »")
    }
})

// === Plafond mémoire ===

test("Content-Length au-dessus du plafond → too-large à HEADERS_RECEIVED", () => {
    const xhr = makeQtXhr()
    xhr._responseHeaders = { "Content-Length": "5000" }
    const Fake = function() { return xhr }
    const ctx = withContext(Fake)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net/x", r => calls.push(r), e => calls.push(e),
        { maxResponseBytes: 1024, allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    xhr._fireHeaders()
    assert.equal(calls.length, 1, "règlement dès HEADERS_RECEIVED")
    assert.equal(calls[0].kind, "too-large")
    assert.equal(xhr._aborted, true)
})

test("corps croissant en LOADING → too-large AVANT la fin du téléchargement", () => {
    // Le vrai crochet incrémental : Qt dispatche readyState 3 à chaque
    // chunk, responseText lisible. Sans ce contrôle, un body sans
    // Content-Length était bufferisé en entier dans plasmashell.
    const { xhr, calls } = track({ maxResponseBytes: 1000 })
    xhr._fireLoading("x".repeat(400))
    assert.equal(calls.length, 0, "premier chunk sous le plafond : rien")
    xhr._fireLoading("x".repeat(400))
    assert.equal(calls.length, 0, "800 octets : encore sous le plafond")
    xhr._fireLoading("x".repeat(400))
    assert.equal(calls.length, 1, "1200 octets : plafond dépassé")
    assert.equal(calls[0].err.kind, "too-large")
    assert.equal(xhr._aborted, true, "abort immédiat, pas d'attente du DONE")
    xhr._status = 200; xhr._responseText = "x".repeat(1200); xhr._fireDone()
    assert.equal(calls.length, 1, "le DONE tardif ne réveille rien")
})

test("corps restant sous le plafond en LOADING → succès au DONE", () => {
    const { xhr, calls } = track({ maxResponseBytes: 1000 })
    xhr._fireLoading("x".repeat(300))
    xhr._fireLoading("x".repeat(300))
    assert.equal(calls.length, 0)
    xhr._status = 200; xhr._responseText = "x".repeat(600); xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success")
})

test("sans Content-Length, le plafond est appliqué au DONE", () => {
    const { xhr, calls } = track({ maxResponseBytes: 100 })
    xhr._fireHeaders()
    assert.equal(calls.length, 0, "pas d'en-tête → pas de règlement anticipé")
    xhr._status = 200; xhr._responseText = "x".repeat(200); xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].err.kind, "too-large")
})

test("payload sous le plafond → succès", () => {
    const { xhr, calls } = track({ maxResponseBytes: 100 })
    xhr._status = 200; xhr._responseText = "x".repeat(99); xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success")
})

test("plancher exactly-at : 2 Mo piles sont acceptés", () => {
    const { xhr, calls } = track({ maxResponseBytes: TWO_MB })
    xhr._status = 200; xhr._responseText = "x".repeat(TWO_MB); xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success", "la comparaison doit être > et non >=")
})

test("Unicode 2 octets compté en octets UTF-8 (é)", () => {
    const over = track({ maxResponseBytes: 150 })
    over.xhr._status = 200; over.xhr._responseText = "é".repeat(100); over.xhr._fireDone()
    assert.equal(over.calls[0].err.kind, "too-large", "100 unités = 200 octets")
    const under = track({ maxResponseBytes: 150 })
    under.xhr._status = 200; under.xhr._responseText = "é".repeat(60); under.xhr._fireDone()
    assert.equal(under.calls[0].type, "success", "60 unités = 120 octets")
})

test("Unicode 3 octets compté en octets UTF-8 (CJK)", () => {
    // U+4E00 est en U+0800-U+FFFF : 3 octets. (L'arabe U+0639 est en
    // U+0080-U+07FF : 2 octets — la classe 3 commence au CJK.)
    const over = track({ maxResponseBytes: 150 })
    over.xhr._status = 200; over.xhr._responseText = "一".repeat(60); over.xhr._fireDone()
    assert.equal(over.calls[0].err.kind, "too-large", "60 unités = 180 octets")
    const under = track({ maxResponseBytes: 150 })
    under.xhr._status = 200; under.xhr._responseText = "一".repeat(50); under.xhr._fireDone()
    assert.equal(under.calls[0].type, "success", "50 unités = 150 octets")
})

test("Unicode 4 octets compté en octets UTF-8 (astral)", () => {
    const over = track({ maxResponseBytes: 20 })
    over.xhr._status = 200; over.xhr._responseText = "\u{1F600}".repeat(6); over.xhr._fireDone()
    assert.equal(over.calls[0].err.kind, "too-large", "6 paires = 24 octets")
    const under = track({ maxResponseBytes: 20 })
    under.xhr._status = 200; under.xhr._responseText = "\u{1F600}".repeat(5); under.xhr._fireDone()
    assert.equal(under.calls[0].type, "success", "5 paires = 20 octets")
})

test("un surrogate isolé vaut 3 octets et n'avale pas le caractère suivant", () => {
    // L'ancien code comptait 4 et sautait le caractère suivant, ce qui
    // décalait tout le décompte sur les chaînes mal formées.
    const { xhr, calls } = track({ maxResponseBytes: 100 })
    xhr._status = 200
    xhr._responseText = "a" + "\uD800" + "b"
    xhr._fireDone()
    // a = 1, surrogate isolé = 3, b = 1 → 5 octets.
    assert.equal(calls[0].type, "success", "5 octets < 100")
    const tight = track({ maxResponseBytes: 4 })
    tight.xhr._status = 200
    tight.xhr._responseText = "a" + "\uD800" + "b"
    tight.xhr._fireDone()
    assert.equal(tight.calls[0].err.kind, "too-large",
        "5 octets > 4 : l'ancien décompage (4 + b avalé = 4) laissait passer")
})

test("maxResponseBytes fail-closed : -1, NaN, \"\" retombent sur le plafond par défaut", () => {
    // L'ancien `(options && options.maxResponseBytes) || 0` faisait passer
    // -1/NaN/"" à 0 = « pas de cap » : la seule valeur censée être refusée
    // était celle qui désactivait la garde.
    for (const bad of [-1, NaN, "", null, undefined, 0]) {
        const { xhr, calls } = track({ maxResponseBytes: bad })
        xhr._status = 200
        xhr._responseText = "x".repeat(TWO_MB + 1)
        xhr._fireDone()
        assert.equal(calls[0].err.kind, "too-large",
            "maxResponseBytes=" + JSON.stringify(bad) + " doit retomber sur le défaut")
    }
})

test("un plafond explicite plus bas que le défaut est respecté", () => {
    const { xhr, calls } = track({ maxResponseBytes: 64 })
    xhr._status = 200; xhr._responseText = "x".repeat(65); xhr._fireDone()
    assert.equal(calls[0].err.kind, "too-large")
})

// === open()/send() qui lèvent ===

test("un open() qui lève ne laisse pas l'appelant sans promesse", () => {
    // httpGetAsync est appelé HORS de l'exécuteur de la promesse : une
    // exception ici remontait à l'appelant et AUCUNE promesse n'était
    // créée, laissant PrayerFetcher bloqué sur « Chargement… ».
    const Throwing = function() {
        return {
            open: function() { throw new Error("boom") },
            send: function() {},
            setRequestHeader: function() {},
            abort: function() {},
            getResponseHeader: function() { return "" },
        }
    }
    const ctx = withContext(Throwing)
    const calls = []
    const handle = ctx.httpGetAsync("https://mawaqit.net/x", () => {}, e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
    assert.equal(typeof handle.abort, "function")
})

test("un send() qui lève devient une erreur réseau", () => {
    const ThrowingSend = function() {
        return {
            open: function() {},
            send: function() { throw new Error("boom") },
            setRequestHeader: function() {},
            abort: function() {},
            getResponseHeader: function() { return "" },
            get readyState() { return 1 },
            get status() { return 0 },
            get responseText() { return "" },
            set onreadystatechange(fn) {},
            get onreadystatechange() { return null },
        }
    }
    const ctx = withContext(ThrowingSend)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net/x", () => {}, e => calls.push(e),
        { allowedHosts: ["mawaqit.net", "www.mawaqit.net"] })
    assert.equal(calls.length, 1)
    assert.equal(calls[0].kind, "network")
})

// === Garde-fou structurel ===

// Retire les commentaires `//` sans casser les "https://" des chaînes.
// Règle : un `//` précédé de `:` appartient à une URL, pas à un commentaire.
function stripComments(src) {
    let out = ""
    let i = 0
    while (i < src.length) {
        const c = src[i]
        if (c === '"' || c === "'") {
            const quote = c
            out += c; i++
            while (i < src.length && src[i] !== quote) {
                if (src[i] === "\\") { out += src[i]; i++ }
                if (i < src.length) { out += src[i]; i++ }
            }
            if (i < src.length) { out += src[i]; i++ }
            continue
        }
        if (c === "/" && src[i + 1] === "/" && src[i - 1] !== ":") {
            while (i < src.length && src[i] !== "\n") i++
            continue
        }
        out += c
        i++
    }
    return out
}

const netCode = stripComments(netSource)

test("net.js n'utilise aucun timer JavaScript", () => {
    // Le contexte VM ne fournit pas setTimeout : le simple fait que les
    // autres tests passent prouve déjà qu'aucun chemin n'en dépend. Ce
    // test verrouille l'intention, commentaires exclus.
    assert.doesNotMatch(netCode, /\bsetTimeout\b/, "setTimeout n'existe pas dans le moteur QML JS")
    assert.doesNotMatch(netCode, /\bsetInterval\b/)
    assert.doesNotMatch(netCode, /\bclearTimeout\b/)
    assert.doesNotMatch(netCode, /\.onprogress\b/, "onprogress n'existe pas sur QQmlXMLHttpRequest")
})

test("net.js ne pose AUCUN timeout : ni xhr.timeout, ni ontimeout, ni option", () => {
    // Preuve d'ABSENCE du mécanisme mort. Le bloc `hasNativeTimeout` était
    // inerte : `"timeout" in xhr === false` sur QQmlXMLHttpRequest (mesuré
    // Qt 6.11.2), donc `xhr.timeout` créait une propriété PROPRE MORTE qui
    // se relit sans effet — la même illusion que `xhr.onprogress`. Le
    // supprimer sans laisser de trace structurelle : une affectation
    // « gardée par la détection » reste du code mort qui donne l'impression
    // que le délai est posé.
    assert.doesNotMatch(netCode, /hasNativeTimeout/,
        "la détection d'un timeout natif est le mécanisme mort lui-même")
    assert.doesNotMatch(netCode, /xhr\s*\.\s*timeout\s*=/,
        "xhr.timeout n'existe pas sur QQmlXMLHttpRequest : propriété morte")
    assert.doesNotMatch(netCode, /ontimeout/,
        "ontimeout n'est jamais dispatché par Qt")
    assert.doesNotMatch(netCode, /timeoutMs/,
        "l'option options.timeoutMs n'a aucun effet observable : elle est retirée")
    assert.doesNotMatch(netCode, /XHR_TIMEOUT_MS/,
        "plus de constante de délai : le délai est imposé par l'appelant")
})

test("net.js ne teste plus `maxBytes > 0` : l'invariant est garanti par le clamp", () => {
    // Preuve d'INACCESSIBILITÉ. Le clamp fail-closed garantit `maxBytes > 0`
    // sur TOUTES les entrées : soit `rawMax` est un fini strictement positif,
    // soit on retombe sur DEFAULT_MAX_BYTES (2 Mo). Les quatre gardes
    // `maxBytes > 0 && …` qui subsistaient étaient donc des conditions
    // MORTES : jamais fausses, donc jamais testables, et impossibles à
    // distinguer d'un vrai garde-fou à la lecture. Ils sont retirés ; ce
    // test interdit leur retour.
    assert.doesNotMatch(netCode, /maxBytes\s*>\s*0/,
        "condition morte : maxBytes est > 0 par construction du clamp fail-closed")
    // Le clamp, lui, doit rester : c'est lui qui porte l'invariant.
    assert.match(netCode, /rawMax > 0/,
        "le clamp fail-closed est la garantie de maxBytes > 0, il doit subsister")
    assert.match(netCode, /: DEFAULT_MAX_BYTES/,
        "la valeur de repli doit rester branchée sur le clamp")
})

test("clamp REJETÉ : le plafond par défaut reste en vigueur, jamais « pas de cap »", () => {
    // La contrepartie comportementale du test ci-dessus, côté REJET. Sur
    // chaque classe que le clamp refuse, c'est DEFAULT_MAX_BYTES (2 Mo)
    // qui s'applique : un corps de 2 Mo + 1 doit être refusé. Si une seule
    // de ces classes atteignait 0, les gardes `maxBytes > 0` retirés
    // seraient des defenses RÉELLES, pas du code mort.
    const rejected = [undefined, null, 0, -1, NaN, "", "1024", true, false,
        {}, [1024], Infinity, -Infinity]
    for (const raw of rejected) {
        const opts = (raw === undefined) ? {} : { maxResponseBytes: raw }
        const t = track(opts)
        t.xhr._status = 200
        t.xhr._responseText = "x".repeat(TWO_MB + 1)
        t.xhr._fireDone()
        assert.equal(t.calls.length, 1, "maxResponseBytes=" + String(raw))
        // notEqual AVANT err.kind : une régression doit se lire comme un
        // message d'assertion, pas comme un TypeError sur `.kind`.
        assert.notEqual(t.calls[0].type, "success",
            "maxResponseBytes=" + String(raw) + " : un plafond doit rester en vigueur, "
            + "or le corps de 2 Mo + 1 est passe")
        assert.equal(t.calls[0].err.kind, "too-large",
            "maxResponseBytes=" + String(raw) + " : le plafond par defaut reste en vigueur")
        // ... et l'injection d'identity ne depend pas plus d'un plafond.
        const tr = headerTrace(opts)
        assert.equal(tr.trace.length >= 1 && tr.trace[0][1], "identity",
            "maxResponseBytes=" + String(raw) + " : identity part toujours")
    }
})

test("clamp ACCEPTÉ : un plafond minuscule, exact ou énorme reste un plafond", () => {
    // Côté ACCEPTÉ, `maxBytes === rawMax`, qui est > 0 par construction :
    // les quatre gardes étaient donc morts ici aussi. Un plafond de 0.5
    // octet refuse le moindre octet ; un plafond énorme n'annule rien.
    // (Number.MAX_VALUE est FINI : le clamp l'ACCEPTE, il ne le rejette pas —
    // d'où le cas « plafond énorme » plus bas.)
    for (const [cap, body] of [[0.5, "x"], [1, "xx"], [64, "x".repeat(65)],
        [TWO_MB, "x".repeat(TWO_MB + 1)]]) {
        const t = track({ maxResponseBytes: cap })
        t.xhr._status = 200
        t.xhr._responseText = body
        t.xhr._fireDone()
        assert.equal(t.calls.length, 1, "cap=" + cap)
        assert.notEqual(t.calls[0].type, "success",
            "cap=" + cap + " : un plafond accepte reste un plafond, jamais « pas de cap »")
        assert.equal(t.calls[0].err.kind, "too-large",
            "cap=" + cap + " : " + body.length + " unites sur un cap de " + cap)
    }
    for (const cap of [Number.MAX_SAFE_INTEGER, Number.MAX_VALUE, 2 ** 53]) {
        const huge = track({ maxResponseBytes: cap })
        huge.xhr._status = 200; huge.xhr._responseText = "ok"; huge.xhr._fireDone()
        assert.equal(huge.calls[0].type, "success",
            "cap=" + cap + " : un plafond énorme laisse passer un petit corps, "
            + "le plafond agit toujours — « pas de cap » est inatteignable")
    }
})

test("le timeout réseau est imposé par l'appelant (TimeoutTimer.qml)", () => {
    // Documentation executrice du contrat : c'est abort("timeout") depuis
    // QML qui produit kind "timeout", pas un timer interne.
    const { calls, handle } = track()
    handle.abort("timeout")
    assert.equal(calls[0].err.kind, "timeout")
    assert.match(calls[0].err.message, /timeout/)
})

// ===========================================================================
// 14. ABSENCE de tout mécanisme de timeout côté transport (T1)
// ===========================================================================
//
// Mesuré sur Qt 6.11.2, moteur QML, `QQmlXMLHttpRequest` :
//
//   1. `"timeout" in xhr === false` — la propriété `timeout` N'EXISTE PAS.
//      `xhr.timeout = n` crée une propriété PROPRE MORTE : elle se relit
//      sans effet. Exactement la même illusion que `xhr.onprogress`.
//   2. `ontimeout` n'est jamais dispatché par Qt.
//   3. Le moteur JS de QML n'a ni setTimeout ni clearTimeout.
//
// Conséquence : toute la branche `hasNativeTimeout` de net.js était INERTE en
// production. `options.timeoutMs` n'était donc qu'un calcul (`rawTimeout`,
// clamp `> 0`, `Math.ceil`, défaut 8000) dont le résultat était jeté.
//
// `options.timeoutMs` est SUPPRIMÉ. Le timeout réseau reste imposé par
// l'appelant : les 4 instances de `TimeoutTimer.qml` appellent
// `handle.abort("timeout")`, ce qui produit le même `err.kind` (test
// « le timeout réseau est imposé par l'appelant » plus haut).
//
// SENTINEL : valeur de départ que net.js n'écrit JAMAIS. `xhr.timeout ===
// SENTINEL` prouve donc « jamais posé », et pas « posé à une valeur
// négative » — ce qui vaut aussi bien sur un hôte qui expose `timeout`.
const TIMEOUT_SENTINEL = -1

// Un hôte qui EXPOSE `timeout` et `ontimeout`, comme un XHR de navigateur.
// C'est le seul hôte sur lequel l'ancien code écrivait : c'est donc le seul
// endroit où une régression se verrait.
function hostWithTimeout() {
    const xhr = makeQtXhr()
    xhr.timeout = TIMEOUT_SENTINEL   // rend `"timeout" in xhr` vrai
    xhr.ontimeout = null              // présent, comme sur un XHR de navigateur
    return xhr
}

test("net.js n'écrit JAMAIS un timeout, même sur un hôte qui l'expose", () => {
    // Test le plus fort possible : on équipe le mock de la propriété et du
    // handler que l'ancien code cherchait. Si quoi que ce soit les touche,
    // la boucle le voit. L'ancien code écrivait `xhr.timeout = timeoutMs`
    // ici : ce test aurait échoué.
    for (const ms of [0, 1, 1234, 1234.2, 60000, -5, "5000", true, Infinity, NaN]) {
        for (const opts of [{ timeoutMs: ms }, {}]) {
            const xhr = hostWithTimeout()
            const ctx = ctxWith(xhr)
            const calls = []
            ctx.httpGetAsync("https://mawaqit.net/x",
                (r) => calls.push({ type: "success", result: r }),
                (e) => calls.push({ type: "error", err: e }),
                Object.assign({ allowedHosts: ["mawaqit.net", "www.mawaqit.net"] }, opts))
            const tag = "timeoutMs=" + String(ms) + " options=" + JSON.stringify(opts)
            assert.equal(xhr.timeout, TIMEOUT_SENTINEL,
                tag + " : xhr.timeout ne doit jamais être écrit")
            assert.equal(xhr.ontimeout, null,
                tag + " : ontimeout ne doit jamais être enregistré")
            xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
            assert.equal(calls.length, 1, tag + " : un seul terminal")
            assert.equal(calls[0].type, "success",
                tag + " : l'option ne doit ni déclencher ni bloquer le règlement")
        }
    }
})

test("l'hôte QML réel reste intact : aucune propriété morte n'est créée", () => {
    // Le mock de production, sans `timeout` ni `ontimeout`. Même exigence,
    // mais vue du côté de l'hôte réel : l'affectation `xhr.timeout =
    // timeoutMs` y créait une propriété PROPRE, donc relisible — l'illusion
    // que le délai était posé.
    for (const opts of [{ timeoutMs: 1 }, { timeoutMs: 60000 }, {}]) {
        const xhr = makeQtXhr()
        const ctx = ctxWith(xhr)
        const calls = []
        ctx.httpGetAsync("https://mawaqit.net/x",
            (r) => calls.push({ type: "success", result: r }),
            (e) => calls.push({ type: "error", err: e }),
            Object.assign({ allowedHosts: ["mawaqit.net", "www.mawaqit.net"] }, opts))
        assert.equal("timeout" in xhr, false,
            "options=" + JSON.stringify(opts) + " : aucune propriété morte")
        assert.equal(xhr.ontimeout, undefined,
            "options=" + JSON.stringify(opts) + " : ontimeout absent")
        xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
        assert.equal(calls.length, 1, "options=" + JSON.stringify(opts))
        assert.equal(calls[0].type, "success", "options=" + JSON.stringify(opts))
    }
})

// ===========================================================================
// 15. applyHeaders et Accept-Encoding: identity
// ===========================================================================
//
// `xhr._headers` (la map du mock) ne prouve qu'une valeur FINALE : elle masque
// les doublons, les réordonnancements et les clés jamais passées à la
// plateforme. `headerTrace` enregistre l'ORDRE et le NOM EXACT de chaque
// `setRequestHeader`, ce qui permet des assertions bien plus fortes.

// `decorate(k)` permet de faire LEVER `setRequestHeader` pour une clé
// donnée (en-tête refusé par la plateforme) : la trace est empilée AVANT le
// throw, ce qui prouve que la clé a bien été tentée.
function headerTrace(opts, decorate) {
    const xhr = makeQtXhr()
    const trace = []
    const inner = xhr.setRequestHeader
    xhr.setRequestHeader = function(k, v) {
        trace.push([k, v])
        if (decorate && decorate(k)) throw new Error("en-tête refusé : " + k)
        return inner.call(xhr, k, v)
    }
    const ctx = ctxWith(xhr)
    const calls = []
    ctx.httpGetAsync("https://mawaqit.net/x",
        (r) => calls.push({ type: "success", result: r }),
        (e) => calls.push({ type: "error", err: e }),
        Object.assign({ allowedHosts: ["mawaqit.net", "www.mawaqit.net"] }, opts || {}))
    return { xhr, trace, calls, keys: trace.map((t) => t[0]) }
}

test("les en-têtes de l'appelant partent avec la clé et la valeur exactes", () => {
    const { trace, calls } = headerTrace({
        headers: { "Accept": "text/html", "X-Mawaqit-Trace": "1" },
    })
    // deepEqual sur la trace ENTIÈRE : prouve l'ordre (identity d'abord, puis
    // l'appelant), l'absence de doublon et l'absence de transformation de clé.
    assert.deepEqual(trace, [
        ["Accept-Encoding", "identity"],
        ["Accept", "text/html"],
        ["X-Mawaqit-Trace", "1"],
    ])
    assert.equal(calls.length, 0, "poser un en-tête ne règle pas la requête")
})

test("les en-têtes HÉRITÉS ne partent pas : Object.keys, pas for...in", () => {
    // `for (const k in headers)` parcourt la CHAÎNE DE PROTOTYPES : toute
    // propriété énumérable héritée devenait un en-tête. Les options viennent
    // d'objets littéraux QML, rien n'y interdit un prototype.
    const proto = { "X-From-Proto": "fuite", "X-Second-Proto": "fuite 2" }
    const headers = Object.create(proto)
    headers["Accept"] = "text/html"
    const { trace } = headerTrace({ headers })
    assert.deepEqual(trace, [
        ["Accept-Encoding", "identity"],
        ["Accept", "text/html"],
    ], "seules les propriétés PROPRES sont des en-têtes, trace=" + JSON.stringify(trace))
    assert.equal(trace.some((t) => t[0].indexOf("Proto") >= 0), false,
        "aucun en-tête issu de la chaîne de prototypes")
})

test("un Object.prototype pollué ne peut pas s'injecter en en-tête", () => {
    // Le cas limite de pollution : la propriété est sur le prototype de
    // TOUT objet, `headers` compris. Le test est synchrone (aucun await
    // entre le dépôt et le retrait) et le retrait est garanti par finally.
    const KEY = "X-Polluted-Prototype"
    Object.defineProperty(Object.prototype, KEY, {
        value: "fuite", enumerable: true, configurable: true, writable: true,
    })
    let trace = null
    try {
        trace = headerTrace({ headers: { "Accept": "text/html" } }).trace
    } finally {
        delete Object.prototype[KEY]
    }
    assert.equal(Object.prototype[KEY], undefined, "prototype restauré")
    assert.deepEqual(trace, [
        ["Accept-Encoding", "identity"],
        ["Accept", "text/html"],
    ], "trace=" + JSON.stringify(trace))
})

test("un Accept de l'appelant n'est ni écrasé ni dupliqué", () => {
    const { trace, xhr } = headerTrace({
        maxResponseBytes: 4096,
        headers: { "Accept": "text/html,application/xhtml+xml" },
    })
    const accepts = trace.filter((t) => t[0].toLowerCase() === "accept")
    assert.equal(accepts.length, 1,
        "exactement un Accept, trace=" + JSON.stringify(trace))
    assert.equal(accepts[0][1], "text/html,application/xhtml+xml")
    assert.equal(xhr._headers.Accept, "text/html,application/xhtml+xml",
        "la valeur de l'appelant doit rester celle qui part")
    assert.equal(xhr._headers["Accept-Encoding"], "identity",
        "l'injection identity ne doit produire aucun second Accept")
})

test("REGRESSION 406 : sans options.headers, aucun Accept n'est même tenté", () => {
    // L'ancien DEFAULT_HEADERS envoyait `Accept: application/json` inconditionnel
    // sur les deux fetches HTML (fallback, annonces). Or un 406 est classé
    // NON-retryable par Logic.isRetryableHttpStatus : un simple désaccord de
    // négociation de contenu désactivait la résilience du widget.
    // On asserte la TRACE, pas la map finale : « jamais appelé » est plus fort
    // que « absent de la map », et le nom d'en-tête est case-insensitive en
    // HTTP, donc la comparaison ignore la casse.
    const { trace, xhr } = headerTrace()
    assert.deepEqual(trace, [["Accept-Encoding", "identity"]],
        "sans options, le seul en-tête possible est Accept-Encoding: identity")
    assert.equal(trace.filter((t) => t[0].toLowerCase() === "accept").length, 0,
        "aucun Accept implicite, quelle que soit sa casse")
    assert.equal(xhr._headers.Accept, undefined)
    assert.equal(xhr._headers.accept, undefined)
    assert.equal(xhr._headers["Accept"], undefined)
})

test("Accept-Encoding: identity est posé même si le plafond est absent ou invalide", () => {
    // Le plafond par défaut est fail-closed (2 Mo) et `maxBytes` ne peut donc
    // jamais être <= 0 : l'injection est inconditionnelle. Un plafond
    // illisible ne doit surtout pas pouvoir la désactiver.
    const caps = [{}, { maxResponseBytes: -1 }, { maxResponseBytes: NaN },
        { maxResponseBytes: 0 }, { maxResponseBytes: "" },
        { maxResponseBytes: TWO_MB }]
    for (const opts of caps) {
        const { trace } = headerTrace(opts)
        // `trace.length >= 1 &&` évite un TypeError sur trace vide : une régression
        // doit se lire comme un message d'assertion, pas comme un crash.
        assert.equal(trace.length >= 1 && trace[0][0], "Accept-Encoding",
            "options=" + JSON.stringify(opts) + " : identity doit être posé en premier")
        assert.equal(trace.length >= 1 && trace[0][1], "identity",
            "options=" + JSON.stringify(opts))
    }
})

// SÉMANTIQUE RETENUE (T3) : `Accept-Encoding` est un en-tête de NÉGOCIATION
// DE TRANSPORT, détenu par le transport. Un `Accept-Encoding` fourni par
// l'appelant est IGNORÉ, quelle que soit sa casse, et un seul
// `Accept-Encoding: identity` part.
//
// Alternatives écartées :
//   - laisser passer (l'ancien comportement) : les noms d'en-têtes sont
//     case-insensitive en HTTP, donc `accept-encoding: gzip` annulait la
//     garantie ; QNAM décompresse alors que l'en-tête décrit les octets
//     FIL, et le contrôle `Content-Length` redevient un indice faux.
//   - réinjecter `identity` APRÈS applyHeaders : une plateforme HTTP peut
//     joindre les doublons (`gzip, identity`), ce qui laisse `gzip` négociable
//     — la garantie resterait rompue. Ignorer est la seule sémantique
//     vraiment étanche, et c'est celle des navigateurs, où `Accept-Encoding`
//     fait partie des noms d'en-têtes INTERDITS à `setRequestHeader`.
test("un Accept-Encoding de l'appelant est IGNORÉ : un seul identity part", () => {
    for (const name of ["Accept-Encoding", "accept-encoding", "ACCEPT-ENCODING",
        "aCcEpT-EnCoDiNg"]) {
        const { trace, xhr } = headerTrace({ headers: { [name]: "gzip" } })
        assert.deepEqual(trace, [["Accept-Encoding", "identity"]],
            name + " : le caller ne doit produire AUCUNE seconde ecriture, "
            + "trace=" + JSON.stringify(trace))
        assert.equal(xhr._headers["Accept-Encoding"], "identity",
            name + " : identity reste le seul Accept-Encoding qui part")
    }
})

test("ignorer l'Accept-Encoding du caller ne fait pas perdre ses autres en-têtes", () => {
    // Le refus est CIBLÉ : un objet d'en-têtes partiellement refusé doit
    // partir au complet, sinon on casserait les deux `Accept` de
    // PrayerFetcher (jsonHeaders / htmlHeaders) pour une seule clé fautive.
    const { trace, xhr } = headerTrace({
        headers: { "Accept": "application/json", "accept-encoding": "gzip, deflate" },
    })
    assert.deepEqual(trace, [
        ["Accept-Encoding", "identity"],
        ["Accept", "application/json"],
    ], "seul l'Accept-Encoding est ecarte, trace=" + JSON.stringify(trace))
    assert.equal(xhr._headers.Accept, "application/json")
    assert.equal(xhr._headers["Accept-Encoding"], "identity")
})

test("un setRequestHeader qui lève est avalé, les suivants partent quand même", () => {
    // Qt refuse certains en-têtes, et un navigateur lève sur un nom interdit :
    // applyHeaders doit swallow l'exception et poursuivre la boucle.
    const { trace, calls, xhr } = headerTrace(
        { headers: { "Forbidden-By-Platform": "x", "X-After": "ok" } },
        (k) => k === "Forbidden-By-Platform")
    assert.deepEqual(trace.map((t) => t[0]),
        ["Accept-Encoding", "Forbidden-By-Platform", "X-After"],
        "l'en-tête fautif est tenté, puis les suivants partent malgré l'exception")
    assert.equal(xhr._headers["X-After"], "ok")
    xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success",
        "un en-tête refusé ne doit pas dégénérer en erreur réseau")
})

test("un setRequestHeader qui lève toujours n'empêche pas la requête de partir", () => {
    // L'injection de identity est elle-même sous try/catch : une plateforme
    // qui refuse tout setRequestHeader ne doit pas rendre le transport
    // inutilisable.
    const { xhr, calls } = headerTrace({ headers: { "X-A": "1" } }, () => true)
    assert.equal(xhr._headers, undefined, "aucun en-tête n'a pu être posé")
    xhr._status = 200; xhr._responseText = "ok"; xhr._fireDone()
    assert.equal(calls.length, 1)
    assert.equal(calls[0].type, "success",
        "l'échec de setRequestHeader ne doit pas devenir une erreur réseau")
})
