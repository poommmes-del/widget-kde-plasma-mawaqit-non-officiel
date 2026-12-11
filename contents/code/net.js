.pragma library

// net.js — couche de transport HTTP unique du plasmoid.
//
// Contrat : EXACTEMENT UN callback terminal (onSuccess ou onError) par
// requête, toujours. Tout événement ultérieur est ignoré grâce au
// drapeau `settled`. Chaque chemin terminal détache les handlers XHR
// (F-18) et démonte la connexion AVANT de notifier.

// === Plafonds et catalogue des erreurs ===

// Plafond mémoire PAR DÉFAUT : fail-closed. L'ancien `(options &&
// options.maxResponseBytes) || 0` faisait passer -1, NaN, "" et null
// à 0 = « pas de cap », donc la SEULE valeur censée être refusée était
// celle qui désactivait la garde. Une option absente ou illisible
// retombe donc ici au lieu de tout désactiver.
const DEFAULT_MAX_BYTES = 2 * 1024 * 1024

// Catalogue fermé des `err.kind`. `abort(reason)` ne doit pas pouvoir
// choisir un `kind` arbitraire : le `message` correspondant atterrit
// dans des Labels d'interface (MosqueSearchPane). Toute raison hors
// catalogue est ramenée à "aborted".
const KINDS = { "timeout": 1, "aborted": 1, "network": 1, "http": 1, "too-large": 1 }

// === TIMEOUT — pourquoi il n'y en a AUCUN ici ===
//
// Mesuré sur Qt 6.11.2 (moteur QML, /usr/lib/libQt6Qml.so.6) :
//
//   1. QQmlXMLHttpRequest n'expose NI la propriété `timeout` NI
//      l'événement `ontimeout`. `"timeout" in xhr === false`.
//      L'affectation `xhr.timeout = n` créait une propriété propre
//      MORTE : elle se relit sans effet. Elle donnait l'illusion que le
//      délai était posé, sans rien poser — exactement l'illusion de
//      `xhr.onprogress`, supprimé pour la même raison.
//   2. Le moteur JS de QML n'expose PAS setTimeout / clearTimeout /
//      setInterval (`typeof setTimeout === "undefined"`). Impossible de
//      poser un garde de temporisation en JavaScript dans ce fichier.
//
// Le timeout réseau est IMPOSÉ PAR L'APPELANT : les 4 instances de
// TimeoutTimer.qml appellent `handle.abort("timeout")`, ce qui produit
// exactement le même `err.kind`. C'est le mécanisme en place, il est
// testé, et il est le SEUL qui fonctionne.
//
// `options.onTimeout`, `options.timeoutMs`, la constante XHR_TIMEOUT_MS et
// la branche `hasNativeTimeout` ont donc été SUPPRIMÉS : ils ne pouvaient
// pas s'exécuter, et aucun appelant ne les fournissait. Une branche
// « gardée par la détection d'un hôte qui l'exposerait » resterait du code
// mort : elle donne l'illusion que le délai est posé sans jamais l'être.
// Un test structurel interdit leur réapparition.

// Compteur de requêtes : sert d'identifiant opaque retourné dans le
// handle, pour que l'appelant n'ait PAS à conserver le XHR (et donc son
// `responseText` complet) pour comparer deux requêtes. L'identité de
// l'objet handle suffit — l'`id` est là pour le diagnostic.
let reqSeq = 0

// En-têtes par appel. PLUS de DEFAULT_HEADERS : l'ancien en-tête
// `Accept: application/json` inconditionnel était envoyé sur les deux
// fetches HTML (fallback, annonces) et pouvait déclencher un 406, que
// Logic.isRetryableHttpStatus classe en non-retryable — donc un simple
// désaccord de négociation désactivait la résilience du widget.
//
// SÉMANTIQUE RETENUE pour `Accept-Encoding` : cet en-tête de négociation de
// transport est DÉTENU PAR LE TRANSPORT. Un `Accept-Encoding` fourni par
// l'appelant est IGNORÉ, quelle que soit sa casse, et un seul
// `Accept-Encoding: identity` part. Les noms d'en-têtes étant
// case-insensitive en HTTP, laisser passer `accept-encoding: gzip` annulait
// la garantie : QNAM décompresse alors que l'en-tête décrit les octets FIL,
// et le contrôle `Content-Length` redevient un indice faux. Réinjecter
// `identity` après cet en-tête ne convient pas non plus — une plateforme
// peut joindre les doublons (`gzip, identity`) et laisser `gzip` négociable.
// Ignorer est la seule sémantique étanche, et c'est celle des navigateurs,
// où `Accept-Encoding` est un nom d'en-tête INTERDIT à `setRequestHeader`.
//
// `Object.keys` et non `for...in` : `for...in` parcourt la chaîne de
// prototypes, donc une propriété énumérable héritée — pollution de
// `Object.prototype` comprise — deviendrait un en-tête. Les options viennent
// d'objets littéraux QML, mais rien ne les empêche d'être prototypés.
// NET-07 : noms d'en-tête = token HTTP strict (la regex rejette donc
// aussi "Accept-Encoding " avec espace final, qui contournait l'ancien
// filtre par égalité exacte). En-têtes détenus par le transport ou
// sensibles jamais fournis par l'appelant. Valeurs CR/LF/contrôles
// rejetées (injection d'en-tête).
const HEADER_NAME_RE = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/
const FORBIDDEN_HEADERS = {
    "host": 1, "authorization": 1, "cookie": 1,
    "content-length": 1, "connection": 1, "accept-encoding": 1,
}
const HEADER_VALUE_BAD_RE = /[\x00-\x1f\x7f]/

function applyHeaders(xhr, options) {
    const headers = (options && options.headers) || {}
    for (const k of Object.keys(headers)) {
        if (!HEADER_NAME_RE.test(k)) continue
        if (Object.prototype.hasOwnProperty.call(FORBIDDEN_HEADERS, String(k).toLowerCase())) continue
        if (HEADER_VALUE_BAD_RE.test(String(headers[k] === undefined || headers[k] === null ? "" : headers[k]))) continue
        // Best-effort (ARC-07) : un en-tête refusé par la plateforme ne
        // bloque pas la requête — aucun état ne dépend de ces en-têtes.
        try { xhr.setRequestHeader(k, headers[k]) } catch (e) {}
    }
}

function isList(x) {
    if (typeof Array !== "undefined" && Array.isArray) return Array.isArray(x)
    return x !== null && typeof x === "object" && typeof x.length === "number"
}

// NET-01/NET-02 : autorité strictement dans l'allowlist de l'appelant.
// Schéma https (casse libre), AUCUN userinfo, port 443 uniquement (ou
// absent), hôte exact (casse libre) parmi allowedHosts. Liste absente,
// vide ou illisible → false (fail-closed) : le transport ne déduit
// JAMAIS un hôte autorisé depuis l'URL elle-même.
function allowedAuthority(urlStr, allowedHosts) {
    if (!isList(allowedHosts) || allowedHosts.length === 0) return false
    const s = String(urlStr === undefined || urlStr === null ? "" : urlStr)
    if (s.slice(0, 8).toLowerCase() !== "https://") return false
    const rest = s.slice(8)
    let end = rest.length
    const seps = ["/", "?", "#"]
    for (let i = 0; i < seps.length; i++) {
        const idx = rest.indexOf(seps[i])
        if (idx >= 0 && idx < end) end = idx
    }
    const authority = rest.slice(0, end)
    if (!authority || authority.indexOf("@") >= 0) return false
    let host = authority
    const colon = authority.lastIndexOf(":")
    if (colon >= 0) {
        if (authority.slice(colon + 1) !== "443") return false
        host = authority.slice(0, colon)
    }
    if (!host) return false
    const h = host.toLowerCase()
    for (let i = 0; i < allowedHosts.length; i++) {
        const allowed = allowedHosts[i]
        if (typeof allowed === "string" && allowed.toLowerCase() === h) return true
    }
    return false
}

// NET-15 : Retry-After (delta-seconds ou HTTP-date), borné à 300 s.
function parseRetryAfterMs(value) {
    if (value === undefined || value === null) return undefined
    const s = String(value).trim()
    if (/^\d+$/.test(s)) return Math.min(parseInt(s, 10) * 1000, 300000)
    const t = Date.parse(s)
    if (typeof t !== "number" || !isFinite(t)) return undefined
    const delta = t - Date.now()
    if (delta < 0) return 0
    return Math.min(delta, 300000)
}

// Estimation du poids en octets UTF-8 d'une chaîne JS (UTF-16).
// Un .length UTF-16 est une borne INSUFFISANTE pour du contenu
// multi-octets ("é" = 1 unité UTF-16, 2 octets UTF-8) : on compte les
// octets, ce qui reste O(n) sans allocation.
// Un surrogate ISOLÉ vaut 3 octets (il est remplacé par U+FFFD à
// l'encodage) et ne consomme PAS le caractère suivant — l'ancienne
// version comptait 4 et sautait le suivant, ce qui décalait tout le
// décompte sur les chaînes contenant un surrogate isolé.
function utf8ByteLength(s) {
    let n = 0
    for (let i = 0; i < s.length; i++) {
        const c = s.charCodeAt(i)
        if (c < 0x80) n += 1
        else if (c < 0x800) n += 2
        else if (c >= 0xD800 && c <= 0xDBFF
                 && i + 1 < s.length
                 && s.charCodeAt(i + 1) >= 0xDC00
                 && s.charCodeAt(i + 1) <= 0xDFFF) { n += 4; i++ }
        else n += 3
    }
    return n
}

// httpGetAsync — XHR GET à settlement unique (F-01/F-02/F-11).
//
// Machine à états : pending → success | error | timeout | aborted | too-large.
//
// options.maxResponseBytes (défaut DEFAULT_MAX_BYTES, fail-closed) :
//   - INDICE d'en-tête : Content-Length > cap → too-large. Ce n'est
//     qu'un indice (voir Accept-Encoding plus bas) ;
//   - CONTRÔLE RÉEL : poids UTF-8 de `responseText` à chaque
//     readyState >= LOADING. C'est cette branche qui porte le plafond ;
//   - contrôle final idempotent sur le corps complet.
//
// err.kind : "timeout" | "aborted" | "network" | "http" | "too-large".
function httpGetAsync(url, onSuccess, onError, options) {
    const xhr = new XMLHttpRequest()
    const opts = options || {}
    const reqId = ++reqSeq
    let settled = false

    // INVARIANT : `maxBytes` est TOUJOURS strictement positif — soit rawMax
    // est un fini > 0, soit on retombe sur DEFAULT_MAX_BYTES (2 Mo). Aucun
    // « pas de cap » n'est atteignable, donc AUCUNE comparaison `maxBytes > 0`
    // ne doit être écrite ici : ce serait une condition morte, jamais fausse,
    // donc jamais testable, et indiscernable d'un vrai garde-fou à la
    // lecture. (Un test structurel interdit sa réapparition.)
    const rawMax = opts.maxResponseBytes
    const maxBytes = (typeof rawMax === "number" && isFinite(rawMax) && rawMax > 0)
        ? rawMax : DEFAULT_MAX_BYTES

    // Un identifiant d'erreur, construit sans exécution de code distant.
    const idError = function(kind, message, httpStatus, retryAfterMs) {
        const err = new Error(message)
        err.kind = kind
        if (httpStatus !== undefined) err.httpStatus = httpStatus
        if (retryAfterMs !== undefined) err.retryAfterMs = retryAfterMs
        return err
    }

    function detach() {
        // Best-effort (ARC-07) : si le XHR est déjà mort, rien à détacher.
        try { xhr.onreadystatechange = null } catch (e) {}
    }

    // DÉMONTER AVANT DE NOTIFIER. L'ordre inverse laissait le socket
    // ouvert si onError levait, et PrayerFetcher ouvre une seconde
    // connexion (fallback HTML) depuis ce callback : on ne veut pas que
    // la requête rejetée continue de diffuser en parallèle.
    function fail(kind, message, httpStatus, retryAfterMs) {
        if (settled) return
        settled = true
        detach()
        // Best-effort (ARC-07) : abort sur un transport déjà clos.
        try { xhr.abort() } catch (e) {}
        if (!onError) return
        onError(idError(kind, message, httpStatus, retryAfterMs))
    }

    // Seule URL que ce transport accepte. Les redirection sont suivies
    // par Qt SANS PRÉVENIR (mesuré : un 302 cross-host renvoie status
    // 200 et le corps de la destination) ; accepter du http en
    // entrée, c'est accepter un contenu en clair non vérifié.
    const urlStr = String(url === undefined || url === null ? "" : url)
    // NET-01 : l'URL initiale elle-même doit être dans l'allowlist de
    // l'appelant — le seul schéma https ne prouve rien sur la destination.
    if (!allowedAuthority(urlStr, opts.allowedHosts)) {
        settled = true
        if (onError) onError(idError("network", "disallowed url"))
        // I-1 : settlement SYNCHRONE — onError a déjà tourné. `settled:true`
        // permet à l'appelant de ne pas publier ce handle mort ni d'armer un
        // timer sur lui (drapeau ajouté avec le 3e membre : l'ancien handle
        // {abort, id} ne l'exposait pas).
        return { abort: function() {}, id: reqId, get settled() { return true } }
    }

    // open() et send() ne sont jamais garantis sans exception. Une
    // exception ici doit régler la requête SYNCHRONEMENT (network) :
    // sinon l'appelant — qui a déjà mis isLoading à true — reste bloqué
    // sur « Chargement… » avec ni handle ni timer.
    try {
        xhr.open("GET", urlStr)
        // Content-Length décrit les octets FIL. QNAM décompresse le
        // gzip, donc responseText est le corps EXPANSÉ : sans
        // `identity` l'en-tête sous-estime le poids réel et le contrôle
        // d'en-tête devient un indice faux. Le plafond reste assuré par
        // le contrôle incrémental du corps. Injection INCONDITIONNELLE :
        // `maxBytes` est > 0 par construction (cf. invariant du clamp), un
        // plafond illisible ne doit surtout pas pouvoir la désactiver.
        // Best-effort (ARC-07) : le plafond réel est le contrôle du corps
        // ci-dessous ; un refus ici ne doit pas bloquer la requête.
        try { xhr.setRequestHeader("Accept-Encoding", "identity") } catch (e) {}
        applyHeaders(xhr, opts)
    } catch (e) {
        settled = true
        if (onError) onError(idError("network", "network"))
        // I-1 : idem URL non https — settlement synchrone déjà effectué.
        return { abort: function() {}, id: reqId, get settled() { return true } }
    }

    // NET-15 : Retry-After capturé dès HEADERS_RECEIVED, joint à l'erreur.
    let retryAfterMs = undefined

    xhr.onreadystatechange = function() {
        if (settled) return

        // Plafond RÉEL, contrôle incrémental.
        // Qt ne dispatche PAS `onprogress` — la propriété n'existe pas
        // sur QQmlXMLHttpRequest, et l'ancienne affectation
        // `xhr.onprogress = …` créait une propriété morte. Le SEUL
        // crochet incrémental disponible est `onreadystatechange` en
        // LOADING (readyState 3), où `responseText` est déjà lisible et
        // croît à chaque chunk reçu (mesuré : 64 KiB à chaque top sur
        // un body de 1,25 MiB sans Content-Length). Sans ce contrôle, un
        // body sans Content-Length était bufferisé EN ENTIER dans
        // plasmashell avant tout abort. Le dépassement est borné à un
        // seul chunk.
        if (xhr.readyState >= XMLHttpRequest.LOADING) {
            let len = 0
            // NET-09 : corps illisible en LOADING = fail-closed too-large.
            // L'ancien `len = 0` laissait passer un corps que le transport
            // ne pouvait même pas mesurer.
            try { len = utf8ByteLength(xhr.responseText || "") }
            catch (e) { fail("too-large", "response too large"); return }
            if (len > maxBytes) { fail("too-large", "response too large"); return }
        }

        // Indice d'en-tête. Number.isFinite explicite : un en-tête
        // absent donne "" (mesuré), donc NaN, qui ne doit jamais passer
        // pour un poids réel.
        if (xhr.readyState >= XMLHttpRequest.HEADERS_RECEIVED) {
            let contentLength = 0
            try { contentLength = parseInt(xhr.getResponseHeader("Content-Length"), 10) } catch (e) {}
            if (Number.isFinite(contentLength) && contentLength > maxBytes) {
                fail("too-large", "response too large")
                return
            }
            if (retryAfterMs === undefined) {
                try { retryAfterMs = parseRetryAfterMs(xhr.getResponseHeader("Retry-After")) } catch (e) {}
            }
        }

        if (xhr.readyState !== XMLHttpRequest.DONE) return

        // Redirect suivi sans prévenir : l'URL FINALE doit être dans la
        // même allowlist que l'initiale (NET-01). NET-02 : responseURL
        // absent/vide = destination invérifiable → fail-closed ; l'ancien
        // fail-open acceptait silencieusement tout redirect sur Qt < 6.6.
        const finalUrl = xhr.responseURL
        if (!allowedAuthority(finalUrl === undefined || finalUrl === null ? "" : String(finalUrl), opts.allowedHosts)) {
            fail("network", "insecure redirect")
            return
        }

        if (xhr.status === 0) { fail("network", "network"); return }
        if (xhr.status < 200 || xhr.status >= 300) {
            // Statut numérique exposé pour la classification retryable
            // (Logic.isRetryableHttpStatus) côté PrayerFetcher. Il n'est
            // posé QUE pour le kind "http", donc httpStatus === 0
            // signifie fiablement « pas un statut HTTP ».
            fail("http", "http " + xhr.status, xhr.status, retryAfterMs)
            return
        }
        // NET-08 : Content-Type normalisé (sans paramètres, minuscules)
        // exposé dans le résultat ; si l'appelant a déclaré des types
        // attendus et que le serveur en envoie un autre, on refuse —
        // un HTML servi sur un endpoint JSON ne doit pas être parsé
        // comme JSON. Header absent : toléré (certains proxies le perdent).
        let contentType = ""
        try { contentType = String(xhr.getResponseHeader("Content-Type") || "").split(";")[0].trim().toLowerCase() } catch (e) {}
        const expectedTypes = opts.expectedContentTypes
        if (contentType && isList(expectedTypes) && expectedTypes.length > 0
                && expectedTypes.indexOf(contentType) < 0) {
            fail("network", "unexpected content type")
            return
        }
        const text = xhr.responseText || ""
        if (utf8ByteLength(text) > maxBytes) { fail("too-large", "response too large"); return }
        settled = true
        detach()
        if (onSuccess) onSuccess({ status: xhr.status, responseText: text, contentType: contentType, finalUrl: String(finalUrl) })
    }

    // La raison est normalisée sur le catalogue : elle ne peut pas
    // arbitrer un `kind` libre, dont le message est affiché. M1 : test de
    // propriété PROPRE — un lookup truthy laissait passer les clés
    // héritées d'Object.prototype ("constructor", "toString", "__proto__"…).
    function abort(reason) {
        if (settled) return
        const kind = Object.prototype.hasOwnProperty.call(KINDS, reason) ? reason : "aborted"
        fail(kind, kind)
    }

    try {
        xhr.send()
    } catch (e) {
        fail("network", "network")
    }

    // Le handle n'expose PAS le XHR. Comparer deux requêtes se fait par
    // identité de handle ou par `id` ; conserver `xhr` depuis un QML
    // property de longue durée pinnait le `responseText` complet (2 Mo
    // pour le fallback HTML) pour toute la vie de l'objet. F-18
    // devient donc littéralement vrai.
    //
    // I-1 : `settled` est OBSERVABLE — c'est la seule façon pour l'appelant
    // de savoir, AU RETOUR de l'appel, que la requête est déjà réglée
    // (fail() de send() plus bas peut notifier de façon synchrone). Sans ce
    // drapeau, PrayerFetcher publiait ce handle mort et armait un timer dont
    // l'abort ne concernait plus rien.
    return { abort: abort, id: reqId, get settled() { return settled } }
}
