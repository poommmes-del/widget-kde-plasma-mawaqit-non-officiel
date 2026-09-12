.pragma library

const DEFAULT_CACHE_TTL_MS = 24 * 60 * 60 * 1000
const DEFAULT_WEATHER_CACHE_TTL_MS = 45 * 60 * 1000
const DEFAULT_MAX_RETRY_COUNT = 3
const MAX_ANNOUNCEMENTS = 20
const MAX_ANNOUNCEMENT_TEXT_LENGTH = 1200
// F-08 : borne image (reprise par isSafeRemoteImageUrl) + plafond mémoire du
// JSON total du tableau normalisé (au-delà : troncature par la fin).
const MAX_ANNOUNCEMENT_IMAGE_LENGTH = 2048
const MAX_ANNOUNCEMENTS_JSON_BYTES = 256 * 1024
// TTL du cache annonces (identité slug+version+âge) — source de vérité
// unique ; le fetcher et l'hydratation du backend lisent cette valeur.
const ANNOUNCEMENTS_CACHE_TTL_MS = 5 * 60 * 1000
const MAX_HTML_PARSE_BYTES = 2 * 1024 * 1024  // 2MB cap, DoS defense
const MAX_SEARCH_INPUT_LENGTH = 256
const MAX_SEARCH_RESULTS = 25
const MAX_SEARCH_RESULT_TEXT_LENGTH = 160
// Bornes du DTO conf normalisé (F-16) : champs texte du payload distant.
const MAX_CONF_TEXT_LENGTH = 160
// Cap conf cache payload. Normal responses are <10KB. 256KB leaves headroom
// for unusual mosque pages (many announcements) but blocks a pathological
// response from filling the config file / disk.
const MAX_CONF_DATA_BYTES = 256 * 1024
// Endpoints de géolocalisation IP — HTTPS uniquement, centralisés ici.
// ipwho.is en primaire, ipapi.co en fallback. L'ancien endpoint HTTP
// (ip-api.com) est banni : ville transmise en clair sur le réseau.
const GEO_LOCATION_URLS = [
    "https://ipwho.is/",
    "https://ipapi.co/json/"
]

// Accesseur : les `const` top-level ne sont pas exposés sur le namespace
// .pragma library côté QML (ni sur le global du vm côté test) → seule une
// fonction est importable par MosqueSearchPane.
function geoLocationUrls() {
    return GEO_LOCATION_URLS.slice()
}

// TTL du cache annonces, en ms (5 min). Les `const` top-level n'étant pas
// exposés au namespace .pragma library côté QML, seul cet accesseur est
// importable — prière de ne pas re-dupliquer le nombre magic ailleurs.
function announcementsCacheTtlMs() {
    return ANNOUNCEMENTS_CACHE_TTL_MS
}

// Extrait la ville d'un payload géo JSON (les deux endpoints exposent un
// champ `city`). Tolère ipwho.is {success:false} → null → fallback caller.
function parseGeoCity(jsonText) {
    if (typeof jsonText !== "string") return null
    let data
    try {
        data = JSON.parse(jsonText)
    } catch (e) {
        return null
    }
    if (!data || typeof data !== "object") return null
    if (data.success === false) return null
    if (typeof data.city !== "string") return null
    const city = data.city.trim()
    return city.length > 0 ? city : null
}

const TIME_RE = /^\d{1,2}:\d{2}$/
// F-17 : validation Unicode du champ recherche (le README promet tous les
// scripts : arabe, cyrillique, chinois…). Sémantique whitelist : lettres
// (\p{L}), nombres (\p{N}), espace, -, ', ’, . — tout le reste (Cc, Cf,
// pictos…) est rejeté.
// Sonde empirique Qt 6.11 (qmltestrunner + net.test) : le flag u est accepté
// par V4 mais \p{...} lève « Invalid regular expression » → le constructeur
// est tenté (Node, Qt futurs) et l'on retombe sur une whitelist de ranges
// explicites sous QML V4. Les deux chemins concordent sur tous les cas de
// test partagés (tests/logic.test.mjs + tests/qml/tst_runtime.qml).
function buildSafeSearchRe() {
    try {
        // Classe : lettre, nombre, espace, -, apostrophe ASCII ’ typographique, point.
        return new RegExp("^[\\p{L}\\p{N} \\-'’." + "]+$", "u")
    } catch (e) {
        // Ranges explicites : latin accentué (Latin-1 + Extended-A), grec,
        // cyrillique, arabe (+ Supplement), Han. Les Cf/Cc nichés dans ces
        // ranges (U+0600-0605, U+061C, U+06DD…) sont éliminés au préalable
        // par UNSAFE_FORMAT_RE.
        return new RegExp("^[0-9A-Za-z \\-'’." +
            "\\u00C0-\\u024F\\u0370-\\u03FF\\u0400-\\u0481\\u048A-\\u04FF" +
            "\\u0600-\\u06FF\\u0750-\\u077F\\u4E00-\\u9FFF]+$")
    }
}
const SAFE_SEARCH_RE = buildSafeSearchRe()
// Rejet explicite des catégories Cc (contrôles) et Cf (formats) : soft
// hyphen, Cf arabes, zero-widths, bidi overrides (U+202E…), BOM,
// interlinéaires. La whitelist « accepte » — ce rejet rend explicite et
// engine-indépendant le refus des invisibles.
const UNSAFE_FORMAT_RE = /[\u0000-\u001F\u007F-\u009F\u00AD\u0600-\u0605\u061C\u06DD\u070F\u08E2\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u206F\uFEFF\uFFF9-\uFFFB]/

// Longueur en CODE POINTS. Array.from(string) est hors spec sous V4
// (il compte les unités UTF-16 — sonde qmltestrunner Qt 6.11) : comptage
// manuel des paires de surrogates, identique sous Node et QML.
function codePointLength(s) {
    let n = 0
    for (let i = 0; i < s.length; ++i) {
        const c = s.charCodeAt(i)
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length &&
            s.charCodeAt(i + 1) >= 0xDC00 && s.charCodeAt(i + 1) <= 0xDFFF) ++i
        ++n
    }
    return n
}

// Parseur URL strict et canonique (F-06) — source de vérité UNIQUE.
// Le moteur JS de QML (V4) n'expose pas de global URL fiable : parsing
// manuel, regex simples (compatibles Node ET QML V4 — vérifié qmltest).
// Retourne { canonical, lang, slug, isMobile } ou null :
// - protocole « https:// » exact en minuscules — http:// est REFUSÉ, jamais
//   substitué ici (normalizeMawaqitUrl garde son rôle legacy « préfixer
//   https:// » en amont, sans valider quoi que ce soit d'autre) ;
// - hostname exactement mawaqit.net ou www.mawaqit.net (allowlist stricte :
//   pas de sous-domaine, pas de mawaqit.net.evil.com, pas de port, pas de
//   credentials — tout écart dans la section autorité échoue la comparaison) ;
// - ni query (?), ni fragment (#) ;
// - chemin exactement /<lang>/<slug> ou /<lang>/m/<slug>, lang = 2 lettres
//   minuscules, slug = 1+ caractères [A-Za-z0-9._~-], rien de plus après
//   (chemin extra, segment vide et trailing slash donc rejetés) ;
// - canonical = https://mawaqit.net/<lang>/[m/]<slug>, www retiré.
const URL_LANG_RE = /^[a-z]{2}$/
const URL_SLUG_RE = /^[A-Za-z0-9._~-]+$/

function parseMawaqitUrl(raw) {
    if (typeof raw !== "string") return null
    const text = raw.trim()
    if (text.slice(0, 8) !== "https://") return null
    const rest = text.slice(8)
    const slash = rest.indexOf("/")
    const host = slash === -1 ? rest : rest.slice(0, slash)
    const path = slash === -1 ? "" : rest.slice(slash)
    if (host !== "mawaqit.net" && host !== "www.mawaqit.net") return null
    if (path.indexOf("?") !== -1 || path.indexOf("#") !== -1) return null
    const segments = path.split("/")
    // "/fr/slug" → ["", "fr", "slug"] ; "/fr/m/slug" → ["", "fr", "m", "slug"]
    let lang, slug, isMobile
    if (segments.length === 3) {
        lang = segments[1]
        slug = segments[2]
        isMobile = false
    } else if (segments.length === 4 && segments[2] === "m") {
        lang = segments[1]
        slug = segments[3]
        isMobile = true
    } else {
        return null
    }
    if (!URL_LANG_RE.test(lang) || !URL_SLUG_RE.test(slug)) return null
    return {
        canonical: "https://mawaqit.net/" + lang + "/" + (isMobile ? "m/" : "") + slug,
        lang: lang,
        slug: slug,
        isMobile: isMobile
    }
}

// Legacy : préfixe https:// si absent. NE valide rien (F-06) — la validation
// stricte appartient exclusivement à parseMawaqitUrl.
function normalizeMawaqitUrl(raw, fallbackUrl) {
    const text = (raw || "").trim()
    if (!text) return fallbackUrl || ""
    return text.indexOf("http://") === 0 || text.indexOf("https://") === 0 ? text : "https://" + text
}

function isValidMawaqitUrl(raw) {
    return parseMawaqitUrl(raw) !== null
}

function extractSlugFromMawaqitUrl(raw) {
    const parsed = parseMawaqitUrl(raw)
    return parsed ? parsed.slug : ""
}

function buildSearchApiUrl(slug) {
    return "https://mawaqit.net/api/2.0/mosque/search?word=" + encodeURIComponent(slug)
}

function buildWeatherApiUrl(mosqueUuid) {
    if (!mosqueUuid) return ""
    return "https://mawaqit.net/api/2.0/mosque/" + encodeURIComponent(mosqueUuid) + "/weather"
}

// Extract the mosque UUID from the mawaqit page HTML.
// mawaqit embeds it in the weather div's data-remote attribute:
//   <div id="weather" data-remote="/api/2.0/mosque/UUID/weather">
const MOSQUE_UUID_RE = /\/api\/2\.0\/mosque\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\/weather/i
function extractMosqueUuid(html) {
    if (!html) return ""
    const m = html.match(MOSQUE_UUID_RE)
    return m && m[1] ? m[1] : ""
}

// Parse mawaqit's weather payload:
//   {"temperature":23,"unit":"C","feeling":"hot","icon":"cloudy"}
// Returns { temp_C, weatherDesc, icon } in the shape the fetcher expects.
function parseMawaqitWeather(data) {
    if (!data || typeof data !== "object") return null
    const temp = Number(data.temperature)
    if (!Number.isFinite(temp)) return null
    const icon = (data.icon || "").toString()
    const feeling = (data.feeling || "").toString()
    return {
        temp_C: String(temp),
        weatherDesc: feeling ? [{ value: feeling }] : [],
        icon: icon,
    }
}

// Map mawaqit icon name → Plasma icon name.
// mawaqit returns short English tokens: sunny, cloudy, rainy, etc.
const MAWAQIT_ICON_MAP = {
    "sunny":            "weather-clear",
    "clear":            "weather-clear",
    "night-clear":      "weather-clear-night",
    "partly-cloudy":    "weather-few-clouds",
    "few-clouds":       "weather-few-clouds",
    "cloudy":           "weather-clouds",
    "overcast":         "weather-overcast",
    "rain":             "weather-showers",
    "showers":          "weather-showers",
    "drizzle":          "weather-showers",
    "snow":             "weather-snow",
    "thunder":          "weather-storm",
    "thunderstorm":     "weather-storm",
    "storm":            "weather-storm",
    "fog":              "weather-fog",
    "mist":             "weather-fog",
    "hail":             "weather-storm",
}
function mapMawaqitWeatherIcon(icon) {
    const key = (icon || "").toString().toLowerCase().trim()
    if (MAWAQIT_ICON_MAP[key]) return MAWAQIT_ICON_MAP[key]
    // Unknown: fall back to description-based matcher
    return mapWeatherDescToIcon(key)
}

// URL mobile : dérivée du parse canonique (F-06). Slug explicite prioritaire
// (branch search), sinon parse strict de l'URL — jamais de double /m/.
function buildMobilePageUrl(rawUrl, locale, slug) {
    const lang = ((locale || "fr").trim() || "fr").toLowerCase()
    if (slug) {
        return "https://mawaqit.net/" + lang + "/m/" + encodeURIComponent(slug)
    }
    const parsed = parseMawaqitUrl(rawUrl || "")
    if (!parsed) return ""
    return "https://mawaqit.net/" + parsed.lang + "/m/" + parsed.slug
}

function isSafeSearchInput(raw) {
    if (typeof raw !== "string") return false
    if (raw.length === 0) return false
    // F-17 : borne en CODE POINTS (pas en unités UTF-16 — pénaliserait
    // arbitrairement les scripts hors BMP).
    if (codePointLength(raw) > MAX_SEARCH_INPUT_LENGTH) return false
    // Rejet explicite Cc (contrôles CR/LF/NUL/TAB…) + Cf (zéro-widths,
    // bidi overrides type U+202E, BOM…) — cf. UNSAFE_FORMAT_RE.
    if (UNSAFE_FORMAT_RE.test(raw)) return false
    return SAFE_SEARCH_RE.test(raw)
}

function sanitizeSearchResults(raw) {
    if (!Array.isArray(raw)) return []
    const items = []
    for (let i = 0; i < raw.length && items.length < MAX_SEARCH_RESULTS; ++i) {
        const item = raw[i]
        if (!item || typeof item !== "object") continue
        const slug = (item.slug || "").toString()
            .trim()
            .replace(/[^A-Za-z0-9._~-]/g, "")
            .slice(0, MAX_SEARCH_RESULT_TEXT_LENGTH)
        if (!slug) continue
        items.push({
            name: (item.name || "").toString().trim().slice(0, MAX_SEARCH_RESULT_TEXT_LENGTH),
            slug: slug,
            localisation: (item.localisation || "").toString().trim().slice(0, MAX_SEARCH_RESULT_TEXT_LENGTH)
        })
    }
    return items
}

// F-08 : TYPES validés — title/content/updated non-chaîne → défaut "" (jamais
// .trim() sur un objet) ; id = number fini ou "" ; image bornée à 2048 car.
// ET filtrée par isSafeRemoteImageUrl (rejetée si host non sûr). Le JSON total
// du tableau normalisé est plafonné (troncature par la fin). La sortie est
// idempotente : la re-normaliser ne change rien (normalizeConfPayload la
// passe deux fois — extraction puis application).
function normalizeAnnouncements(raw) {
    if (!Array.isArray(raw)) return []
    const items = []
    for (let i = 0; i < raw.length; ++i) {
        if (items.length >= MAX_ANNOUNCEMENTS) break
        const item = raw[i]
        if (!item || typeof item !== "object") continue
        const title = typeof item.title === "string"
            ? item.title.trim().slice(0, MAX_ANNOUNCEMENT_TEXT_LENGTH) : ""
        const content = typeof item.content === "string"
            ? item.content.trim().slice(0, MAX_ANNOUNCEMENT_TEXT_LENGTH) : ""
        // Pas de troncature : une URL coupée est cassée ET pourrait tromper le
        // contrôle d'host — > 2048 car. (plafond de isSafeRemoteImageUrl) = rejet.
        const rawImage = typeof item.image === "string" ? item.image.trim() : ""
        const image = isSafeRemoteImageUrl(rawImage) ? rawImage : ""
        const updated = typeof item.updated === "string"
            ? item.updated.trim().slice(0, MAX_ANNOUNCEMENT_TEXT_LENGTH) : ""
        const id = (typeof item.id === "number" && Number.isFinite(item.id)) ? item.id : ""
        if (item.isDesktop === false || (!title && !content && !image)) continue
        items.push({
            id: id,
            title: title,
            content: content,
            image: image,
            updated: updated
        })
    }
    // Plafond mémoire global : tronquer d'abord, rejeter le reste.
    while (items.length > 0 && JSON.stringify(items).length > MAX_ANNOUNCEMENTS_JSON_BYTES) {
        items.pop()
    }
    return items
}

// UUID stricte du DTO conf (F-16) — même motif que la récupération météo du
// backend ; ancrée, hexadécimale, insensible à la casse.
const CONF_UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

function normalizeConfText(raw) {
    if (typeof raw !== "string") return ""
    return raw.trim().slice(0, MAX_CONF_TEXT_LENGTH)
}

function normalizeMosqueUuid(raw) {
    const value = typeof raw === "string" ? raw.trim() : ""
    return CONF_UUID_RE.test(value) ? value : ""
}

// Validation stricte du DTO conf AVANT application/cache (F-09, F-16).
// Retourne un objet strict (clés fixes) ou null si le payload est
// inutilisable. Règles :
// - name/city : chaînes bornées (160 car.), défaut "" ;
// - times : 5 ou 6 entrées valides (isValidTime) ; <5 ou >6 → null.
//   5 entrées ⇒ le champ séparé `shuruq` est obligatoire et valide ;
//   le résultat interne est toujours normalisé à 6 slots (shuruq inséré
//   en index 1, convention mapDailyPrayerTimes) ;
// - jumua/jumua2 : "" ou horaire valide, sinon null ;
// - uuid (ou mosqueUuid) : regex stricte, défaut "" ;
// - slug : doit égaler expectedSlug si fourni ; vide → complété par la
//   cible (le fallback HTML publie des confData sans slug) ;
// - announcements : normalisées via normalizeAnnouncements.
function normalizeConfPayload(raw, expectedSlug) {
    if (!raw || typeof raw !== "object") return null
    const rawTimes = raw.times
    if (!Array.isArray(rawTimes) || rawTimes.length < 5 || rawTimes.length > 6) return null
    const times = []
    for (let i = 0; i < rawTimes.length; ++i) {
        if (!isValidTime(rawTimes[i])) return null
        times.push(rawTimes[i])
    }
    let shuruq = typeof raw.shuruq === "string" ? raw.shuruq.trim() : ""
    if (times.length === 5) {
        // 5 slots = shuruq absent du tableau : le champ séparé est obligatoire.
        if (!isValidTime(shuruq)) return null
        times.splice(1, 0, shuruq)
    } else if (!shuruq) {
        // 6 slots : times[1] EST le shuruq (convention API/HTML).
        shuruq = times[1]
    }
    const jumua = typeof raw.jumua === "string" ? raw.jumua.trim() : ""
    if (jumua && !isValidTime(jumua)) return null
    const jumua2 = typeof raw.jumua2 === "string" ? raw.jumua2.trim() : ""
    if (jumua2 && !isValidTime(jumua2)) return null
    let slug = typeof raw.slug === "string" ? raw.slug.trim() : ""
    const target = typeof expectedSlug === "string" ? expectedSlug.trim() : ""
    if (target) {
        if (slug && slug !== target) return null
        slug = target
    }
    return {
        name: normalizeConfText(raw.name),
        city: normalizeConfText(raw.city),
        times: times,
        shuruq: shuruq,
        jumua: jumua,
        jumua2: jumua2,
        slug: slug,
        mosqueUuid: normalizeMosqueUuid(raw.mosqueUuid || raw.uuid),
        announcements: normalizeAnnouncements(raw.announcements)
    }
}

function extractConfFromSearchResponse(responseText, expectedSlug) {
    if (!responseText) return null
    try {
        const data = JSON.parse(responseText)
        if (!Array.isArray(data) || data.length === 0) return null
        let picked = data[0]
        if (expectedSlug) {
            picked = null
            for (let i = 0; i < data.length; ++i) {
                if ((data[i].slug || "") === expectedSlug) {
                    picked = data[i]
                    break
                }
            }
            if (!picked) return null
        }
        // F-09/F-16 : le DTO de l'API passe par la validation stricte — un
        // payload aux horaires invalides/malformés ne sort plus d'ici.
        return normalizeConfPayload({
            name: picked.name,
            city: picked.localisation,
            times: picked.times,
            shuruq: picked.shuruq,
            jumua: picked.jumua,
            jumua2: picked.jumua2,
            slug: picked.slug,
            mosqueUuid: picked.uuid,
            announcements: []
        }, expectedSlug)
    } catch (e) {
        return null
    }
}

// Compose the visible 6-slot prayer list for a single day from the raw
// API payload. Pure: no clock, no state lookup. Caller decides whether
// to apply the Friday Jumua substitution (typically when isFriday(date)
// is true AND the mosque publishes a Jumua time).
//
//   times:   string[]   e.g. ['05:30','06:15','13:00','16:00','19:30','21:00']
//            5 or 6 entries (5 = no shuruq in times[1], 6 = shuruq is times[1])
//   shuruq:  string     e.g. '06:15'  used to fill slot 1 if times has 5
//   jumua:   string     optional 'HH:MM', replaces slot 2 (Dhuhr) when present
//   isFriday: boolean   when true, slot 2 is replaced by `jumua`
//
// Returns: string[6] in order [Fajr, Shuruq, Dhuhr|Jumua, Asr, Maghrib, Isha]
//          or [] if times has fewer than 5 entries.
function mapDailyPrayerTimes(times, shuruq, jumua, isFriday) {
    const arr = Array.isArray(times) ? times : []
    if (arr.length >= 6) {
        const out = [arr[0], arr[1], arr[2], arr[3], arr[4], arr[5]]
        if (isFriday && jumua) out[2] = jumua
        return out
    }
    if (arr.length >= 5) {
        const out = [arr[0], shuruq || "", arr[1], arr[2], arr[3], arr[4]]
        if (isFriday && jumua) out[2] = jumua
        return out
    }
    return []
}

function isFriday(date) {
    return (date || new Date()).getDay() === 5
}

function computeNextPrayer(dailyPrayerTimes, nowDate) {
    if (!dailyPrayerTimes || dailyPrayerTimes.length < 6) {
        return null
    }
    for (let j = 0; j < 6; ++j) {
        if (!isValidTime(dailyPrayerTimes[j])) return null
    }
    const now = nowDate || new Date()
    for (let i = 0; i < 6; ++i) {
        // F-15 : l'horloge injectée traverse partout — la base des
        // candidats est TOUJOURS nowDate, jamais la date système.
        const candidate = timeToDate(dailyPrayerTimes[i], false, now)
        if (candidate > now) {
            return { index: i, time: dailyPrayerTimes[i], date: candidate }
        }
    }
    return { index: 0, time: dailyPrayerTimes[0], date: timeToDate(dailyPrayerTimes[0], true, now) }
}

function isValidTime(hhmm) {
    if (!TIME_RE.test(hhmm || "")) return false
    const parts = hhmm.split(":")
    const hour = Number(parts[0])
    const minute = Number(parts[1])
    return hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59
}

// Politique fuseau (F-15) : les horaires publiés par Mawaqit sont LOCAUX à
// la mosquée ; le widget les interprète dans le fuseau du POSTE, sans
// conversion (new Date + setHours = heure locale système). Une mosquée dans
// un autre fuseau affichera donc un countdown décalé — comportement historique
// conservé faute de fuseau IANA exposé par l'API.
// TODO(fuseau) : si l'API fournit un jour un fuseau (champ timezone/iana),
// convertir ici (baseDate en UTC + offset mosquée) et couvrir DST/fuseau
// différent par tests dédiés.
// baseDate explicite (défaut système pour compat) : tout appel métier passe
// _now()/nowDate — jamais de new Date() implicite dans les chemins testés.
// Détection duck-typée (pas instanceof Date) : les tests Node chargent
// logic.js via vm (realm distinct), et QML V4 a son propre objet Date.
function timeToDate(hhmm, addDay, baseDate) {
    const hasBase = baseDate && typeof baseDate.getTime === "function"
        && !isNaN(baseDate.getTime())
    const base = hasBase ? new Date(baseDate.getTime()) : new Date()
    if (!hhmm) return base;
    const parts = hhmm.split(":")
    const d = new Date(base.getTime())
    d.setSeconds(0)
    d.setMilliseconds(0)
    d.setHours(Number(parts[0]), Number(parts[1]), 0, 0)
    if (addDay) {
        d.setDate(d.getDate() + 1)
    }
    return d
}

function extractJsonObjectAt(html, startIndex) {
    if (startIndex < 0 || startIndex >= html.length) return null
    let depth = 0
    let inString = false
    let escaped = false
    let begin = -1
    let bytesScanned = 0
    for (let i = startIndex; i < html.length; ++i) {
        bytesScanned += 1
        // DoS defense: bail if we scan past the cap without closing the object
        if (bytesScanned > MAX_HTML_PARSE_BYTES) return null
        // Early-exit: </script> closes the marker block
        if (i + 9 <= html.length && html[i] === "<" &&
            html[i+1] === "/" && html[i+2] === "s" && html[i+3] === "c" &&
            html[i+4] === "r" && html[i+5] === "i" && html[i+6] === "p" &&
            html[i+7] === "t" && html[i+8] === ">") {
            if (depth === 0) return null  // nothing opened yet
            break
        }
        const ch = html[i]
        if (inString) {
            if (escaped) { escaped = false; continue; }
            if (ch === "\\") { escaped = true; continue; }
            if (ch === "\"") { inString = false; }
            continue
        }
        if (ch === "\"") { inString = true; continue; }
        if (ch === "{") {
            if (depth === 0) begin = i
            depth++
            continue
        }
        if (ch === "}") {
            depth--
            if (depth === 0 && begin >= 0) return html.slice(begin, i + 1)
        }
    }
    return null
}

function extractConfData(html) {
    if (!html) return null
    // Cap input size before scanning
    const capped = html.length > MAX_HTML_PARSE_BYTES ? html.slice(0, MAX_HTML_PARSE_BYTES) : html
    const markers = ["let confData =", "var confData =", "const confData ="]
    for (let i = 0; i < markers.length; ++i) {
        const marker = markers[i]
        const markerIndex = capped.indexOf(marker)
        if (markerIndex < 0) continue
        const objectStart = capped.indexOf("{", markerIndex + marker.length)
        if (objectStart < 0) continue
        const jsonBlock = extractJsonObjectAt(capped, objectStart)
        if (!jsonBlock) continue
        try {
            const conf = JSON.parse(jsonBlock)
            if (conf && typeof conf === "object") {
                conf.mosqueUuid = extractMosqueUuid(capped)
            }
            return conf
        } catch (e) {}
    }
    return null
}

function extractAnnouncementsFromHtml(html) {
    const conf = extractConfData(html)
    if (!conf) return []
    return normalizeAnnouncements(conf.announcements)
}

function isSafeRemoteImageUrl(raw) {
    const value = (raw || "").trim()
    if (!value) return false
    if (value.length > MAX_ANNOUNCEMENT_IMAGE_LENGTH) return false
    if (/^(?:javascript|data|file):/i.test(value)) return false
    // F-19 : pas de credentials — un '@' n'a rien à faire dans une URL
    // d'image (user:pass@host, user@host, ou '@' injecté en query/fragment).
    if (value.indexOf("@") !== -1) return false
    // Autorité isolée AVANT tout contrôle d'host : un port explicite
    // (':' après le host) est refusé. Un ':' dans le chemin/query reste
    // accepté (ce n'est pas un port).
    const m = /^https:\/\/([^\/?#]*)([\/?#]|$)/i.exec(value)
    if (!m) return false
    const authority = m[1]
    if (!authority || authority.indexOf(":") !== -1) return false
    // Allowlist mawaqit.net (et ses sous-domaines images./assets./cdn.).
    if (!/^(?:[\w-]+\.)?mawaqit\.net$/i.test(authority)) return false
    // Un chemin est exigé (l'host seul n'est pas une image).
    if (m[2] !== "/") return false
    return true
    // Risque résiduel ACCEPTÉ (non bloquant) : Qt suit les redirections HTTP
    // (301/302) du serveur mawaqit.net — une image allowlistée pourrait être
    // redirigée vers un host tiers au chargement par QML Image. Le contenu
    // reste affiché en lecture seule (Text.PlainText côté textes, pas de JS
    // distant exécuté), sourceSize borné côté vues.
}

// Order matters: more specific patterns first.
const WEATHER_DESC_PATTERNS = [
    [/partly cloudy/i, "weather-few-clouds"],
    [/overcast/i,      "weather-overcast"],
    [/clear|sunny/i,   "weather-clear"],
    [/thunder|storm/i, "weather-storm"],
    [/rain|drizzle/i,  "weather-showers"],
    [/snow/i,          "weather-snow"],
    [/fog|mist/i,      "weather-fog"],
    [/cloudy/i,        "weather-clouds"],
]

function mapWeatherDescToIcon(desc) {
    const value = (desc || "").toString()
    for (let i = 0; i < WEATHER_DESC_PATTERNS.length; i++) {
        if (WEATHER_DESC_PATTERNS[i][0].test(value)) return WEATHER_DESC_PATTERNS[i][1]
    }
    return "weather-few-clouds"
}

function capConfDataForCache(conf) {
    // Single error sentinel: null. Caller gates on `if (capped === null) return`
    // pour ne pas écrire une string vide qui écraserait un cache valide.
    // (Avant : "" pour input invalide, null pour payload > cap. Le caller
    // ratait le cas "" et stampait un cache vide sur disque.)
    if (!conf || typeof conf !== "object") return null
    let json = null
    try {
        json = JSON.stringify(conf)
    } catch (e) {
        return null
    }
    if (typeof json !== "string" || json.length === 0) return null
    if (json.length > MAX_CONF_DATA_BYTES) return null
    return json
}

function sanitizeWeatherForCache(current) {
    if (!current || typeof current !== "object") return null
    return {
        temp_C: typeof current.temp_C === "string" ? current.temp_C : String(current.temp_C || ""),
        weatherDesc: Array.isArray(current.weatherDesc) ? current.weatherDesc : [],
        icon: typeof current.icon === "string" ? current.icon : ""
    }
}

// Classification HTTP pour la politique de retry.
//   - 0 / undefined  → erreur transport (pas de réponse) → retryable
//   - 408 / 429      → timeout / rate-limit → retryable (transitoire)
//   - autres 4xx     → permanent (mosquée absente/interdite) → NON retryable
//   - 5xx / 3xx / ...→ transitoire serveur → retryable (comportement historique)
function isRetryableHttpStatus(status) {
    if (!status) return true
    if (status === 408 || status === 429) return true
    if (status >= 400 && status < 500) return false
    return true
}

function tryReadWeatherCache(settings, cityKey, schemaVersion, ttlMs) {
    if (!settings) return null
    const raw = settings.cachedWeatherData
    if (!raw) return null
    const tsSec = Number(settings.cachedWeatherDataTs || 0)
    const version = Number(settings.cachedWeatherDataVersion || 0)
    // Canonical key: cachedWeatherUuid. Legacy field cachedWeatherCity also
    // held a UUID since the mawaqit per-mosque weather API migration —
    // we keep reading it for backward compat. Schema version bump
    // invalidates entries written by the old city-keyed wttr.in path.
    const cachedKey = settings.cachedWeatherUuid || settings.cachedWeatherCity || ""
    const nowSec = Math.floor(Date.now() / 1000)
    const ageMs = Math.max(0, (nowSec - tsSec) * 1000)
    const fresh = version === schemaVersion && cachedKey === cityKey && ageMs <= ttlMs
    if (cachedKey !== cityKey) return null
    try { return { data: JSON.parse(raw), fresh: fresh } } catch (e) { return null }
}
