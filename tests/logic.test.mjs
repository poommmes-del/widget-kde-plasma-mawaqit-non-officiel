import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";

const logicPath = new URL("../contents/ui/logic.js", import.meta.url);
const source = fs.readFileSync(logicPath, "utf8").replace(/^\.pragma library\s*/m, "");
const context = {};
vm.createContext(context);
vm.runInContext(source, context, { filename: "logic.js" });

// Functions and var declarations are accessible on the vm context.
// Top-level const/let bindings are not, so we fetch them via runInContext.
function getConst(name) {
    return vm.runInContext(name, context)
}
const {
  extractConfFromSearchResponse,
  mapDailyPrayerTimes,
  computeNextPrayer,
  isFriday,
  isValidMawaqitUrl,
  extractSlugFromMawaqitUrl,
  parseMawaqitUrl,
  extractConfData,
  extractMosqueUuid,
  parseMawaqitWeather,
  normalizeAnnouncements,
  isSafeRemoteImageUrl,
  isSafeSearchInput,
  sanitizeSearchResults,
  sanitizeWeatherForCache,
  mapWeatherDescToIcon,
  mapMawaqitWeatherIcon,
  buildWeatherApiUrl,
  buildMobilePageUrl,
  extractJsonObjectAt,
  tryReadWeatherCache,
  capConfDataForCache,
  parseGeoCity,
} = context;
const DEFAULT_CACHE_TTL_MS = getConst("DEFAULT_CACHE_TTL_MS")
const DEFAULT_WEATHER_CACHE_TTL_MS = getConst("DEFAULT_WEATHER_CACHE_TTL_MS")
const DEFAULT_MAX_RETRY_COUNT = getConst("DEFAULT_MAX_RETRY_COUNT")
const MAX_ANNOUNCEMENTS = getConst("MAX_ANNOUNCEMENTS")
const MAX_ANNOUNCEMENT_TEXT_LENGTH = getConst("MAX_ANNOUNCEMENT_TEXT_LENGTH")
const MAX_HTML_PARSE_BYTES = getConst("MAX_HTML_PARSE_BYTES")
const MAX_SEARCH_INPUT_LENGTH = getConst("MAX_SEARCH_INPUT_LENGTH")
const MAX_SEARCH_RESULTS = getConst("MAX_SEARCH_RESULTS")
const MAX_SEARCH_RESULT_TEXT_LENGTH = getConst("MAX_SEARCH_RESULT_TEXT_LENGTH")
const MAX_CONF_DATA_BYTES = getConst("MAX_CONF_DATA_BYTES")

assert.equal(typeof extractConfFromSearchResponse, "function");
assert.equal(typeof mapDailyPrayerTimes, "function");
assert.equal(typeof computeNextPrayer, "function");
assert.equal(typeof isValidMawaqitUrl, "function");
assert.equal(typeof extractSlugFromMawaqitUrl, "function");
assert.equal(typeof parseMawaqitUrl, "function");
assert.equal(typeof extractConfData, "function");
assert.equal(typeof normalizeAnnouncements, "function");
assert.equal(typeof isSafeRemoteImageUrl, "function");
assert.equal(typeof isSafeSearchInput, "function");
assert.equal(typeof sanitizeSearchResults, "function");
assert.equal(typeof sanitizeWeatherForCache, "function");

let passed = 0
function check(name, fn) {
    try {
        fn()
        console.log("  ✓ " + name)
        passed++
    } catch (e) {
        console.error("  ✗ " + name + ": " + e.message)
        process.exit(1)
    }
}

check("extractConfFromSearchResponse picks expected slug", () => {
    const payload = JSON.stringify([
        { slug: "other", name: "Other", localisation: "Paris", times: ["01:00"], jumua: "13:00" },
        { slug: "target", name: "Target", localisation: "Lyon", times: ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], jumua: "13:10", jumua2: "14:00", uuid: "102c2ea0-2f65-4f71-adba-d562a487c021" },
    ]);
    const conf = extractConfFromSearchResponse(payload, "target")
    assert.equal(conf.slug, "target")
    assert.equal(conf.name, "Target")
    assert.equal(conf.city, "Lyon")
    assert.equal(conf.times.length, 6)
    assert.equal(conf.jumua, "13:10")
    assert.equal(conf.jumua2, "14:00")
    assert.equal(conf.mosqueUuid, "102c2ea0-2f65-4f71-adba-d562a487c021")
})

check("extractConfFromSearchResponse absent jumua2 defaults empty", () => {
    const payload = JSON.stringify([
        { slug: "t", name: "T", localisation: "L", times: ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], jumua: "13:10" },
    ]);
    const conf = extractConfFromSearchResponse(payload, "t")
    assert.equal(conf.jumua, "13:10")
    assert.equal(conf.jumua2, "")
})

check("mapDailyPrayerTimes 6 entries", () => {
    const mapped = mapDailyPrayerTimes(["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], "")
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

check("mapDailyPrayerTimes 5 entries with shuruq", () => {
    const mapped = mapDailyPrayerTimes(["04:00", "12:30", "15:45", "18:20", "19:50"], "05:30")
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

check("mapDailyPrayerTimes Friday substitutes Jumua for Dhuhr", () => {
    // 6-slot path: index 2 (Dhuhr) replaced by jumua on Friday
    const mapped = mapDailyPrayerTimes(
        ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"],
        "", "13:10", true
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "13:10", "15:45", "18:20", "19:50"])
})

check("mapDailyPrayerTimes Friday no jumua keeps Dhuhr", () => {
    const mapped = mapDailyPrayerTimes(
        ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"],
        "", "", true
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

check("mapDailyPrayerTimes non-Friday ignores jumua", () => {
    const mapped = mapDailyPrayerTimes(
        ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"],
        "", "13:10", false
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

check("mapDailyPrayerTimes Friday 5-slot path substitutes", () => {
    // 5-slot path: shuruq injected at index 1, then Dhuhr at index 2 replaced
    const mapped = mapDailyPrayerTimes(
        ["04:00", "12:30", "15:45", "18:20", "19:50"], "05:30", "13:10", true
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "13:10", "15:45", "18:20", "19:50"])
})

check("mapDailyPrayerTimes non-array times returns []", () => {
    assert.deepEqual(Array.from(mapDailyPrayerTimes(null, "")), [])
    assert.deepEqual(Array.from(mapDailyPrayerTimes(undefined, "")), [])
    assert.deepEqual(Array.from(mapDailyPrayerTimes("not-array", "")), [])
})

check("isValidMawaqitUrl accepts valid URL", () => {
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/mosqueederueil"), true)
    assert.equal(isValidMawaqitUrl("https://example.com/fr/mosque"), false)
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/mosqueederueil"), "mosqueederueil")
})

// === F-06: parseur strict et canonique — parseMawaqitUrl ===

check("parseMawaqitUrl canonicalise le format desktop", () => {
    const p = parseMawaqitUrl("https://mawaqit.net/fr/mosqueederueil")
    assert.deepEqual({ canonical: p.canonical, lang: p.lang, slug: p.slug, isMobile: p.isMobile }, {
        canonical: "https://mawaqit.net/fr/mosqueederueil",
        lang: "fr",
        slug: "mosqueederueil",
        isMobile: false
    })
})

check("parseMawaqitUrl accepte /m/ et retire www dans le canonique", () => {
    const p = parseMawaqitUrl("https://www.mawaqit.net/ar/m/grand-mosquee")
    assert.equal(p.canonical, "https://mawaqit.net/ar/m/grand-mosquee")
    assert.equal(p.lang, "ar")
    assert.equal(p.slug, "grand-mosquee")
    assert.equal(p.isMobile, true)
})

check("parseMawaqitUrl tolère espaces périphériques et charset slug complet", () => {
    const p = parseMawaqitUrl("  https://mawaqit.net/fr/aA0._~-  ")
    assert.equal(p.slug, "aA0._~-")
    assert.equal(p.canonical, "https://mawaqit.net/fr/aA0._~-")
})

check("parseMawaqitUrl rejette query, fragment, chemin extra, trailing slash", () => {
    // Reproduction F-06 inversée : les deux premiers étaient ACCEPTÉS avant.
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug?x=1"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug/extra"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug#frag"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug/"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr//slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/m/"), null)
})

check("parseMawaqitUrl exige le protocole https exact (pas de substitution)", () => {
    assert.equal(parseMawaqitUrl("http://mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("HTTPS://mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("ftp://mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("/fr/mosquee"), null)
    assert.equal(parseMawaqitUrl("https:/mawaqit.net/fr/slug"), null)
})

check("parseMawaqitUrl rejette port et credentials", () => {
    assert.equal(parseMawaqitUrl("https://mawaqit.net:443/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net:8443/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://user@mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net@evil.net/fr/slug"), null)
})

check("parseMawaqitUrl rejette sous-domaines hostiles et host en majuscules", () => {
    assert.equal(parseMawaqitUrl("https://mawaqit.net.evil.com/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://fr.mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://xwww.mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://MAWAQIT.NET/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.invalid/fr/slug"), null)
})

check("parseMawaqitUrl exige lang 2 minuscules et slug non vide [A-Za-z0-9._~-]", () => {
    assert.equal(parseMawaqitUrl("https://mawaqit.net/FR/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/f/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fra/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/sl g"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/sl%2Fx"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/sl#x"), null)
})

check("parseMawaqitUrl rejette non-string et vide", () => {
    assert.equal(parseMawaqitUrl(""), null)
    assert.equal(parseMawaqitUrl(null), null)
    assert.equal(parseMawaqitUrl(undefined), null)
    assert.equal(parseMawaqitUrl(42), null)
    assert.equal(parseMawaqitUrl({}), null)
})

check("isValidMawaqitUrl = parseMawaqitUrl !== null (ancres F-06)", () => {
    // Reproduction exacte de review.md F-06 : ces deux cas rentraient true.
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/slug?x=1"), false)
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/slug/extra"), false)
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/slug"), true)
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/m/slug"), true)
})

check("extractSlugFromMawaqitUrl ne retourne JAMAIS m pour /fr/m/slug", () => {
    // Reproduction F-06 : retournait "m" avant le correctif.
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/m/slug"), "slug")
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/mosqueederueil"), "mosqueederueil")
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/slug/extra"), "")
    assert.equal(extractSlugFromMawaqitUrl("https://evil.net/fr/slug"), "")
})

check("extractConfFromSearchResponse empty array returns null", () => {
    const conf = extractConfFromSearchResponse("[]", "x")
    assert.equal(conf, null)
})

check("extractConfFromSearchResponse slug mismatch returns null", () => {
    const payload = JSON.stringify([
        { slug: "other", name: "Other", localisation: "Paris", times: ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"] },
    ])
    const conf = extractConfFromSearchResponse(payload, "target")
    assert.equal(conf, null)
})

check("computeNextPrayer all empty returns null", () => {
    const next = computeNextPrayer(["", "", "", "", "", ""], new Date())
    assert.equal(next, null)
})

check("computeNextPrayer invalid time returns null", () => {
    const next = computeNextPrayer(["04:00", "05:30", "99:99", "15:45", "18:20", "19:50"], new Date())
    assert.equal(next, null)
})

check("default TTLs are positive", () => {
    assert.equal(DEFAULT_CACHE_TTL_MS > 0, true)
    assert.equal(DEFAULT_WEATHER_CACHE_TTL_MS > 0, true)
    assert.equal(DEFAULT_MAX_RETRY_COUNT >= 1, true)
    assert.equal(MAX_HTML_PARSE_BYTES > 0, true)
    assert.equal(MAX_SEARCH_INPUT_LENGTH > 0, true)
    assert.equal(MAX_SEARCH_RESULTS > 0, true)
    assert.equal(MAX_SEARCH_RESULT_TEXT_LENGTH > 0, true)
})

check("computeNextPrayer at 10:00 returns Dhuhr", () => {
    const now = new Date()
    now.setHours(10, 0, 0, 0)
    const next = computeNextPrayer(["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], now)
    assert.equal(next.index, 2)
    assert.equal(next.time, "12:30")
})

check("computeNextPrayer at 23:59 wraps to Fajr", () => {
    // 23:59 → next is tomorrow's Fajr (index 0, time wraps to next day)
    const now = new Date()
    now.setHours(23, 59, 0, 0)
    const next = computeNextPrayer(["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], now)
    assert.equal(next.index, 0)
    assert.equal(next.time, "04:00")
})

// === Friday + Jumua integration tests ===
// Regression guard for the Lot 4 (Friday Dhuhr → Jumua substitution) and
// Lot 5 (api tightening, _recomposeCache) work.

check("isFriday is true on Friday, false otherwise", () => {
    // 2026-06-05 is a Friday
    assert.equal(isFriday(new Date(2026, 5, 5)), true)
    // 2026-06-06 is a Saturday
    assert.equal(isFriday(new Date(2026, 5, 6)), false)
    // 2026-06-04 is a Thursday
    assert.equal(isFriday(new Date(2026, 5, 4)), false)
    // 2026-06-07 is a Sunday
    assert.equal(isFriday(new Date(2026, 5, 7)), false)
    // 2026-06-08 is a Monday
    assert.equal(isFriday(new Date(2026, 5, 8)), false)
})

check("Friday pipeline: mapDailyPrayerTimes substitutes Jumua at index 2", () => {
    // Simulate what _recomposeTimes does on a Friday. The composed array
    // is what computeNextPrayer then walks to find "next" — so slot 2
    // being the Jumua time is what makes the count-down land on Jumua.
    const rawTimes = ["05:30", "06:15", "13:53", "16:00", "19:30", "21:00"]
    const composedFri = mapDailyPrayerTimes(rawTimes, "", "12:45", true)
    assert.equal(composedFri[2], "12:45", "Jumua replaces Dhuhr on Friday")
    // Other slots are untouched.
    const asArr = Array.from(composedFri)
    assert.equal(asArr.length, 6)
    assert.equal(asArr[0], "05:30")
    assert.equal(asArr[1], "06:15")
    assert.equal(asArr[2], "12:45")
    assert.equal(asArr[3], "16:00")
    assert.equal(asArr[4], "19:30")
    assert.equal(asArr[5], "21:00")
})

check("Friday pipeline: day-rollover (Fri → Sat) restores Dhuhr", () => {
    // Caller switches isFriday based on current date — on Saturday, slot
    // 2 is the original Dhuhr time, not Jumua. _recomposeTimes is called
    // on every countdown tick so this transition is automatic.
    const rawTimes = ["05:30", "06:15", "13:53", "16:00", "19:30", "21:00"]
    const composedSat = mapDailyPrayerTimes(rawTimes, "", "12:45", false)
    assert.equal(composedSat[2], "13:53", "Dhuhr is restored on Saturday")
})

check("Friday no jumua: Dhuhr preserved even on Friday", () => {
    // Some mosques don't publish a Jumua time. _recomposeTimes gates the
    // substitution on `useJumua = isFriday && dailyPrayerJumua`, so an
    // empty jumua string means no replacement.
    const rawTimes = ["05:30", "06:15", "13:53", "16:00", "19:30", "21:00"]
    const composed = mapDailyPrayerTimes(rawTimes, "", "", true)
    assert.equal(composed[2], "13:53")
})

check("normalizeAnnouncements caps at MAX_ANNOUNCEMENTS", () => {
    const raw = Array.from({ length: MAX_ANNOUNCEMENTS + 7 }, (_, i) => ({
        id: i + 1,
        title: "T".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH + 25),
        content: "C".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH + 25),
        isDesktop: true,
    }))
    const items = normalizeAnnouncements(raw)
    assert.equal(items.length, MAX_ANNOUNCEMENTS)
    assert.equal(items[0].title.length, MAX_ANNOUNCEMENT_TEXT_LENGTH)
    assert.equal(items[0].content.length, MAX_ANNOUNCEMENT_TEXT_LENGTH)
})

check("isSafeRemoteImageUrl allowlist mawaqit.net", () => {
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net/images/foo.png"), true)
    assert.equal(isSafeRemoteImageUrl("https://images.mawaqit.net/foo.png"), true)
    assert.equal(isSafeRemoteImageUrl("https://cdn.mawaqit.net/foo.png"), true)
    assert.equal(isSafeRemoteImageUrl("https://example.com/image.jpg"), false)
    assert.equal(isSafeRemoteImageUrl("https://evil.com/mawaqit.net/foo.png"), false)
    assert.equal(isSafeRemoteImageUrl("http://mawaqit.net/foo.png"), false)
    assert.equal(isSafeRemoteImageUrl("javascript:alert(1)"), false)
    assert.equal(isSafeRemoteImageUrl("data:image/png;base64,AAAA"), false)
    assert.equal(isSafeRemoteImageUrl(""), false)
    assert.equal(isSafeRemoteImageUrl(null), false)
})

check("isSafeRemoteImageUrl F-19 refuse credentials, port, @ (query/fragment), >2048", () => {
    // Valides inchangées (dont query simple et ':' dans le chemin, pas un port).
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net/images/foo.png?size=large"), true)
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net/img/a:b.png"), true)
    assert.equal(isSafeRemoteImageUrl("https://WWW.MAWAQIT.NET/a.png"), true)
    // Credentials user:pass@host et user@host refusés.
    assert.equal(isSafeRemoteImageUrl("https://user:pass@mawaqit.net/img.png"), false)
    assert.equal(isSafeRemoteImageUrl("https://user@mawaqit.net/img.png"), false)
    // Port explicite refusé (apex et sous-domaine).
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net:8443/img.png"), false)
    assert.equal(isSafeRemoteImageUrl("https://images.mawaqit.net:443/img.png"), false)
    // '@' injecté en query/fragment refusé.
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net/img.png?x=a@b"), false)
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net/img.png#frag@x"), false)
    // Plafond longueur déjà présent (> 2048).
    const base = "https://mawaqit.net/"
    assert.equal(isSafeRemoteImageUrl(base + "a".repeat(2048 - base.length)), true)
    assert.equal(isSafeRemoteImageUrl(base + "a".repeat(2048 - base.length + 1)), false)
    // Second label hostile et schéma non-https toujours refusés.
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net.evil.com/a.png"), false)
    assert.equal(isSafeRemoteImageUrl("http://mawaqit.net/a.png"), false)
})

check("extractConfData from <script>", () => {
    const html = '<script>const confData = {"name":"Mosque","times":["04:00","05:30","12:30","15:45","18:20","19:50"],"jumua":"13:10","announcements":[{"id":1,"title":"Test 1","content":"Hello","isMobile":true,"isDesktop":true},{"id":2,"title":"Test 2","isMobile":true,"isDesktop":false}]}</script>'
    const conf = extractConfData(html)
    assert.equal(conf.name, "Mosque")
    assert.equal(conf.jumua, "13:10")

    const announcements = context.extractAnnouncementsFromHtml(html)
    assert.equal(announcements.length, 1)
    assert.equal(announcements[0].title, "Test 1")
    assert.equal(announcements[0].content, "Hello")
})

check("isSafeSearchInput rejects control chars and long input", () => {
    assert.equal(isSafeSearchInput("Paris"), true)
    assert.equal(isSafeSearchInput("Rueil-Malmaison"), true)
    assert.equal(isSafeSearchInput(""), false)
    assert.equal(isSafeSearchInput(null), false)
    assert.equal(isSafeSearchInput(undefined), false)
    assert.equal(isSafeSearchInput(123), false)
    assert.equal(isSafeSearchInput("a\nb"), false)  // LF
    assert.equal(isSafeSearchInput("a\rb"), false)  // CR
    assert.equal(isSafeSearchInput("a\0b"), false)  // NUL
    assert.equal(isSafeSearchInput("a".repeat(MAX_SEARCH_INPUT_LENGTH + 1)), false)
    assert.equal(isSafeSearchInput("javascript:alert(1)"), false)
})

// F-17 : validation Unicode (README promet arabe/cyrillique/tous scripts).
check("isSafeSearchInput accepts non-Latin scripts (F-17)", () => {
    assert.equal(isSafeSearchInput("مسجد"), true)                 // arabe
    assert.equal(isSafeSearchInput("мечеть"), true)                // cyrillique
    assert.equal(isSafeSearchInput("清真寺"), true)                 // chinois (Han)
    assert.equal(isSafeSearchInput("Mosquée cairo-9 rue"), true)   // latin accentué + chiffres
    assert.equal(isSafeSearchInput("مسجد السلام"), true)           // arabe avec espace
    assert.equal(isSafeSearchInput("12 rue."), true)               // points autorisés
})

check("isSafeSearchInput rejects Cc/Cf: bidi, zero-width, BOM (F-17)", () => {
    assert.equal(isSafeSearchInput("مسجد\u202E"), false)           // RLO bidi override
    assert.equal(isSafeSearchInput("a\u202Eb"), false)
    assert.equal(isSafeSearchInput("a\u200Bb"), false)             // zero-width space
    assert.equal(isSafeSearchInput("a\uFEFFb"), false)             // BOM
    assert.equal(isSafeSearchInput("me\u200Bčеть"), false)
    assert.equal(isSafeSearchInput("\u0600x"), false)              // Cf arabe (ARABIC NUMBER SIGN)
})

check("isSafeSearchInput borne en code points (F-17)", () => {
    assert.equal(isSafeSearchInput("م".repeat(MAX_SEARCH_INPUT_LENGTH)), true)
    assert.equal(isSafeSearchInput("م".repeat(MAX_SEARCH_INPUT_LENGTH + 1)), false)
    // 200 lettres astrales (Deseret, \p{L}) = 400 unités UTF-16 mais 200 code
    // points → accepté si décompte en code points, rejeté si .length UTF-16.
    assert.equal(isSafeSearchInput("\u{10400}".repeat(200)), true)
})

check("sanitizeSearchResults caps and truncates API results", () => {
    const raw = Array.from({ length: MAX_SEARCH_RESULTS + 5 }, (_, i) => ({
        name: "N".repeat(MAX_SEARCH_RESULT_TEXT_LENGTH + 5),
        slug: i === 0 ? "mosque-1" : "x".repeat(MAX_SEARCH_RESULT_TEXT_LENGTH + 5),
        localisation: "L".repeat(MAX_SEARCH_RESULT_TEXT_LENGTH + 5),
    }))
    raw.splice(2, 0, null, { name: "", slug: "", localisation: "" })
    const items = sanitizeSearchResults(raw)
    assert.equal(items.length, MAX_SEARCH_RESULTS)
    assert.equal(items[0].name.length, MAX_SEARCH_RESULT_TEXT_LENGTH)
    assert.equal(items[0].localisation.length, MAX_SEARCH_RESULT_TEXT_LENGTH)
    assert.equal(items[0].slug, "mosque-1")
    assert.equal(items.every(item => item.slug.length > 0), true)
})

check("HTML cap (DoS defense)", () => {
    // Build a huge HTML that should be capped
    const big = "a".repeat(MAX_HTML_PARSE_BYTES + 1000)
    const conf = extractConfData(big)
    assert.equal(conf, null)  // no confData marker in there, so null
    // Now test extractJsonObjectAt on capped input: object body exceeds cap
    const html = "let confData = {" + "a:1,".repeat(MAX_HTML_PARSE_BYTES) + "}"
    const obj = extractJsonObjectAt(html, 0)
    assert.equal(obj, null)  // exceeds cap
    // Object that fits under cap should be parsed
    const small = "let confData = {a:1,b:2}"
    const obj2 = extractJsonObjectAt(small, 0)
    assert.equal(obj2, "{a:1,b:2}")
})

check("sanitizeWeatherForCache", () => {
    assert.equal(sanitizeWeatherForCache(null), null)
    assert.equal(sanitizeWeatherForCache("string"), null)
    assert.equal(sanitizeWeatherForCache(42), null)
    const empty = sanitizeWeatherForCache({})
    assert.equal(empty.temp_C, "")
    assert.equal(JSON.stringify(empty.weatherDesc), "[]")
    const clean = sanitizeWeatherForCache({ temp_C: "12", weatherDesc: [{ value: "Sunny" }] })
    assert.equal(clean.temp_C, "12")
    assert.equal(clean.weatherDesc.length, 1)
    const clean2 = sanitizeWeatherForCache({ temp_C: 12, weatherDesc: "notarray" })
    assert.equal(clean2.temp_C, "12")
    assert.equal(JSON.stringify(clean2.weatherDesc), "[]")
})

check("buildWeatherApiUrl uses mawaqit per-mosque endpoint", () => {
    const uuid = "c22619a7-374d-4392-a6bd-a772bd8ea7ce"
    assert.equal(
        buildWeatherApiUrl(uuid),
        "https://mawaqit.net/api/2.0/mosque/" + uuid + "/weather"
    )
    assert.equal(buildWeatherApiUrl(""), "")
    assert.equal(buildWeatherApiUrl(null), "")
})

check("extractMosqueUuid from data-remote", () => {
    const html = '<div id="weather" data-remote="/api/2.0/mosque/c22619a7-374d-4392-a6bd-a772bd8ea7ce/weather" class="hot">'
    assert.equal(extractMosqueUuid(html), "c22619a7-374d-4392-a6bd-a772bd8ea7ce")
    assert.equal(extractMosqueUuid("no uuid here"), "")
    assert.equal(extractMosqueUuid(""), "")
    assert.equal(extractMosqueUuid(null), "")
})

check("extractConfData injects mosqueUuid", () => {
    const html = `
        <script>let confData = {"name":"X","times":["04:00","05:30","12:30","15:45","18:20","19:50"]};</script>
        <div id="weather" data-remote="/api/2.0/mosque/abcd1234-5678-90ab-cdef-1234567890ab/weather"></div>
    `
    const conf = extractConfData(html)
    assert.equal(conf.mosqueUuid, "abcd1234-5678-90ab-cdef-1234567890ab")
    assert.equal(conf.name, "X")
})

check("parseMawaqitWeather normalizes payload", () => {
    assert.equal(JSON.stringify(parseMawaqitWeather(null)), "null")
    assert.equal(JSON.stringify(parseMawaqitWeather({})), "null")
    const data = { temperature: 23, unit: "C", feeling: "hot", icon: "cloudy" }
    const out = parseMawaqitWeather(data)
    assert.equal(out.temp_C, "23")
    assert.equal(out.icon, "cloudy")
    assert.equal(out.weatherDesc[0].value, "hot")
    // Bad temperature
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: "x" })), "null")
})

check("mapMawaqitWeatherIcon", () => {
    assert.equal(mapMawaqitWeatherIcon("clear-day"), "weather-clear")
    assert.equal(mapMawaqitWeatherIcon("rainy"), "weather-showers")
    assert.equal(mapMawaqitWeatherIcon("unknown"), "weather-few-clouds")
})

check("mapWeatherDescToIcon", () => {
    assert.equal(mapWeatherDescToIcon("Sunny"), "weather-clear")
    assert.equal(mapWeatherDescToIcon("Partly cloudy"), "weather-few-clouds")
    assert.equal(mapWeatherDescToIcon("Heavy rain"), "weather-showers")
    assert.equal(mapWeatherDescToIcon("Thunderstorm"), "weather-storm")
    assert.equal(mapWeatherDescToIcon(""), "weather-few-clouds")
})

check("mapMawaqitWeatherIcon", () => {
    assert.equal(mapMawaqitWeatherIcon("clear-day"), "weather-clear")
    assert.equal(mapMawaqitWeatherIcon("rainy"), "weather-showers")
    assert.equal(mapMawaqitWeatherIcon("unknown"), "weather-few-clouds")
})

check("extractJsonObjectAt early-exits on </script>", () => {
    const html = '<script>let confData = {"name":"X"}</script>more stuff'
    const obj = extractJsonObjectAt(html, html.indexOf("{"))
    assert.equal(obj, '{"name":"X"}')
})

check("tryReadWeatherCache prefers cachedWeatherUuid over legacy", () => {
    const uuid = "102c2ea0-2f65-4f71-adba-d562a487c021"
    const settings = {
        cachedWeatherData: JSON.stringify({ temp_C: "22", weatherDesc: [], icon: "sunny" }),
        cachedWeatherDataTs: Math.floor(Date.now() / 1000),
        cachedWeatherDataVersion: 2,
        cachedWeatherUuid: uuid,
        cachedWeatherCity: "different-uuid",
    }
    const result = tryReadWeatherCache(settings, uuid, 2, DEFAULT_WEATHER_CACHE_TTL_MS)
    assert.equal(result.fresh, true)
    assert.equal(result.data.temp_C, "22")
})

check("tryReadWeatherCache falls back to legacy cachedWeatherCity", () => {
    const uuid = "102c2ea0-2f65-4f71-adba-d562a487c021"
    const settings = {
        cachedWeatherData: JSON.stringify({ temp_C: "22" }),
        cachedWeatherDataTs: Math.floor(Date.now() / 1000),
        cachedWeatherDataVersion: 2,
        cachedWeatherCity: uuid,
    }
    const result = tryReadWeatherCache(settings, uuid, 2, DEFAULT_WEATHER_CACHE_TTL_MS)
    assert.equal(result.fresh, true)
    assert.equal(result.data.temp_C, "22")
})

check("tryReadWeatherCache rejects when key mismatches", () => {
    const settings = {
        cachedWeatherData: JSON.stringify({ temp_C: "22" }),
        cachedWeatherDataTs: Math.floor(Date.now() / 1000),
        cachedWeatherDataVersion: 2,
        cachedWeatherUuid: "uuid-a",
    }
    const result = tryReadWeatherCache(settings, "uuid-b", 2, DEFAULT_WEATHER_CACHE_TTL_MS)
    assert.equal(result, null)
})

check("capConfDataForCache accepts small payload", () => {
    const conf = { name: "Mosque", times: ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"] }
    const json = capConfDataForCache(conf)
    assert.equal(typeof json, "string")
    assert.ok(json.length > 0)
    assert.ok(json.length < MAX_CONF_DATA_BYTES)
})

check("capConfDataForCache rejects huge payload", () => {
    const conf = { name: "X", blob: "a".repeat(MAX_CONF_DATA_BYTES + 1000) }
    const result = capConfDataForCache(conf)
    assert.equal(result, null)
})

check("capConfDataForCache handles invalid input", () => {
    // Uniform null sentinel : caller gates on `if (capped === null) return`
    // pour ne pas écraser un cache valide avec une string vide.
    assert.equal(capConfDataForCache(null), null)
    assert.equal(capConfDataForCache("string"), null)
    assert.equal(capConfDataForCache(42), null)
    assert.equal(capConfDataForCache(undefined), null)
    // cyclic ref → JSON.stringify throws → null
    const circ = {}
    circ.self = circ
    assert.equal(capConfDataForCache(circ), null)
})


// --- F3 géoloc IP : endpoints HTTPS centralisés + parsing ville ---

const GEO_LOCATION_URLS = getConst("GEO_LOCATION_URLS")

check("GEO_LOCATION_URLS HTTPS-only, ipwho.is then ipapi.co", () => {
    assert.ok(Array.isArray(GEO_LOCATION_URLS))
    assert.ok(GEO_LOCATION_URLS.length >= 2)
    for (const u of GEO_LOCATION_URLS) {
        assert.ok(u.startsWith("https://"), "endpoint must be HTTPS: " + u)
    }
    assert.ok(GEO_LOCATION_URLS[0].startsWith("https://ipwho.is"), "primary should be ipwho.is")
    assert.ok(GEO_LOCATION_URLS.some(u => u.includes("ipapi.co")), "fallback ipapi.co missing")
    assert.ok(!GEO_LOCATION_URLS.some(u => u.includes("ip-api.com")), "legacy HTTP ip-api.com banned")
})

check("geoLocationUrls accessor returns HTTPS copies", () => {
    const a = parseGeoUrlsViaContext()
    assert.ok(Array.isArray(a) && a.length >= 2)
    for (const u of a) assert.ok(u.startsWith("https://"))
    // slice() : mutating the returned array must not poison the const list
    a.push("https://evil.example/")
    assert.ok(!getConst("GEO_LOCATION_URLS").includes("https://evil.example/"))
})

function parseGeoUrlsViaContext() {
    return context.geoLocationUrls()
}

check("parseGeoCity reads ipwho.is payload", () => {
    assert.equal(parseGeoCity(JSON.stringify({ success: true, city: "Lille" })), "Lille")
})

check("parseGeoCity reads ipapi.co payload", () => {
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lyon", latitude: 45 })), "Lyon")
})

check("parseGeoCity rejects junk", () => {
    assert.equal(parseGeoCity("{not json"), null)
    assert.equal(parseGeoCity(JSON.stringify({ success: false })), null)
    assert.equal(parseGeoCity(JSON.stringify({ city: "" })), null)
    assert.equal(parseGeoCity(JSON.stringify({ city: 42 })), null)
    assert.equal(parseGeoCity(JSON.stringify({ city: "  Lille  " })), "Lille")
    assert.equal(parseGeoCity(null), null)
})

// === F6: URL utils, times, HTTP classification (reconstruction juillet→septembre) ===
const extra = {
  isRetryableHttpStatus: context.isRetryableHttpStatus,
  isValidTime: context.isValidTime,
  timeToDate: context.timeToDate,
  normalizeMawaqitUrl: context.normalizeMawaqitUrl,
  buildSearchApiUrl: context.buildSearchApiUrl,
  buildMobilePageUrl: context.buildMobilePageUrl
}

check("isRetryableHttpStatus classifies status codes", () => {
  assert.equal(extra.isRetryableHttpStatus(undefined), true)
  assert.equal(extra.isRetryableHttpStatus(0), true)          // network error -> retry
  assert.equal(extra.isRetryableHttpStatus(408), true)        // timeout retriable
  assert.equal(extra.isRetryableHttpStatus(429), true)        // rate-limit retriable
  assert.equal(extra.isRetryableHttpStatus(404), false)       // client error fatal
  assert.equal(extra.isRetryableHttpStatus(500), true)        // server error retriable
})

check("isValidTime rejects out-of-range and malformed", () => {
  assert.equal(extra.isValidTime("19:30"), true)
  assert.equal(extra.isValidTime("00:00"), true)
  assert.equal(extra.isValidTime("24:00"), false)
  assert.equal(extra.isValidTime("7:30"), true)   // heure courte tolérée par TIME_RE
  assert.equal(extra.isValidTime(""), false)
})

check("timeToDate anchors today and shifts with addDay", () => {
  const a = extra.timeToDate("05:15", false)
  const b = extra.timeToDate("05:15", true)
  assert.equal(a.getHours(), 5)
  assert.equal(b.getTime() - a.getTime(), 24 * 3600 * 1000)
})

// F-15 : horloge explicite — timeToDate(hhmm, addDay, baseDate) ancre sur
// la base, computeNextPrayer passe TOUJOURS nowDate (reproduction review
// inversée : nowDate=2026-09-18 vs système → Fajr 2026-09-19, pas 2026-09-13).
check("F-15 timeToDate honore baseDate explicite", () => {
  const base = new Date(2026, 8, 18, 12, 0, 0, 0)
  const d = extra.timeToDate("05:00", false, base)
  assert.equal(d.getFullYear(), 2026)
  assert.equal(d.getMonth(), 8)
  assert.equal(d.getDate(), 18)
  assert.equal(d.getHours(), 5)
  assert.equal(d.getMinutes(), 0)
  const d2 = extra.timeToDate("05:00", true, base)
  assert.equal(d2.getDate(), 19)
  assert.equal(d2.getTime() - d.getTime(), 24 * 3600 * 1000)
  // Compat : sans base, ancrage système (ancien comportement préservé).
  const s = extra.timeToDate("05:00", false)
  const now = new Date()
  assert.equal(s.getFullYear(), now.getFullYear())
  assert.equal(s.getMonth(), now.getMonth())
  assert.equal(s.getDate(), now.getDate())
})

check("F-15 computeNextPrayer suit nowDate, pas la date système", () => {
  const times = ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"]
  const nowDate = new Date(2026, 8, 18, 23, 59, 0, 0)
  const next = computeNextPrayer(times, nowDate)
  assert.equal(next.index, 0)
  assert.equal(next.time, "05:00")
  assert.ok(next.date > nowDate, "Fajr suivant après nowDate, got " + next.date)
  assert.equal(next.date.getFullYear(), 2026)
  assert.equal(next.date.getMonth(), 8)
  assert.equal(next.date.getDate(), 19)
})

check("F-15 computeNextPrayer midi suit nowDate", () => {
  const times = ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"]
  const nowDate = new Date(2026, 8, 18, 10, 0, 0, 0)
  const next = computeNextPrayer(times, nowDate)
  assert.equal(next.index, 2)
  assert.equal(next.time, "13:00")
  assert.equal(next.date.getDate(), 18)
})

check("normalizeMawaqitUrl forces scheme, keeps existing", () => {
  assert.equal(extra.normalizeMawaqitUrl("mawaqit.net/fr/x"), "https://mawaqit.net/fr/x")
  assert.equal(extra.normalizeMawaqitUrl("http://mawaqit.net/fr/x"), "http://mawaqit.net/fr/x")
  assert.equal(extra.normalizeMawaqitUrl("", "https://mawaqit.net/fr/default"), "https://mawaqit.net/fr/default")
})

check("buildSearchApiUrl encodes the query word", () => {
  assert.match(extra.buildSearchApiUrl("saint denis"),
    /^https:\/\/mawaqit\.net\/api\/2\.0\/mosque\/search\?word=saint%20denis$/)
})

check("buildMobilePageUrl builds slug mobile link with locale", () => {
  assert.equal(extra.buildMobilePageUrl("", "FR", "mosqueederueil"),
    "https://mawaqit.net/fr/m/mosqueederueil")
})

check("buildMobilePageUrl derive from parsed canonical URL (F-06)", () => {
  // Branche URL (sans slug) : passe par parseMawaqitUrl → www retiré, lang
  // canonique, jamais de double /m/ sur une URL mobile déjà canonique.
  assert.equal(extra.buildMobilePageUrl("https://www.mawaqit.net/ar/mosquee", "", ""),
    "https://mawaqit.net/ar/m/mosquee")
  assert.equal(extra.buildMobilePageUrl("https://mawaqit.net/fr/m/mosquee", "", ""),
    "https://mawaqit.net/fr/m/mosquee")
  // http:// n'est pas substitué par le parseur → pas d'URL mobile.
  assert.equal(extra.buildMobilePageUrl("http://mawaqit.net/fr/mosquee", "", ""), "")
  assert.equal(extra.buildMobilePageUrl("https://mawaqit.net/fr/slug?x=1", "", ""), "")
})

// === F-09/F-16: validation stricte du DTO conf avant application ===
const normalizeConfPayload = context.normalizeConfPayload
const MAX_CONF_TEXT_LENGTH = getConst("MAX_CONF_TEXT_LENGTH")
const OK_TIMES_6 = ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"]

check("normalizeConfPayload existe et borne texte à 160", () => {
    assert.equal(typeof normalizeConfPayload, "function")
    assert.equal(MAX_CONF_TEXT_LENGTH, 160)
})

check("normalizeConfPayload rejette 6 horaires invalides (F-09)", () => {
    const bad = { name: "M", times: ["xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy"] }
    assert.equal(normalizeConfPayload(bad, ""), null)
})

check("normalizeConfPayload accepte 5 slots + shuruq valide et le propage (F-09)", () => {
    const p = normalizeConfPayload({
        name: "M", times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "06:30"
    }, "")
    assert.notEqual(p, null)
    assert.deepEqual(Array.from(p.times), ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"])
    assert.equal(p.shuruq, "06:30")
})

check("normalizeConfPayload rejette 5 slots sans shuruq valide (F-09)", () => {
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00", "21:00"] }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "6:99" }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "chourouk" }, ""), null)
})

check("normalizeConfPayload rejette jumua/jumua2 invalides (F-09)", () => {
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, jumua: "99:99" }, ""), null)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, jumua: "pas une heure" }, ""), null)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, jumua2: "25:00" }, ""), null)
    const p = normalizeConfPayload({ times: OK_TIMES_6, jumua: "", jumua2: "" }, "")
    assert.notEqual(p, null)
    assert.equal(p.jumua, "")
    assert.equal(p.jumua2, "")
})

check("normalizeConfPayload rejette tableaux times malformés", () => {
    assert.equal(normalizeConfPayload({ times: [] }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00"] }, ""), null)   // <5
    assert.equal(normalizeConfPayload({ times: ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00", "22:00"] }, ""), null) // >6
    assert.equal(normalizeConfPayload({ times: "nope" }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "06:30", "13:00", "16:00", 42, "21:00"] }, ""), null)
})

check("normalizeConfPayload rejette payloads non-objet", () => {
    assert.equal(normalizeConfPayload(null, ""), null)
    assert.equal(normalizeConfPayload(undefined, ""), null)
    assert.equal(normalizeConfPayload("string", ""), null)
    assert.equal(normalizeConfPayload(42, ""), null)
})

check("normalizeConfPayload borne name/city à 160 car. et défaut '' (F-16)", () => {
    const p = normalizeConfPayload({
        name: "N".repeat(MAX_CONF_TEXT_LENGTH + 200),
        city: 42,
        times: OK_TIMES_6
    }, "")
    assert.equal(p.name.length, MAX_CONF_TEXT_LENGTH)
    assert.equal(p.city, "")
})

check("normalizeConfPayload UUID strict + slug vs expectedSlug (F-16)", () => {
    const uuid = "102c2ea0-2f65-4f71-adba-d562a487c021"
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, uuid: uuid }, "").mosqueUuid, uuid)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, mosqueUuid: uuid }, "").mosqueUuid, uuid)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, uuid: "not-a-uuid" }, "").mosqueUuid, "")
    // slug : vide → complété par la cible ; divergence → rejet
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6 }, "ma-mosquee").slug, "ma-mosquee")
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, slug: "ma-mosquee" }, "ma-mosquee").slug, "ma-mosquee")
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, slug: "autre" }, "ma-mosquee"), null)
})

check("normalizeConfPayload normalise announcements + shuruq des 6 slots (F-16)", () => {
    const p = normalizeConfPayload({
        times: OK_TIMES_6,
        announcements: [
            { id: 1, title: "ok", isDesktop: true },
            { title: "non desktop exclu", isDesktop: false }
        ]
    }, "")
    assert.equal(p.shuruq, "06:30")   // 6 slots : times[1] EST le shuruq
    assert.equal(p.announcements.length, 1)
    assert.equal(p.announcements[0].title, "ok")
})

check("extractConfFromSearchResponse renvoie null sur times invalides (F-09)", () => {
    const payload = JSON.stringify([{ slug: "t", name: "X", times: ["xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy"] }])
    assert.equal(extractConfFromSearchResponse(payload, "t"), null)
})

// === F-08 : normalizeAnnouncements — types, bornes, idempotence ===

check("normalizeAnnouncements ne lève plus sur champs non-chaîne (F-08)", () => {
    let items
    assert.doesNotThrow(() => { normalizeAnnouncements([{ title: {} }]) })
    items = normalizeAnnouncements([
        { title: {}, content: 42, image: [], updated: {}, id: NaN, isDesktop: true }
    ])
    assert.equal(items.length, 0, "tout vide → exclu, jamais de .trim() sur objet")
    items = normalizeAnnouncements([{ title: {}, content: "texte", isDesktop: true }])
    assert.equal(items.length, 1)
    assert.equal(items[0].title, "")
    assert.equal(items[0].content, "texte")
    assert.equal(items[0].image, "")
    assert.equal(items[0].updated, "")
    assert.equal(items[0].id, "")
})

check("normalizeAnnouncements id = number fini ou '' (F-08)", () => {
    const items = normalizeAnnouncements([
        { title: "a", id: 5 },
        { title: "b", id: "7" },
        { title: "c", id: Infinity },
        { title: "d", id: null },
        { title: "e" }
    ])
    // compare via JSON : les objets vivent dans le contexte vm (prototypes
    // d'un autre realm → deepEqual strict échoue sur la référence du proto).
    assert.equal(items.map(i => i.id).join("|"), "5||||")
})

check("normalizeAnnouncements image > 2048 ou host non-sûre rejetée (F-08)", () => {
    const long = "https://mawaqit.net/" + "x".repeat(2100)
    const items = normalizeAnnouncements([
        { title: "longue", image: long },
        { title: "hote", image: "https://evil.example.com/a.png" },
        { title: "plainhttp", image: "http://mawaqit.net/a.png" },
        { title: "ok", image: "HTTPS://IMG.MAWAQIT.NET/a.png".toLowerCase() }
    ])
    assert.equal(items[0].image, "", "> 2048 caractères rejeté")
    assert.equal(items[1].image, "", "host non allowlisté rejeté")
    assert.equal(items[2].image, "", "http simple rejeté")
    assert.equal(items[3].image, "https://img.mawaqit.net/a.png", "host sûr conservé")
})

check("normalizeAnnouncements JSON total <= 256 KiB (F-08)", () => {
    const raw = Array.from({ length: MAX_ANNOUNCEMENTS + 5 }, () => ({
        title: "T".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH),
        content: "C".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH),
        image: "https://mawaqit.net/" + "p".repeat(2000),
        updated: "u".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH),
        isDesktop: true
    }))
    const items = normalizeAnnouncements(raw)
    assert.ok(JSON.stringify(items).length <= 256 * 1024,
        "JSON normalisé borné à 256 KiB, got " + JSON.stringify(items).length)
})

check("normalizeAnnouncements idempotent (F-08, double passage normalizeConfPayload)", () => {
    const once = normalizeAnnouncements([
        { id: 3, title: " t ", content: 42, image: "https://mawaqit.net/a.png", updated: {}, isDesktop: true }
    ])
    const twice = normalizeAnnouncements(once)
    assert.equal(JSON.stringify(twice), JSON.stringify(once))
})

check("extractConfFromSearchResponse propage shuruq du chemin 5 slots (F-09)", () => {
    const payload = JSON.stringify([{ slug: "t", name: "X", localisation: "L", times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "06:30" }])
    const conf = extractConfFromSearchResponse(payload, "t")
    assert.notEqual(conf, null)
    assert.equal(conf.times.length, 6)
    assert.equal(conf.times[1], "06:30")
    assert.equal(conf.shuruq, "06:30")
})

console.log("logic tests passed (" + passed + " asserts)")
