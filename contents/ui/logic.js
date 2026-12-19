.pragma library

// NOTE : les TTL et le budget de réessai vivent désormais dans
// MawaqitBackend.qml (cacheTtlMs, weatherCacheTtlMs, maxRetryCount) et
// ANNOUNCEMENTS_CACHE_TTL_MS plus bas. Les anciennes constantes
// DEFAULT_CACHE_TTL_MS / DEFAULT_WEATHER_CACHE_TTL_MS /
// DEFAULT_MAX_RETRY_COUNT n'étaient référencées ni ici ni dans aucun .qml
// : on les a supprimées plutôt que de les laisser diverger en silence.
const MAX_ANNOUNCEMENTS = 20
const MAX_ANNOUNCEMENT_TEXT_LENGTH = 1200
// F-08 : borne image (reprise par isSafeRemoteImageUrl).
const MAX_ANNOUNCEMENT_IMAGE_LENGTH = 2048
// Plafond mémoire GLOBAL du JSON des annonces : supprimé (const + boucle de
// troncature + son test). Arithmétique : 20 éléments x (3 x 1200 car. de texte
// + 2048 car. d'image + surcoût JSON) ≈ 114 ko, toujours très en dessous de
// 256 ko — la boucle ne pouvait donc jamais tourner, et le test qui
// l'affirmait ne pouvait jamais échouer. Un plafond inatteignable est une
// promesse non tenue : les bornes qui EXISTENT (20 éléments, 1200 car. par
// champ texte, 2048 car. d'image) sont elles testées, et elles suffisent.
// TTL du cache annonces (identité slug+version+âge) — source de vérité
// unique ; le fetcher et l'hydratation du backend lisent cette valeur.
const ANNOUNCEMENTS_CACHE_TTL_MS = 5 * 60 * 1000
const MAX_HTML_PARSE_BYTES = 2 * 1024 * 1024  // 2MB cap, DoS defense
const MAX_SEARCH_INPUT_LENGTH = 256
const MAX_SEARCH_RESULTS = 25
const MAX_SEARCH_RESULT_TEXT_LENGTH = 160
// Bornes du DTO conf normalisé (F-16) : champs texte du payload distant.
const MAX_CONF_TEXT_LENGTH = 160
// Borne de ville géolocalisée : au-delà, ce n'est pas une ville.
const MAX_GEO_CITY_LENGTH = 64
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

// Rejet explicite des catégories Cc (contrôles) et Cf (formats) : soft
// hyphen, Cf arabes, zero-widths, bidi overrides (U+202E…), BOM,
// interlinéaires. La whitelist « accepte » — ce rejet rend explicite et
// moteur-indépendant le refus des invisibles.
//
// Déclaré ICI, et non au-dessus de buildSafeSearchRe(), parce que
// parseGeoCity() (juste plus bas) l'utilise : sous le moteur V4 de QML, lire
// un `const` avant sa déclaration est une TDZ qui remonte en AVERTISSEMENT au
// chargement de la bibliothèque (« Variable "UNSAFE_FORMAT_RE" is used before
// its declaration »). Sans effet à l'exécution — l'appel a lieu après le
// chargement du module — mais c'est du bruit dans le journal de plasmashell,
// et un jour un réordonnancement en ferait une vraie erreur.
// D2 : U+200C (ZWNJ) et U+200D (ZWJ) sont RETIRÉS de la plage
// \u200B-\u200F — ce sont des caractères légitimes et porteurs de sens en
// persan (séparateur de mots composés, ex. تهران), en indic et dans les
// emoji séquences. Les garder dans la liste rendait la recherche persane
// impossible et blankait des noms parfaitement sains. Restent rejetés :
// U+200B (ZWSP), U+200E/U+200F (LRM/RLM), bidi explicites et Cf dangereux.
const UNSAFE_FORMAT_RE = /[\u0000-\u001F\u007F-\u009F\u00AD\u0600-\u0605\u061C\u06DD\u070F\u08E2\u200B\u200E\u200F\u202A-\u202E\u2060-\u2064\u2066-\u206F\uFEFF\uFFF9-\uFFFB]/
const UNSAFE_FORMAT_RE_G = /[\u0000-\u001F\u007F-\u009F\u00AD\u0600-\u0605\u061C\u06DD\u070F\u08E2\u200B\u200E\u200F\u202A-\u202E\u2060-\u2064\u2066-\u206F\uFEFF\uFFF9-\uFFFB]/g

// D2/LOG-10 : strip (pas blanking) des contrôles bidi/format dans le texte
// DISTANT destiné à l'affichage (nom de mosquée, ville, annonces, feeling
// météo). Le caractère fautif part, le texte lisible reste — blanker tout
// le champ punissait le contenu sain pour un seul caractère hostile.
// ZWNJ/ZWJ préservés (voir UNSAFE_FORMAT_RE).
function stripDisplayControls(s) {
    if (typeof s !== "string") return ""
    return s.replace(UNSAFE_FORMAT_RE_G, "")
}

// LOG-10 : troncature en POINTS DE CODE — String.slice() coupe en unités
// UTF-16 et peut laisser un surrogate orphelin en fin de chaîne (rendu en
// � ou cassé selon le moteur). Même comptage manuel que codePointLength.
function sliceCodePoints(s, max) {
    if (typeof s !== "string") return ""
    if (max === undefined || max === null || max < 0) return s
    let n = 0
    let i = 0
    while (i < s.length && n < max) {
        const c = s.charCodeAt(i)
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length &&
            s.charCodeAt(i + 1) >= 0xDC00 && s.charCodeAt(i + 1) <= 0xDFFF) ++i
        ++i
        ++n
    }
    return s.slice(0, i)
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
    if (!city) return null
    // Un endpoint géo hostile/buggé peut renvoyer 400 Ko de texte en
    // bidi-override : la ville part dans searchField.text puis est
    // refusée par isSafeSearchInput avec un message trompeur. On borne
    // ET on rejette les caractères de format À LA SOURCE, où l'utilisateur
    // peut encore recevoir la vraie raison.
    if (UNSAFE_FORMAT_RE.test(city)) return null
    if (codePointLength(city) > MAX_GEO_CITY_LENGTH) return null
    return city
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
        // Classe : lettre (L), MARQUE COMBINANTE (M), nombre (N), espace,
        // -, apostrophe ASCII ’ typographique, point.
        //
        // \p{M} est INDISPENSABLE : sans lui la forme décomposée (NFD) de
        // toute lettre accentuée est rejetée — « Cafe » + U+0301, « Re
        // cherche » + U+0327 (cedille). C'est la forme que produisent le
        // presse-papier macOS/Safari, les PDF et beaucoup de données Apple.
        // Les marques ne sont pas non plus couvertes par UNSAFE_FORMAT_RE
        // (qui rejette Cc/Cf, pas Mn/Mc) : le refus venait donc bien de la
        // whitelist, pas d'un garde voisin.
        return new RegExp("^[\\p{L}\\p{M}\\p{N} \\-'’.\u200C\u200D]+$", "u")
    } catch (e) {
        // Ranges explicites : latin accentué (Latin-1 + Extended-A), grec,
        // cyrillique, hébreu, arabe (+ Supplement), devanagari, thaï, kana,
        // hangul, Han (+ Ext-A), PLUS les plages de marques combinantes
        // correspondantes. Les Cf/Cc nichés dans ces ranges
        // (U+0600-0605, U+061C, U+06DD…) sont éliminés au préalable
        // par UNSAFE_FORMAT_RE.
        // I2 : hébreu/thaï/devanagari/kana/hangul ajoutés — la liste ne
        // contenait QUE les marques de ces scripts, pas leurs lettres, alors
        // que le README promet tous les scripts (un utilisateur de Bangkok ou
        // Tel-Aviv voyait « Caractères non autorisés »). Bornes choisies
        // lettre/digit par lettre/digit : la ponctuation des blocs (U+0E3F
        // baht, U+0E4F, U+0964-0965, U+30FB…) reste refusée.
        return new RegExp("^[0-9A-Za-z \\-'’." +
            "\\u00C0-\\u024F\\u0370-\\u03FF\\u0400-\\u0481\\u048A-\\u04FF" +
            "\\u05D0-\\u05EA\\u05EF-\\u05F2" +
            "\\u0600-\\u06FF\\u0750-\\u077F" +
            "\\u0904-\\u0939\\u0958-\\u0961\\u0966-\\u096F" +
            "\\u0E01-\\u0E30\\u0E32-\\u0E33\\u0E40-\\u0E46\\u0E50-\\u0E59" +
            "\\u3041-\\u3096\\u309D-\\u309F\\u30A1-\\u30FA\\u30FC-\\u30FF" +
            "\\u1100-\\u11FF\\u3131-\\u318E\\uAC00-\\uD7A3" +
            "\\u3400-\\u4DBF\\u4E00-\\u9FFF" +
            "\\u0300-\\u036F\\u0483-\\u0489\\u0591-\\u05BD\\u0610-\\u061A" +
            "\\u064B-\\u065F\\u0670\\u06D6-\\u06DC\\u06DF-\\u06E4\\u06E7\\u06E8" +
            "\\u06EA-\\u06ED\\u0711\\u0730-\\u074A\\u07A6-\\u07B0" +
            "\\u0816-\\u0819\\u081B-\\u0823\\u0825-\\u0827\\u0829-\\u082D" +
            "\\u0900-\\u0903\\u093A-\\u094F\\u0951-\\u0957\\u0962-\\u0963" +
            "\\u0E31\\u0E34-\\u0E3A\\u0E47-\\u0E4E\\u200C\\u200D]+$")
    }
}
const SAFE_SEARCH_RE = buildSafeSearchRe()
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
// Borne de slug (voir parseMawaqitUrl). 128 couvre largement les slugs
// mawaqit réels (le plus long observé fait quelques dizaines de chars).
const MAX_SLUG_LENGTH = 128

function parseMawaqitUrl(raw) {
    if (typeof raw !== "string") return null
    const text = raw.trim()
    // RFC 3986 §3.1 : le schéma est case-insensitive.
    if (text.slice(0, 8).toLowerCase() !== "https://") return null
    const rest = text.slice(8)
    const slash = rest.indexOf("/")
    // RFC 3986 §3.2.2 : le host est case-insensitive (le segment de LANGUE
    // reste sensible à la casse — un chemin EST sensible à la casse).
    const host = (slash === -1 ? rest : rest.slice(0, slash)).toLowerCase()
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
    // Plafond de slug : le slug est persisté dans KConfig ET compose la
    // clé d'identité du cache annonces. Sans borne, un deep-link collé
    // dans la config produit une query ?word= de 5 Ko et une clé de
    // cache non bornée.
    if (slug.length > MAX_SLUG_LENGTH) return null
    // NET-03 : "." et ".." passent URL_SLUG_RE mais sont des segments
    // de chemin relatifs — jamais des slugs de mosquée.
    if (slug === "." || slug === "..") return null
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
    const text = typeof raw === "string" ? raw.trim() : ""
    if (!text) return fallbackUrl || ""
    // NET-16 : détection du schéma insensible à la casse (RFC 3986 §3.1).
    // « HTTPS://… » ne doit pas devenir « https://HTTPS://… ». Un http://
    // EXPLICITE est préservé tel quel (rejeté ensuite par parseMawaqitUrl) —
    // jamais upgradé silencieusement vers https.
    return /^https?:\/\//i.test(text) ? text : "https://" + text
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

// UUID stricte du DTO conf (F-16) — même motif que la récupération météo du
// backend : ancrée, hexadécimale, insensible à la casse. Déclarée juste avant
// son premier usage réel (buildWeatherApiUrl, puis normalizeMosqueUuid) :
// laissée en fin de fichier, QML V4 remonterait « used before its declaration »
// au chargement de la bibliothèque.
const CONF_UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

function buildWeatherApiUrl(mosqueUuid) {
    if (!mosqueUuid) return ""
    // Applique la regex que le module possède déjà : sans elle
    // buildWeatherApiUrl("..") produit /api/2.0/mosque/../weather, qu'un
    // normaliseur d'URL réduit à /api/2.0/weather.
    if (!CONF_UUID_RE.test(String(mosqueUuid))) return ""
    return "https://mawaqit.net/api/2.0/mosque/" + encodeURIComponent(mosqueUuid) + "/weather"
}

// Extract the mosque UUID from the mawaqit page HTML.
// mawaqit embeds it in the weather div's data-remote attribute:
//   <div id="weather" data-remote="/api/2.0/mosque/UUID/weather">
const MOSQUE_UUID_RE = /\/api\/2\.0\/mosque\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\/weather/i
function extractMosqueUuid(html) {
    if (typeof html !== "string" || !html) return ""
    const m = html.match(MOSQUE_UUID_RE)
    return m && m[1] ? m[1] : ""
}

// Sémantique UNIQUE d'une température, partagée par les trois chemins qui en
// produisent une (parseMawaqitWeather, sanitizeWeatherForCache,
// tryReadWeatherCache) : un NOMBRE fini, ou une CHAÎNE numérique bornée.
//
// `Number(x)` seul est un trou, et un trou qui s'affiche : Number(null) === 0,
// Number(true) === 1, Number(false) === 0, Number([]) === 0, Number("") === 0,
// Number("  ") === 0. Un cache KConfig corrompu {"temp_C":null} affichait donc
// « 0 °C » et {"temp_C":true} « 1 °C » — une valeur fausse, pas un détail de
// style : PrayerFetcher.qml fait `backend.temperature = (current.temp_C||"") +
// "°C"`, donc le nombre faux partait direct dans le Label.
// Le type est donc contrôlé en PREMIER (typeof), avant toute coercition, et
// la forme de la chaîne est contrainte par TEMP_NUMERIC_RE : pas d'exposant
// ("1e5"), pas d'hexadécimal ("0x1A"), pas de "Infinity"/"NaN", pas de vide,
// pas de "."/"1."/".5" (il faut un chiffre de part et d'autre du separateur).
// La longueur est bornee en plus : une chaîne de 10 000 chiffres n'est pas
// un nombre affichable, et Number() la parserait quand même.
// M2 : la plausibilité aussi est partagée par les deux branches — |t| ≤
// MAX_TEMP_ABS. Sans elle, la branche NOMBRE laissait passer 1e21, que
// String() rend "1e+21" : un exposant affiché, que la branche CHAÎNE
// refusait déjà par TEMP_NUMERIC_RE. Le refus ne peut pas dépendre du TYPE
// de la même valeur. 100 °C couvre tout l'intervalle réel (±90 records).
// Retour : la température normalisée en chaîne, ou null si la valeur n'est pas
// une température. null ≠ "" : le vide est un refus, pas un zéro.
const MAX_TEMP_STRING_LENGTH = 16
const MAX_TEMP_ABS = 100
const TEMP_NUMERIC_RE = /^-?\d+(?:\.\d+)?$/
function coerceTemperature(raw) {
    if (typeof raw === "number") {
        if (!isFinite(raw) || Math.abs(raw) > MAX_TEMP_ABS) return null
        return String(raw)
    }
    if (typeof raw !== "string") return null
    const t = raw.trim()
    if (t.length === 0 || t.length > MAX_TEMP_STRING_LENGTH) return null
    if (!TEMP_NUMERIC_RE.test(t)) return null
    const n = Number(t)
    if (!isFinite(n) || Math.abs(n) > MAX_TEMP_ABS) return null
    return String(n)
}

// Parse mawaqit's weather payload:
//   {"temperature":23,"unit":"C","feeling":"hot","icon":"cloudy"}
// Returns { temp_C, weatherDesc, icon } in the shape the fetcher expects.
function parseMawaqitWeather(data) {
    if (!data || typeof data !== "object") return null
    // La température est validée AVANT l'unité (ordre couvert par un test) :
    // un payload sans température exploitable reste null quelle que soit son
    // unité. Number(data.temperature) seul acceptait null/true/[] comme 0/1/0.
    const temp = coerceTemperature(data.temperature)
    if (temp === null) return null
    // typeof + borne : .toString() sur un objet donne "[object Object]"
    // (affiché tel quel par FullView), et la longueur n'était pas bornée.
    // Cohérent avec normalizeAnnouncements qui fait déjà ce contrôle.
    const icon = typeof data.icon === "string" ? sliceCodePoints(data.icon.trim(), 32) : ""
    const feeling = typeof data.feeling === "string" ? sliceCodePoints(stripDisplayControls(data.feeling.trim()), 64) : ""
    // Le champ s'appelle temp_C : une unité non-Celsius doit être
    // refusée plutôt qu'affichée tel quel ("68°C").
    if (data.unit !== undefined && String(data.unit).toUpperCase() !== "C") return null
    return {
        temp_C: temp,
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
    // hasOwnProperty EXPLICITE : sans lui, `MAWAQIT_ICON_MAP["constructor"]`
    // résout la fonction Object() du prototype et la retourne comme nom
    // d'icône. Le contenu distant contrôle `icon` (PrayerFetcher.qml
    // assigne le résultat à une property string) — donc un Function se
    // retrouve dans une chaîne QML.
    if (Object.prototype.hasOwnProperty.call(MAWAQIT_ICON_MAP, key)) {
        return MAWAQIT_ICON_MAP[key]
    }
    // Unknown: fall back to description-based matcher
    return mapWeatherDescToIcon(key)
}

// URL mobile : dérivée du parse canonique (F-06). Slug explicite prioritaire
// (branch search), sinon parse strict de l'URL — jamais de double /m/.
function buildMobilePageUrl(rawUrl, locale, slug) {
    const lang = ((locale || "fr").trim() || "fr").toLowerCase()
    if (slug) {
        // Valide avec les DEUX regex du module : sinon on émet des URLs
        // que notre propre parseur rejette (« /fra/m/abc », « a%20b »),
        // et le test de réutilisation fbUrl === annUrl casse en silence.
        if (!URL_LANG_RE.test(lang) || !URL_SLUG_RE.test(slug)) return ""
        if (slug === "." || slug === "..") return ""
        if (slug.length > MAX_SLUG_LENGTH) return ""
        return "https://mawaqit.net/" + lang + "/m/" + slug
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
    // typeof strict : .toString() sur un objet donne "[object Object]"
    // (affiché dans la liste), et sur {toString: 1} lève une TypeError
    // qui fait discarder toute la page de résultats + 3 réessais.
    const str = function (v) { return typeof v === "string" ? v : "" }
    const items = []
    for (let i = 0; i < raw.length && items.length < MAX_SEARCH_RESULTS; ++i) {
        const item = raw[i]
        if (!item || typeof item !== "object") continue
        // NET-03 validate-and-skip : un slug qui ne passe pas la regex
        // canonique fait sauter l'ENTRÉE entière. L'ancien nettoyage par
        // suppression de caractères transformait « ../../etc/passwd » en
        // « ....etcpasswd » — un slug différent, donc une autre mosquée.
        const slug = str(item.slug).trim()
        if (!slug || slug === "." || slug === "..") continue
        if (slug.length > MAX_SLUG_LENGTH) continue
        if (!URL_SLUG_RE.test(slug)) continue
        // D2 : strip des contrôles bidi/format (jamais blanking du champ),
        // troncature en points de code (pas de surrogate orphelin).
        let name = sliceCodePoints(stripDisplayControls(str(item.name).trim()), MAX_SEARCH_RESULT_TEXT_LENGTH)
        let localisation = sliceCodePoints(stripDisplayControls(str(item.localisation).trim()), MAX_SEARCH_RESULT_TEXT_LENGTH)
        items.push({ name: name, slug: slug, localisation: localisation })
    }
    return items
}

// Recherche locale de secours : la liste monde est un tableau de lignes
// compactes [slug, name, address, city, zipcode] (voir mosqueWorldData.js).
// L'index ci-dessous est construit une seule fois dans le panneau, puis purgé
// avec lui ; il n'est jamais persisté.
const MAX_WORLD_SEARCH_ENTRIES = 30000

function foldSearchText(raw) {
    if (typeof raw !== "string") return ""
    let s = raw.toLowerCase()
    if (typeof s.normalize === "function") {
        try {
            s = s.normalize("NFD").replace(/[\u0300-\u036f]/g, "")
        } catch (e) {
            // moteur sans normalize : repli sur la casse seule
        }
    }
    return s
}

function worldRowString(row, idx) {
    const v = row[idx]
    return typeof v === "string" ? v.trim() : ""
}

function worldRowCoordinate(row, idx) {
    const v = row[idx]
    return typeof v === "number" && Number.isFinite(v) ? v : null
}

// Coordonnées GPS du dataset monde : lat/lng finis et dans les bornes.
// Un payload géo sans coordonnées valides reste exploitable pour sa ville.
function parseGeoLocation(jsonText) {
    if (typeof jsonText !== "string") return null
    let data
    try {
        data = JSON.parse(jsonText)
    } catch (e) {
        return null
    }
    if (!data || typeof data !== "object") return null
    if (data.success === false) return null
    let city = ""
    if (data.city !== undefined && data.city !== null) {
        if (typeof data.city !== "string") return null
        const trimmed = data.city.trim()
        if (trimmed) {
            if (UNSAFE_FORMAT_RE.test(trimmed)) return null
            if (codePointLength(trimmed) > MAX_GEO_CITY_LENGTH) return null
            city = trimmed
        }
    }
    let latitude = null
    let longitude = null
    if (typeof data.latitude === "number" && Number.isFinite(data.latitude)
        && typeof data.longitude === "number" && Number.isFinite(data.longitude)
        && data.latitude >= -90 && data.latitude <= 90
        && data.longitude >= -180 && data.longitude <= 180) {
        latitude = data.latitude
        longitude = data.longitude
    }
    if (!city && latitude === null) return null
    return { city: city, latitude: latitude, longitude: longitude }
}

// Un « mot » commence après un séparateur. ASCII alphanumérique = mot ;
// tout code > 127 (arabe, etc.) est aussi un mot. Les caractères déjà foldés
// sont en minuscules, donc seul [a-z0-9] compte côté ASCII.
function isSearchWordChar(code) {
    if (code >= 48 && code <= 57) return true
    if (code >= 97 && code <= 122) return true
    return code > 127
}

function hasWordPrefix(hay, token) {
    if (!hay || !token) return false
    let from = 0
    while (true) {
        const idx = hay.indexOf(token, from)
        if (idx === -1) return false
        if (idx === 0 || !isSearchWordChar(hay.charCodeAt(idx - 1))) return true
        from = idx + 1
    }
}

// Rang d'un token : plus petit = plus pertinent. La ville qui COMMENCE par le
// token passe avant un début de mot dans le nom (Rueil pour « rue »), qui
// passe avant une sous-chaîne en milieu de ville (St-Jean-de-la-Ruelle,
// Teruel, Cintruénigo). Puis nom contient, adresse, slug, sous-chaîne brute.
function searchTokenTier(entry, token) {
    if (entry.zipHay === token || entry.cityHay === token) return 0
    if (entry.cityHay.indexOf(token) === 0) return 1
    if (hasWordPrefix(entry.nameHay, token)) return 2
    if (entry.cityHay.indexOf(token) !== -1) return 3
    if (entry.nameHay.indexOf(token) !== -1) return 4
    if (hasWordPrefix(entry.addressHay, token)) return 5
    if (hasWordPrefix(entry.slugHay, token)) return 6
    if (entry.hay.indexOf(token) !== -1) return 7
    return -1
}

function buildWorldSearchIndex(rows) {
    if (!Array.isArray(rows)) return []
    const out = []
    for (let i = 0; i < rows.length && out.length < MAX_WORLD_SEARCH_ENTRIES; ++i) {
        const row = rows[i]
        if (!Array.isArray(row)) continue
        const slug = worldRowString(row, 0)
        if (!slug || slug === "." || slug === "..") continue
        if (slug.length > MAX_SLUG_LENGTH) continue
        if (!URL_SLUG_RE.test(slug)) continue
        const name = sliceCodePoints(stripDisplayControls(worldRowString(row, 1)),
            MAX_SEARCH_RESULT_TEXT_LENGTH)
        if (!name) continue
        const address = sliceCodePoints(stripDisplayControls(worldRowString(row, 2)),
            MAX_SEARCH_RESULT_TEXT_LENGTH)
        const city = sliceCodePoints(stripDisplayControls(worldRowString(row, 3)),
            MAX_SEARCH_RESULT_TEXT_LENGTH)
        const zipcode = sliceCodePoints(stripDisplayControls(worldRowString(row, 4)), 32)
        let localisation = city
        if (zipcode) localisation = localisation ? localisation + " " + zipcode : zipcode
        localisation = sliceCodePoints(localisation, MAX_SEARCH_RESULT_TEXT_LENGTH)
        const nameHay = foldSearchText(name)
        const addressHay = foldSearchText(address)
        const cityHay = foldSearchText(city)
        const zipHay = foldSearchText(zipcode)
        const slugHay = foldSearchText(slug)
        out.push({
            slug: slug,
            name: name,
            localisation: localisation,
            lat: worldRowCoordinate(row, 5),
            lng: worldRowCoordinate(row, 6),
            nameHay: nameHay,
            addressHay: addressHay,
            cityHay: cityHay,
            zipHay: zipHay,
            slugHay: slugHay,
            hay: nameHay + " " + addressHay + " " + cityHay + " " + zipHay + " " + slugHay
        })
    }
    return out
}

function searchWorldMosques(index, query) {
    if (!Array.isArray(index) || typeof query !== "string") return []
    const cleaned = foldSearchText(stripDisplayControls(query)).trim()
    if (!cleaned) return []
    const tokens = cleaned.split(/\s+/)
    const matches = []
    for (let i = 0; i < index.length; ++i) {
        const entry = index[i]
        if (!entry || typeof entry !== "object" || typeof entry.hay !== "string") continue
        let score = 0
        let matched = true
        for (let t = 0; t < tokens.length; ++t) {
            const token = tokens[t]
            if (!token) continue
            const tier = searchTokenTier(entry, token)
            if (tier < 0) {
                matched = false
                break
            }
            score += tier
        }
        if (!matched) continue
        matches.push({ entry: entry, score: score, order: i })
    }
    // Tri pertinence puis ordre dataset (stable explicite, indépendant du
    // moteur JS). Le plafond s'applique APRÈS le tri : sinon les premiers
    // matches du fichier masquent les villes pertinentes.
    matches.sort(function(a, b) {
        if (a.score !== b.score) return a.score - b.score
        return a.order - b.order
    })
    const results = []
    for (let i = 0; i < matches.length && results.length < MAX_SEARCH_RESULTS; ++i) {
        const entry = matches[i].entry
        results.push({
            name: entry.name,
            slug: entry.slug,
            localisation: entry.localisation
        })
    }
    return results
}

// Géolocalisation : « Me localiser » remonte les 4 mosquées les plus proches
// du point IP, pas seulement celles de la ville exacte (Suresnes n'en contient
// qu'une). Distance haversine sur les coordonnées du dataset monde.
const DEFAULT_NEARBY_RESULTS = 4
const EARTH_RADIUS_KM = 6371

function isValidGeoCoordinate(latitude, longitude) {
    return typeof latitude === "number" && Number.isFinite(latitude)
        && typeof longitude === "number" && Number.isFinite(longitude)
        && latitude >= -90 && latitude <= 90
        && longitude >= -180 && longitude <= 180
}

function geoDistanceKm(lat1, lng1, lat2, lng2) {
    const toRad = Math.PI / 180
    const dLat = (lat2 - lat1) * toRad
    const dLng = (lng2 - lng1) * toRad
    let a = Math.sin(dLat / 2) * Math.sin(dLat / 2)
        + Math.cos(lat1 * toRad) * Math.cos(lat2 * toRad)
        * Math.sin(dLng / 2) * Math.sin(dLng / 2)
    if (a < 0) a = 0
    if (a > 1) a = 1
    return 2 * EARTH_RADIUS_KM * Math.asin(Math.sqrt(a))
}

function searchNearestMosques(index, latitude, longitude, limit) {
    if (!Array.isArray(index) || !isValidGeoCoordinate(latitude, longitude)) return []
    let max = DEFAULT_NEARBY_RESULTS
    if (limit !== undefined) {
        if (typeof limit !== "number" || !Number.isFinite(limit)) return []
        max = Math.floor(limit)
        if (max <= 0) return []
        if (max > MAX_SEARCH_RESULTS) max = MAX_SEARCH_RESULTS
    }
    const matches = []
    for (let i = 0; i < index.length; ++i) {
        const entry = index[i]
        if (!entry || typeof entry !== "object") continue
        if (!isValidGeoCoordinate(entry.lat, entry.lng)) continue
        const distance = geoDistanceKm(latitude, longitude, entry.lat, entry.lng)
        if (!Number.isFinite(distance)) continue
        matches.push({ entry: entry, distance: distance, order: i })
    }
    matches.sort(function(a, b) {
        if (a.distance !== b.distance) return a.distance - b.distance
        return a.order - b.order
    })
    const results = []
    for (let i = 0; i < matches.length && results.length < max; ++i) {
        const entry = matches[i].entry
        results.push({
            name: entry.name,
            slug: entry.slug,
            localisation: entry.localisation
        })
    }
    return results
}

// F-08 : TYPES validés — title/content/updated non-chaîne → défaut "" (jamais
// .trim() sur un objet) ; id = number fini ou "" ; image bornée à 2048 car.
// ET filtrée par isSafeRemoteImageUrl (rejetée si host non sûr). Le volume
// total est borné par le produit MAX_ANNOUNCEMENTS x (bornes par champ) —
// voir la note sur l'ancien plafond global, supprimé parce qu'inatteignable.
// La sortie est idempotente : la re-normaliser ne change rien
// (normalizeConfPayload la passe deux fois — extraction puis application).
function normalizeAnnouncements(raw) {
    if (!Array.isArray(raw)) return []
    const items = []
    for (let i = 0; i < raw.length; ++i) {
        if (items.length >= MAX_ANNOUNCEMENTS) break
        const item = raw[i]
        if (!item || typeof item !== "object") continue
        const title = typeof item.title === "string"
            ? sliceCodePoints(stripDisplayControls(item.title.trim()), MAX_ANNOUNCEMENT_TEXT_LENGTH) : ""
        const content = typeof item.content === "string"
            ? sliceCodePoints(stripDisplayControls(item.content.trim()), MAX_ANNOUNCEMENT_TEXT_LENGTH) : ""
        // Pas de troncature : une URL coupée est cassée ET pourrait tromper le
        // contrôle d'host — > 2048 car. (plafond de isSafeRemoteImageUrl) = rejet.
        const rawImage = typeof item.image === "string" ? item.image.trim() : ""
        const image = isSafeRemoteImageUrl(rawImage) ? rawImage : ""
        const updated = typeof item.updated === "string"
            ? sliceCodePoints(stripDisplayControls(item.updated.trim()), MAX_ANNOUNCEMENT_TEXT_LENGTH) : ""
        const id = (typeof item.id === "number" && Number.isFinite(item.id)) ? item.id : ""
        // La page mobile /m/<slug> liste les annonces `isMobile !== false`
        // (même si `isDesktop: false`) et exclut les desktop-only.
        if (item.isMobile === false || (!title && !content && !image)) continue
        items.push({
            id: id,
            title: title,
            content: content,
            image: image,
            updated: updated
        })
    }
    return items
}

function normalizeConfText(raw) {
    if (typeof raw !== "string") return ""
    return sliceCodePoints(stripDisplayControls(raw.trim()), MAX_CONF_TEXT_LENGTH)
}

function normalizeMosqueUuid(raw) {
    const value = typeof raw === "string" ? raw.trim() : ""
    // LOG-09 : forme canonique minuscules (l'API peut répondre en majuscules ;
    // l'uuid sert de clé d'identité météo/cache, une seule forme doit exister).
    return CONF_UUID_RE.test(value) ? value.toLowerCase() : ""
}

// LOG-09 : canonise un horaire accepté par isValidTime (« 5:00 », « 05:00 »,
// «  05:00  ») en « HH:MM » zéro-paddé. "" si invalide ou non-chaîne.
function canonicalTime(hhmm) {
    if (typeof hhmm !== "string") return ""
    const t = hhmm.trim()
    if (!isValidTime(t)) return ""
    const parts = t.split(":")
    const h = Number(parts[0])
    const m = Number(parts[1])
    return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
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
// Minutes depuis minuit pour un "HH:MM" déjà validé par isValidTime.
// Sert à ancrer le shuruq entre Fajr et Dhuhr (plutôt qu'à un index)
// et à vérifier la monotonie de la grille.
function minutesOfDay(hhmm) {
    const parts = hhmm.split(":")
    return Number(parts[0]) * 60 + Number(parts[1])
}

function normalizeConfPayload(raw, expectedSlug) {
    if (!raw || typeof raw !== "object") return null
    const rawTimes = raw.times
    if (!Array.isArray(rawTimes) || rawTimes.length < 5 || rawTimes.length > 6) return null
    const times = []
    for (let i = 0; i < rawTimes.length; ++i) {
        // LOG-09 : trim + canonisation « 5:00 » → « 05:00 ». isValidTime
        // seul laissait passer «  05:00  » (regex ancrée → rejet en fait)
        // et « 5:00 » persisté tel quel dans le cache.
        const c = canonicalTime(rawTimes[i])
        if (!c) return null
        times.push(c)
    }
    let shuruq = canonicalTime(raw.shuruq)
    // Le shuruq est validé AVANT la bifurcation 5/6 : sinon un shuruq
    // non vide mais invalide passe par `else if (!shuruq)` et ressort
    // tel quel, pour être persisté dans KConfig par capConfDataForCache.
    if (shuruq && !isValidTime(shuruq)) return null
    if (times.length === 5) {
        // 5 slots = shuruq absent du tableau : le champ séparé est obligatoire.
        if (!isValidTime(shuruq)) return null
        // L'ANCRAGE "Fajr <= Shuruq <= Dhuhr" n'a plus de garde propre. La
        // comparaison explicite a ete SUPPRIMEE : elle etait redondante.
        // Apres le splice ci-dessous la grille vaut [t0, shuruq, t1, ...],
        // donc
        //   s < t0  <=>  inversion a l'index 1
        //   s > t1  <=>  inversion a l'index 2
        // et la garde de monotonie du dessous renvoie deja le meme null.
        // Preuve : enumeration exhaustive de 10 077 696 triplets
        // (t0, t1, shuruq) sur la grille d'horaires reelle -> ZERO fixture
        // que l'ancrage refuse et que la monotonie accepte. La monotonie
        // est en revanche strictement plus generale (1 481 201 triplets
        // refuses par elle seule, dont toute grille 6 slots desordonnee
        // des le depart) : c'est elle qui porte le contrat.
        // Consequence cherchee : un fallback HTML qui publie une variante
        // 5-champs decalee (le splice positionnel suppose que l'index 1
        // etait Dhuhr) decalerait toute la grille d'un creneau — la
        // monotonie la refuse.
        times.splice(1, 0, shuruq)
    } else if (!shuruq) {
        // 6 slots : times[1] EST le shuruq (convention API/HTML).
        shuruq = times[1]
    }
    // LOG-09 : trim + canonisation, mais un jumua présent et invalide
    // reste un payload corrompu → null (comportement historique conservé).
    const rawJumua = typeof raw.jumua === "string" ? raw.jumua.trim() : ""
    if (rawJumua && !isValidTime(rawJumua)) return null
    let jumua = canonicalTime(rawJumua)
    const rawJumua2 = typeof raw.jumua2 === "string" ? raw.jumua2.trim() : ""
    if (rawJumua2 && !isValidTime(rawJumua2)) return null
    let jumua2 = canonicalTime(rawJumua2)
    // Monotonie : computeNextPrayer parcourt les index 0→5 en supposant
    // l'ordre croissant. Une grille désordonnée produit un compte à
    // rebours faux sans lever la moindre erreur — on la refuse ici.
    // C'est le SEUL porteur de l'ancrage Fajr <= Shuruq <= Dhuhr sur le
    // chemin 5 slots (voir plus haut) : elle est plus générale, elle attrape
    // aussi une grille 6 slots déjà désordonnée dès l'entrée.
    for (let i = 1; i < times.length; ++i) {
        if (minutesOfDay(times[i]) < minutesOfDay(times[i - 1])) return null
    }
    // LOG-03 : bornes Jumu'ah. La grille ci-dessus est monotone, mais la
    // substitution du vendredi remplace times[2] (Dhuhr) par jumua SANS
    // re-vérifier la monotonie : un jumua hors [Shuruq, Asr] cassait
    // l'invariant supposé par computeNextPrayer (countdown faux).
    // Hors bornes → jumua annulé (""), jumua2 borné par [jumua||Shuruq, Asr].
    const asrMin = minutesOfDay(times[3])
    if (jumua && (minutesOfDay(jumua) < minutesOfDay(shuruq) || minutesOfDay(jumua) > asrMin)) jumua = ""
    const jumuaLow = jumua || shuruq
    if (jumua2 && (minutesOfDay(jumua2) < minutesOfDay(jumuaLow) || minutesOfDay(jumua2) > asrMin)) jumua2 = ""
    // LOG-09 : un slug présent mais non-chaîne ne doit jamais contourner
    // le contrôle de mismatch ci-dessous. Arbitrage : un NOMBRE est coercé
    // en chaîne puis validé/mis en correspondance normalement (42 ≠ « x »
    // → null ; 42 = « 42 » → accepté, comportement historique du chemin
    // search) ; tout autre type présent (objet, tableau, booléen) → null.
    if (raw.slug !== undefined && raw.slug !== null &&
        typeof raw.slug !== "string" && typeof raw.slug !== "number") return null
    let slug = (typeof raw.slug === "string" ? raw.slug.trim()
        : (typeof raw.slug === "number" ? String(raw.slug) : ""))
    // Sans cible : ne tamponner un slug distant que s'il est canoniquement
    // valide (regex + ≤128 + pas un segment relatif).
    if (!expectedSlug && slug &&
        (slug.length > MAX_SLUG_LENGTH || slug === "." || slug === ".." || !URL_SLUG_RE.test(slug))) slug = ""
    const target = typeof expectedSlug === "string" ? expectedSlug.trim() : ""
    if (target) {
        // Comparaison INSENSIBLE A LA CASSE (F-16). Deux raisons :
        //  - parseMawaqitUrl PRESERVE la casse du slug (URL collee en casse
        //    mixte), donc `target` peut etre "MosqueEdeRueil" ;
        //  - la boucle de extractConfFromSearchResponse (:507) compare deja
        //    en minuscules pour trouver l'entree.
        // Une comparaison stricte ici rendait ce toLowerCase() INOBSERVABLE :
        // la boucle trouvait l'entree, puis ce validateur la rejetait sur la
        // casse, et la mosquee etait perdue en silence.
        // Le slug retenu reste `target` (forme canonique de l'URL) : il sert
        // de cle de cache et d'identite meteo, il ne doit donc pas dependre
        // de la casse reponsee par l'API distante.
        if (slug && slug.toLowerCase() !== target.toLowerCase()) return null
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
        // LOG-09 : `raw.mosqueUuid || raw.uuid` laissait un mosqueUuid
        // non-chaîne truthy (42) masquer un uuid valide. Premier CANDIDAT
        // CHAÎNE retenu, validé ensuite par normalizeMosqueUuid.
        mosqueUuid: normalizeMosqueUuid(
            typeof raw.mosqueUuid === "string" && raw.mosqueUuid.trim() ? raw.mosqueUuid
            : (typeof raw.uuid === "string" ? raw.uuid : "")),
        announcements: normalizeAnnouncements(raw.announcements)
    }
}

function extractConfFromSearchResponse(responseText, expectedSlug) {
    if (!responseText) return null
    try {
        const data = JSON.parse(responseText)
        if (!Array.isArray(data) || data.length === 0) return null
        let picked = null
        if (expectedSlug) {
            const want = expectedSlug.trim().toLowerCase()
            for (let i = 0; i < data.length; ++i) {
                // Une entrée null/primitive faisait exploser
                // `data[i].slug` (TypeError avalé par le catch → null
                // pour une réponse pourtant correcte).
                const e = data[i]
                if (!e || typeof e !== "object") continue
                if (String(e.slug || "").trim().toLowerCase() === want) {
                    picked = e
                    break
                }
            }
            if (!picked) return null
        } else {
            // Premier objet valide — data[0] peut être null.
            for (let i = 0; i < data.length; ++i) {
                if (data[i] && typeof data[i] === "object") { picked = data[i]; break }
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
// LOG-03 défense en profondeur : la substitution Jumu'ah ne casse jamais
// la monotonie de la grille affichée. Hors [Shuruq, Asr] → pas de
// substitution (le Dhuhr normal reste affiché). Voisins invalides →
// comportement historique (substitution brute) préservé.
function applyJumuaBounded(out, jumua, isFriday) {
    if (!isFriday || !jumua) return
    if (isValidTime(out[1]) && isValidTime(out[3]) && isValidTime(jumua)) {
        const m = minutesOfDay(jumua)
        if (m < minutesOfDay(out[1]) || m > minutesOfDay(out[3])) return
    }
    out[2] = jumua
}

function mapDailyPrayerTimes(times, shuruq, jumua, isFriday) {
    const arr = Array.isArray(times) ? times : []
    if (arr.length >= 6) {
        const out = [arr[0], arr[1], arr[2], arr[3], arr[4], arr[5]]
        applyJumuaBounded(out, jumua, isFriday)
        return out
    }
    if (arr.length >= 5) {
        const out = [arr[0], shuruq || "", arr[1], arr[2], arr[3], arr[4]]
        applyJumuaBounded(out, jumua, isFriday)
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
    // Un créneau peut être un nombre, un tableau ou un objet selon l'API
    // distante. Le seul test de regex ne suffit PAS : TIME_RE.test()
    // applique ToString() à son argument, donc ["16:00"] se covertit en
    // "16:00" et passe la regex — puis .split() explose (B1). Le garde
    // de type doit précéder le test de regex, pas le doubler.
    if (typeof hhmm !== "string") return false
    if (!TIME_RE.test(hhmm)) return false
    // TIME_RE est ANCRÉE : un seul deux-points est garanti par le motif, donc
    // parts a toujours exactement 2 éléments. L'ancien garde
    // `if (parts.length !== 2) return false` était inatteignable — garde de
    // défense réflexe, redondante avec la regex. Le contrat « un deux-points,
    // rien d'autre » est désormais porté par le test qui vérifie que TOUTE
    // chaîne acceptée par TIME_RE se découpe en 2.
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
    // LOG-16 : entrée invalide → Date(NaN) explicite, jamais d'exception
    // (un number.split explosait) ni d'heure fabriquée par débordement
    // setHours(25, 99). Les appelants comparent en NaN-safe (> now faux).
    if (!isValidTime(hhmm)) return new Date(NaN)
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
        const ch = html[i]
        if (inString) {
            if (escaped) { escaped = false; continue; }
            if (ch === "\\") { escaped = true; continue; }
            if (ch === "\"") { inString = false; }
            continue
        }
        // Early-exit: </script> closes the marker block.
        // Placé APRÈS la branche inString : un "</script>" légitime
        // à l'intérieur d'une chaîne JSON (échappé ou non) faisait
        // avorter tout le parse et rendait extractConfData → null.
        if (i + 9 <= html.length && ch === "<" &&
            html[i+1] === "/" && html[i+2] === "s" && html[i+3] === "c" &&
            html[i+4] === "r" && html[i+5] === "i" && html[i+6] === "p" &&
            html[i+7] === "t" && html[i+8] === ">") {
            if (depth === 0) return null  // nothing opened yet
            break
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

// Mawaqit v4.134+ a retiré `confData = {...}` de la page publique et publie
// désormais un calendrier annuel chiffré (XOR + base64) dans
// `<script id="screen-payload">`. Les constantes ci-dessous reproduisent le
// déchiffreur du bundle public (8037 de 3109.*.js) ; les horaires du jour
// sont ensuite tirés de calendar[month][day] comme le fait l'application.
const SCREEN_PAYLOAD_KEY = "k3Yq9vT2mW8xR4pL7nB1cZ6hJ0sD5fGa"
const SCREEN_PAYLOAD_RE = /<script\b[^>]*\bid\s*=\s*["']screen-payload["'][^>]*>([\s\S]*?)<\/script>/i

function base64CharValue(code) {
    if (code >= 65 && code <= 90) return code - 65
    if (code >= 97 && code <= 122) return code - 71
    if (code >= 48 && code <= 57) return code + 4
    if (code === 43) return 62
    if (code === 47) return 63
    return -1
}

// Décodeur base64 pur JS : QML V4 n'expose pas atob de façon garantie.
// Retourne la chaîne binaire (un char par octet) ou null si invalide.
function decodeBase64Binary(raw) {
    if (typeof raw !== "string") return null
    const s = raw.replace(/\s+/g, "")
    if (!s || s.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(s)) return null
    let out = ""
    for (let i = 0; i < s.length; i += 4) {
        const c0 = base64CharValue(s.charCodeAt(i))
        const c1 = base64CharValue(s.charCodeAt(i + 1))
        if (c0 < 0 || c1 < 0) return null
        const pad2 = s.charAt(i + 2) === "="
        const pad3 = s.charAt(i + 3) === "="
        if (pad2 && !pad3) return null
        if (pad2 && i + 4 !== s.length) return null
        const c2 = pad2 ? 0 : base64CharValue(s.charCodeAt(i + 2))
        const c3 = pad3 ? 0 : base64CharValue(s.charCodeAt(i + 3))
        if (c2 < 0 || c3 < 0) return null
        out += String.fromCharCode((c0 << 2) | (c1 >> 4))
        if (!pad2) out += String.fromCharCode(((c1 & 15) << 4) | (c2 >> 2))
        if (!pad3) out += String.fromCharCode(((c2 & 3) << 6) | c3)
    }
    return out
}

function decryptScreenPayload(encoded) {
    const binary = decodeBase64Binary(encoded)
    if (!binary || binary.length <= 16) return null
    let plain = ""
    for (let s = 16; s < binary.length; ++s) {
        const o = s - 16
        plain += String.fromCharCode(
            binary.charCodeAt(s) ^ binary.charCodeAt(o % 16)
            ^ SCREEN_PAYLOAD_KEY.charCodeAt(o % 32))
    }
    try {
        const payload = JSON.parse(plain)
        return payload && typeof payload === "object" ? payload : null
    } catch (e) {
        return null
    }
}

function decodeHtmlEntities(raw) {
    return raw.replace(/&(#x[0-9a-f]+|#\d+|amp|quot|apos|lt|gt|nbsp);/gi,
        function(match, entity) {
            const e = entity.toLowerCase()
            if (e === "amp") return "&"
            if (e === "quot") return "\""
            if (e === "apos") return "'"
            if (e === "lt") return "<"
            if (e === "gt") return ">"
            if (e === "nbsp") return " "
            let code = NaN
            if (e.indexOf("#x") === 0) code = parseInt(e.slice(2), 16)
            else if (e.charAt(0) === "#") code = parseInt(e.slice(1), 10)
            if (!isFinite(code) || code < 32 || code > 0xffff) return match
            return String.fromCharCode(code)
        })
}

function extractMosqueNameFromHtml(html) {
    const m = html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i)
    if (!m) return ""
    const text = decodeHtmlEntities(m[1].replace(/<[^>]*>/g, " "))
    return text.replace(/\s+/g, " ").trim()
}

function extractScreenPayloadConf(html, nowDate) {
    const m = SCREEN_PAYLOAD_RE.exec(html)
    if (!m) return null
    const payload = decryptScreenPayload(m[1].trim())
    if (!payload || !Array.isArray(payload.calendar)) return null
    const now = nowDate && typeof nowDate.getMonth === "function"
        && typeof nowDate.getDate === "function" ? nowDate : new Date()
    const month = payload.calendar[now.getMonth()]
    if (!month || typeof month !== "object") return null
    const times = month[String(now.getDate())]
    if (!Array.isArray(times) || times.length < 5 || times.length > 6) return null
    return {
        name: extractMosqueNameFromHtml(html),
        city: "",
        times: times.slice(),
        shuruq: times.length === 6 ? times[1] : "",
        jumua: typeof payload.jumua === "string" ? payload.jumua : "",
        jumua2: typeof payload.jumua2 === "string" ? payload.jumua2 : "",
        mosqueUuid: extractMosqueUuid(html),
        announcements: []
    }
}

const CONF_DATA_ASSIGN_RE = /\b(?:(?:let|var|const)\s+)?confData\s*=\s*/g
function extractConfData(html, nowDate) {
    if (!html) return null
    // Cap input size before scanning
    const capped = html.length > MAX_HTML_PARSE_BYTES ? html.slice(0, MAX_HTML_PARSE_BYTES) : html
    // TST-05 : séparateur flexible (espaces/retours de ligne quelconques,
    // « let confData={…} », affectation nue) via regex à bornes de mot —
    // l'ancien indexOf("let confData =") exact ratait toute page minifiée
    // et le test qui validait l'espacement exact entérinait la fragilité.
    // \b devant confData rejette myconfData/confData2.
    CONF_DATA_ASSIGN_RE.lastIndex = 0
    let m
    while ((m = CONF_DATA_ASSIGN_RE.exec(capped)) !== null) {
        const markerIndex = m.index
        const objectStart = capped.indexOf("{", markerIndex + m[0].length)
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
    return extractScreenPayloadConf(capped, nowDate)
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
    const m = /^https:\/\/([^\/?#]+)(\/[^\/?#][^?#]*)?/i.exec(value)
    if (!m) return false
    const authority = m[1]
    if (!authority || authority.indexOf(":") !== -1) return false
    // Allowlist mawaqit.net (et ses sous-domaines images./assets./cdn.).
    if (!/^(?:[\w-]+\.)?mawaqit\.net$/i.test(authority)) return false
    // Un VRAI chemin est exigé (M3) : l'host seul, un slash nu ou un double
    // slash ne sont pas une image — « https://mawaqit.net/ » téléchargerait
    // la page d'accueil.
    if (!m[2]) return false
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
    [/rain|drizzle|shower/i,  "weather-showers"],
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

// LOG-12 : copie destinée au cache KConfig — les annonces embarquées dans
// le payload conf en sont RETIRÉES (elles ont leur propre cache horodaté).
// Sans cela, chaque hydratation du cache conf re-tamponnait la fraîcheur
// des annonces embarquées (double source de vérité, annonces fantômes
// « fraîches » pour toujours). Copie superficielle : l'original (et son
// tableau d'annonces) n'est jamais muté.
function confForCache(conf) {
    if (!conf || typeof conf !== "object") return null
    const copy = Object.assign({}, conf)
    copy.announcements = []
    return copy
}

// LOG-05 : fraîcheur d'un timestamp cache, tolérance de dérive d'horloge
// bornée. Un ts dans le FUTUR lointain (snapshot VM restauré, horloge
// système reculée) ne doit jamais rester « frais » éternellement —
// l'ancien Math.max(0, age) clamped rendait age=0 pour toujours.
// Fenêtre acceptée : age ∈ [-60000 ms, ttlMs] ; ts ≤ 0 → jamais frais.
function cacheAgeFresh(tsSec, nowSec, ttlMs) {
    const ts = Number(tsSec)
    const now = Number(nowSec)
    if (!isFinite(ts) || !isFinite(now) || ts <= 0) return false
    const ageMs = (now - ts) * 1000
    return ageMs >= -60000 && ageMs <= ttlMs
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
    // COPIE, pas alias : sans cela l'appelant peut muter le tableau
    // "sanitisé" après coup. Elements type-checkés et bornés — la valeur
    // part en KConfig, donc elle doit être bornée ici.
    const desc = []
    if (Array.isArray(current.weatherDesc)) {
        for (let i = 0; i < current.weatherDesc.length && i < 4; ++i) {
            const v = current.weatherDesc[i]
            if (v && typeof v === "object" && typeof v.value === "string") {
                desc.push({ value: sliceCodePoints(stripDisplayControls(v.value), 64) })
            }
        }
    }
    return {
        // "" reste la sentinelle « pas de température » (elle est ce que
        // FullView affiche en « °C » sans nombre). Elle ne doit JAMAIS
        // pouvoir redevenir 0 : l'ancien `String(current.temp_C || "")`
        // transformait le nombre 0 en "" (0 est falsy) ET le "" en 0 au
        // relecture (Number("") === 0) — un 0 °C légitime s'affichait donc
        // par un raccourci accidentel. tryReadWeatherCache refusant désormais
        // "", un "" écrit ici serait un cache mort (refetch à chaque cycle) :
        // coerceTemperature renvoie "0" pour 0, et "" seulement pour un champ
        // absent ou non numérique — où c'est bien la valeur à afficher.
        temp_C: coerceTemperature(current.temp_C) || "",
        weatherDesc: desc,
        icon: typeof current.icon === "string" ? current.icon.slice(0, 32) : ""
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

// I-3 : lecture via getter `read(key, fallback)` — jamais un objet settings
// direct. En production le caller passe CacheStore.getProperty (pending-aware :
// un clear différé F-14 est visible avant le flush, donc une cache purgée
// n'est jamais ré-hydratée dans la fenêtre de debounce) ; en test, une simple
// closure sur un objet littéral.
// nowSecOverride : point d'injection d'horloge (F-15). Sans lui cette
// fonction est le SEUL export impur du module — elle lit Date.now() en
// interne et contourne l'horloge injectée, ce qui la rend intestable à un
// instant fixe (le test doit appeler Math.floor(Date.now()/1000) pour passer).
function tryReadWeatherCache(read, cityKey, schemaVersion, ttlMs, nowSecOverride) {
    if (typeof read !== "function") return null
    const raw = read("cachedWeatherData", "")
    if (!raw) return null
    const tsSec = Number(read("cachedWeatherDataTs", 0) || 0)
    const version = Number(read("cachedWeatherDataVersion", 0) || 0)
    // Canonical key: cachedWeatherUuid. Legacy field cachedWeatherCity also
    // held a UUID since the mawaqit per-mosque weather API migration —
    // we keep reading it for backward compat. Schema version bump
    // invalidates entries written by the old city-keyed wttr.in path.
    const cachedKey = read("cachedWeatherUuid", "") || read("cachedWeatherCity", "") || ""
    const nowSec = (typeof nowSecOverride === "number" && isFinite(nowSecOverride))
        ? nowSecOverride
        : Math.floor(Date.now() / 1000)
    // PAS de Math.max(0, …) : un timestamp dans le futur (correction NTP
    // arrière, suspend/resume, snapshot VM) rendrait l'entréefraichement
    // valide POUR TOUJOURS — une météo d'il y a un mois resterait
    // affichée indéfiniment. On tolère 60 s de dérive NTP, pas plus.
    const ageSec = nowSec - tsSec
    const plausible = isFinite(ageSec) && ageSec >= -60
    const fresh = plausible && version === schemaVersion && cachedKey === cityKey
        && ageSec * 1000 <= ttlMs
    if (cachedKey !== cityKey) return null
    // VÉRIFICATION DU PAYLOAD : c'est un JSON brut venu de KConfig
    // (édité à la main, restauré d'un autre build, écrit par une version
    // antérieure). Il alimente FullView.temperature, un Label dont le
    // textFormat est corrigé en Text.PlainText — mais on refuse quand même
    // ici tout ce qui n'est pas un nombre, en défense en profondeur.
    try {
        const data = JSON.parse(raw)
        // PAS de Array.isArray(data) : un tableau JSON est bien un
        // typeof "object", mais il ne porte jamais la propriete temp_C
        // (JSON.parse ne fabrique que des index) -> data.temp_C vaut
        // undefined -> Number(undefined) = NaN -> refus ci-dessous. Les deux
        // gardes se recouvrent donc exactement ; ne garder que la validation
        // numérique, qui est la seule information qui compte.
        if (!data || typeof data !== "object") return null
        const n = coerceTemperature(data.temp_C)
        if (n === null) return null
        const desc = []
        if (Array.isArray(data.weatherDesc)) {
            for (let i = 0; i < data.weatherDesc.length && i < 4; ++i) {
                const v = data.weatherDesc[i]
                if (v && typeof v === "object" && typeof v.value === "string") {
                    desc.push({ value: sliceCodePoints(stripDisplayControls(v.value), 64) })
                }
            }
        }
        return {
            data: {
                temp_C: n,
                weatherDesc: desc,
                icon: typeof data.icon === "string" ? data.icon.slice(0, 32) : ""
            },
            fresh: fresh
        }
    } catch (e) { return null }
}
