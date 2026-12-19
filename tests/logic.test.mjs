// Tests de la couche metier (contents/ui/logic.js).
//
// MIGRATION node:test : ce fichier utilisait un helper maison
//   check(nom, fn) { try { fn() } catch { arret brutal du process } }
// qui rendait les 118 cas INDISCERNABLES dans la sortie de `node --test` : un
// seul cas opaque, et le premier echec arretait tout le fichier (les 117 autres
// n'etaient meme pas executes). Ici un cas par nom, un ok / not ok par nom,
// et TOUS les cas s'executent meme si le premier echoue — ce qui est justement
// ce qui permet de mesurer le rayon d'une mutation (plusieurs cas rouges
// nommes, pas un seul arret muet).
//
// Le resume final reste une ligne `logic tests passed (N cas)` : cette
// forme est FIGEE par tests/resource-policy.test.mjs (garde P2-6), qui compare
// N au compteur annonce dans le README. Attention : N compte des CAS, pas des
// assertions (il y en a 816 au total) — le mot « cas » est
// historique, herite par la garde, et ne peut pas etre change sans toucher
// ce fichier. C'est la seule chose que ce fichier ne controle pas lui-meme.

import { test as nodeTest, after } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";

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
  buildWorldSearchIndex,
  searchWorldMosques,
  searchNearestMosques,
  sanitizeWeatherForCache,
  mapWeatherDescToIcon,
  mapMawaqitWeatherIcon,
  buildWeatherApiUrl,
  buildMobilePageUrl,
  extractJsonObjectAt,
  tryReadWeatherCache,
  capConfDataForCache,
  parseGeoCity,
  parseGeoLocation,
  normalizeConfText,
  normalizeMosqueUuid,
  minutesOfDay,
  codePointLength,
  timeToDate,
  sliceCodePoints,
  stripDisplayControls,
  confForCache,
  cacheAgeFresh,
  normalizeMawaqitUrl,
} = context;
const MAX_SLUG_LENGTH = getConst("MAX_SLUG_LENGTH")
const MAX_GEO_CITY_LENGTH = getConst("MAX_GEO_CITY_LENGTH")
const MAX_ANNOUNCEMENTS = getConst("MAX_ANNOUNCEMENTS")
const MAX_ANNOUNCEMENT_TEXT_LENGTH = getConst("MAX_ANNOUNCEMENT_TEXT_LENGTH")
const MAX_HTML_PARSE_BYTES = getConst("MAX_HTML_PARSE_BYTES")
const MAX_SEARCH_INPUT_LENGTH = getConst("MAX_SEARCH_INPUT_LENGTH")
const MAX_SEARCH_RESULTS = getConst("MAX_SEARCH_RESULTS")
const MAX_SEARCH_RESULT_TEXT_LENGTH = getConst("MAX_SEARCH_RESULT_TEXT_LENGTH")
const MAX_CONF_DATA_BYTES = getConst("MAX_CONF_DATA_BYTES")

// node:test n'expose aucun compteur de cas. On le tient nous-memes : chaque
// cas passe par `test()`, qui delegue a node:test ET compte. Aucun arret
// brutal du process : un echec ne doit pas empecher les 117 cas suivants de
// tourner.
let cases = 0
let failures = 0
function test(name, fn) {
    cases += 1
    nodeTest(name, () => {
        try { fn() } catch (e) { failures += 1; throw e }
    })
}
after(() => {
    // TST-07 : ne jamais annoncer « passed » après un échec.
    if (failures === 0) console.log("logic tests passed (" + cases + " cas)")
    else console.log("logic tests FAILED (" + failures + "/" + cases + " cas)")
})

test("extractConfFromSearchResponse picks expected slug", () => {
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

test("extractConfFromSearchResponse absent jumua2 defaults empty", () => {
    const payload = JSON.stringify([
        { slug: "t", name: "T", localisation: "L", times: ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], jumua: "13:10" },
    ]);
    const conf = extractConfFromSearchResponse(payload, "t")
    assert.equal(conf.jumua, "13:10")
    assert.equal(conf.jumua2, "")
})

test("mapDailyPrayerTimes 6 entries", () => {
    const mapped = mapDailyPrayerTimes(["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], "")
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

test("mapDailyPrayerTimes 5 entries with shuruq", () => {
    const mapped = mapDailyPrayerTimes(["04:00", "12:30", "15:45", "18:20", "19:50"], "05:30")
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

test("mapDailyPrayerTimes Friday substitutes Jumua for Dhuhr", () => {
    // 6-slot path: index 2 (Dhuhr) replaced by jumua on Friday
    const mapped = mapDailyPrayerTimes(
        ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"],
        "", "13:10", true
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "13:10", "15:45", "18:20", "19:50"])
})

test("mapDailyPrayerTimes Friday no jumua keeps Dhuhr", () => {
    const mapped = mapDailyPrayerTimes(
        ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"],
        "", "", true
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

test("mapDailyPrayerTimes non-Friday ignores jumua", () => {
    const mapped = mapDailyPrayerTimes(
        ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"],
        "", "13:10", false
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"])
})

test("mapDailyPrayerTimes Friday 5-slot path substitutes", () => {
    // 5-slot path: shuruq injected at index 1, then Dhuhr at index 2 replaced
    const mapped = mapDailyPrayerTimes(
        ["04:00", "12:30", "15:45", "18:20", "19:50"], "05:30", "13:10", true
    )
    assert.deepEqual(Array.from(mapped), ["04:00", "05:30", "13:10", "15:45", "18:20", "19:50"])
})

test("mapDailyPrayerTimes non-array times returns []", () => {
    assert.deepEqual(Array.from(mapDailyPrayerTimes(null, "")), [])
    assert.deepEqual(Array.from(mapDailyPrayerTimes(undefined, "")), [])
    assert.deepEqual(Array.from(mapDailyPrayerTimes("not-array", "")), [])
})

test("isValidMawaqitUrl accepts valid URL", () => {
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/mosqueederueil"), true)
    assert.equal(isValidMawaqitUrl("https://example.com/fr/mosque"), false)
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/mosqueederueil"), "mosqueederueil")
})

// === F-06: parseur strict et canonique — parseMawaqitUrl ===

test("parseMawaqitUrl canonicalise le format desktop", () => {
    const p = parseMawaqitUrl("https://mawaqit.net/fr/mosqueederueil")
    assert.deepEqual({ canonical: p.canonical, lang: p.lang, slug: p.slug, isMobile: p.isMobile }, {
        canonical: "https://mawaqit.net/fr/mosqueederueil",
        lang: "fr",
        slug: "mosqueederueil",
        isMobile: false
    })
})

test("parseMawaqitUrl accepte /m/ et retire www dans le canonique", () => {
    const p = parseMawaqitUrl("https://www.mawaqit.net/ar/m/grand-mosquee")
    assert.equal(p.canonical, "https://mawaqit.net/ar/m/grand-mosquee")
    assert.equal(p.lang, "ar")
    assert.equal(p.slug, "grand-mosquee")
    assert.equal(p.isMobile, true)
})

test("parseMawaqitUrl tolère espaces périphériques et charset slug complet", () => {
    const p = parseMawaqitUrl("  https://mawaqit.net/fr/aA0._~-  ")
    assert.equal(p.slug, "aA0._~-")
    assert.equal(p.canonical, "https://mawaqit.net/fr/aA0._~-")
})

test("parseMawaqitUrl rejette query, fragment, chemin extra, trailing slash", () => {
    // Reproduction F-06 inversée : les deux premiers étaient ACCEPTÉS avant.
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug?x=1"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug/extra"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug#frag"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/slug/"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr//slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/m/"), null)
})

// RFC 3986 §3.1 : le SCHÉMA est case-insensitive. "HTTPS://" est donc
// accepté et canonisé en minuscules. Ce qui reste refusé : http://,
// ftp://, et toute URL sans "//" — on ne SUBSTITUE toujours rien.
test("parseMawaqitUrl exige https (insensible à la casse) sans substitution", () => {
    assert.equal(parseMawaqitUrl("http://mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("ftp://mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("/fr/mosquee"), null)
    assert.equal(parseMawaqitUrl("https:/mawaqit.net/fr/slug"), null)
    // Schéma et host en majuscules : acceptés puis canonisés.
    const up = parseMawaqitUrl("HTTPS://MAWAQIT.NET/fr/slug")
    assert.equal(up.canonical, "https://mawaqit.net/fr/slug")
    assert.equal(up.lang, "fr")
    assert.equal(up.slug, "slug")
})

test("parseMawaqitUrl rejette port et credentials", () => {
    assert.equal(parseMawaqitUrl("https://mawaqit.net:443/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net:8443/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://user@mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net@evil.net/fr/slug"), null)
})

test("parseMawaqitUrl rejette sous-domaines hostiles (host insensible à la casse)", () => {
    assert.equal(parseMawaqitUrl("https://mawaqit.net.evil.com/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://fr.mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://xwww.mawaqit.net/fr/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.invalid/fr/slug"), null)
    // RFC 3986 §3.2.2 : le HOST est case-insensitive…
    assert.equal(parseMawaqitUrl("https://MAWAQIT.NET/fr/slug").canonical,
        "https://mawaqit.net/fr/slug")
    assert.equal(parseMawaqitUrl("https://WWW.MAWAQIT.NET/fr/slug").canonical,
        "https://mawaqit.net/fr/slug")
    // …mais le segment de LANGUE est un segment de CHEMIN : il reste
    // sensible à la casse. Une URL « /FR/ » n'est pas l'URL française.
    assert.equal(parseMawaqitUrl("https://mawaqit.net/FR/slug"), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/Fr/slug"), null)
})

test("parseMawaqitUrl exige lang 2 minuscules et slug non vide [A-Za-z0-9._~-]", () => {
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

test("parseMawaqitUrl rejette non-string et vide", () => {
    assert.equal(parseMawaqitUrl(""), null)
    assert.equal(parseMawaqitUrl(null), null)
    assert.equal(parseMawaqitUrl(undefined), null)
    assert.equal(parseMawaqitUrl(42), null)
    assert.equal(parseMawaqitUrl({}), null)
})

test("isValidMawaqitUrl = parseMawaqitUrl !== null (ancres F-06)", () => {
    // Reproduction exacte de review.md F-06 : ces deux cas rentraient true.
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/slug?x=1"), false)
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/slug/extra"), false)
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/slug"), true)
    assert.equal(isValidMawaqitUrl("https://mawaqit.net/fr/m/slug"), true)
})

test("extractSlugFromMawaqitUrl ne retourne JAMAIS m pour /fr/m/slug", () => {
    // Reproduction F-06 : retournait "m" avant le correctif.
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/m/slug"), "slug")
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/mosqueederueil"), "mosqueederueil")
    assert.equal(extractSlugFromMawaqitUrl("https://mawaqit.net/fr/slug/extra"), "")
    assert.equal(extractSlugFromMawaqitUrl("https://evil.net/fr/slug"), "")
})

test("extractConfFromSearchResponse empty array returns null", () => {
    const conf = extractConfFromSearchResponse("[]", "x")
    assert.equal(conf, null)
})

test("extractConfFromSearchResponse slug mismatch returns null", () => {
    const payload = JSON.stringify([
        { slug: "other", name: "Other", localisation: "Paris", times: ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"] },
    ])
    const conf = extractConfFromSearchResponse(payload, "target")
    assert.equal(conf, null)
})

test("computeNextPrayer all empty returns null", () => {
    const next = computeNextPrayer(["", "", "", "", "", ""], new Date())
    assert.equal(next, null)
})

test("computeNextPrayer invalid time returns null", () => {
    const next = computeNextPrayer(["04:00", "05:30", "99:99", "15:45", "18:20", "19:50"], new Date())
    assert.equal(next, null)
})

// Les trois constantes DEFAULT_* ont été SUPPRIMÉES de logic.js : elles
// n'étaient lues ni dans le module ni dans aucun .qml — les valeurs
// autoritatives vivent dans MawaqitBackend.qml (cacheTtlMs,
// weatherCacheTtlMs, maxRetryCount). Ce check n'affirmait que "> 0",
// ce qui passait encore en passant le TTL de 24 h à 1 ms.
test("bornes du module positives", () => {
    assert.equal(MAX_HTML_PARSE_BYTES > 0, true)
    assert.equal(MAX_SEARCH_INPUT_LENGTH > 0, true)
    assert.equal(MAX_SEARCH_RESULTS > 0, true)
    assert.equal(MAX_SEARCH_RESULT_TEXT_LENGTH > 0, true)
    assert.equal(MAX_SLUG_LENGTH > 0, true)
    assert.equal(MAX_GEO_CITY_LENGTH > 0, true)
    // Ces 12 assertions vivaient au niveau module, hors de tout cas : un
    // échec y faisait tomber le fichier ENTIER, sans nom de cas. Elles
    // rejoignent ici pour être attribuables.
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
})

test("computeNextPrayer at 10:00 returns Dhuhr", () => {
    const now = new Date()
    now.setHours(10, 0, 0, 0)
    const next = computeNextPrayer(["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"], now)
    assert.equal(next.index, 2)
    assert.equal(next.time, "12:30")
})

test("computeNextPrayer at 23:59 wraps to Fajr", () => {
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

test("isFriday is true on Friday, false otherwise", () => {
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

test("Friday pipeline: mapDailyPrayerTimes substitutes Jumua at index 2", () => {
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

test("Friday pipeline: day-rollover (Fri → Sat) restores Dhuhr", () => {
    // Caller switches isFriday based on current date — on Saturday, slot
    // 2 is the original Dhuhr time, not Jumua. _recomposeTimes is called
    // on every countdown tick so this transition is automatic.
    const rawTimes = ["05:30", "06:15", "13:53", "16:00", "19:30", "21:00"]
    const composedSat = mapDailyPrayerTimes(rawTimes, "", "12:45", false)
    assert.equal(composedSat[2], "13:53", "Dhuhr is restored on Saturday")
})

test("Friday no jumua: Dhuhr preserved even on Friday", () => {
    // Some mosques don't publish a Jumua time. _recomposeTimes gates the
    // substitution on `useJumua = isFriday && dailyPrayerJumua`, so an
    // empty jumua string means no replacement.
    const rawTimes = ["05:30", "06:15", "13:53", "16:00", "19:30", "21:00"]
    const composed = mapDailyPrayerTimes(rawTimes, "", "", true)
    assert.equal(composed[2], "13:53")
})

test("normalizeAnnouncements caps at MAX_ANNOUNCEMENTS", () => {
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

test("isSafeRemoteImageUrl allowlist mawaqit.net", () => {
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

test("isSafeRemoteImageUrl F-19 refuse credentials, port, @ (query/fragment), >2048", () => {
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

test("M3 : isSafeRemoteImageUrl exige un vrai segment de chemin", () => {
    // Host + slash nu (ou double slash) n'est pas une image : la page
    // d'accueil serait téléchargée comme source d'image.
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net/"), false)
    assert.equal(isSafeRemoteImageUrl("https://images.mawaqit.net/"), false)
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net//"), false)
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net////"), false)
    // Query/fragment seuls sans chemin refusés aussi.
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net?x=1"), false)
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net#frag"), false)
    // Un seul caractère de chemin reste suffisant (comportement inchangé).
    assert.equal(isSafeRemoteImageUrl("https://mawaqit.net/a"), true)
    assert.equal(isSafeRemoteImageUrl("https://cdn.mawaqit.net/img.png"), true)
})

test("extractConfData from <script>", () => {
    const html = '<script>const confData = {"name":"Mosque","times":["04:00","05:30","12:30","15:45","18:20","19:50"],"jumua":"13:10","announcements":[{"id":1,"title":"Test 1","content":"Hello","isMobile":true,"isDesktop":true},{"id":2,"title":"Test 2","isMobile":false,"isDesktop":true}]}</script>'
    const conf = extractConfData(html)
    assert.equal(conf.name, "Mosque")
    assert.equal(conf.jumua, "13:10")

    const announcements = context.extractAnnouncementsFromHtml(html)
    assert.equal(announcements.length, 1)
    assert.equal(announcements[0].title, "Test 1")
    assert.equal(announcements[0].content, "Hello")
})

// Mawaqit v4.134+ n'injecte plus `confData = {...}` dans la page publique :
// elle publie un calendrier annuel chiffré dans `#screen-payload`.
function makeScreenPayloadHtml(payload) {
    const key = "k3Yq9vT2mW8xR4pL7nB1cZ6hJ0sD5fGa"
    const plain = Buffer.from(JSON.stringify(payload), "utf8")
    const cipher = Buffer.alloc(16 + plain.length)
    // IV factice déterministe : le déchiffreur n'utilise que les 16 premiers
    // octets comme masque, pas comme secret.
    for (let i = 0; i < 16; ++i) cipher[i] = i + 1
    for (let s = 16; s < cipher.length; ++s) {
        const o = s - 16
        cipher[s] = plain[o] ^ cipher[o % 16] ^ key.charCodeAt(o % 32)
    }
    const times = ["06:43", "08:39", "12:48", "14:38", "16:58", "19:00"]
    return '<h1>\n  Mosquée de Rueil-Malmaison - Malmaison\n</h1>'
        + '<div id="weather" data-remote="/api/2.0/mosque/c22619a7-374d-4392-a6bd-a772bd8ea7ce/weather?unit=C"></div>'
        + '<script>let confData2 = {"ignored":true}</script>'
        + '<script type="application/octet-stream" id="screen-payload">'
        + cipher.toString("base64") + '</script>'
        + '</body>'
}

test("extractConfData lit le screen-payload chiffré (page Mawaqit v4.134)", () => {
    const calendar = Array.from({ length: 12 }, () => ({}))
    calendar[11] = {
        "17": ["06:43", "08:39", "12:48", "14:38", "16:58", "19:00"],
        "18": ["06:44", "08:40", "12:49", "14:39", "16:59", "19:01"],
    }
    const iqamaCalendar = Array.from({ length: 12 }, () => ({}))
    const html = makeScreenPayloadHtml({
        jumua: "12:30",
        jumua2: "13:30",
        calendar,
        iqamaCalendar,
    })
    const conf = extractConfData(html, new Date(2026, 11, 17, 11, 0, 0))
    assert.ok(conf)
    assert.equal(conf.name, "Mosquée de Rueil-Malmaison - Malmaison")
    assert.deepEqual(Array.from(conf.times), ["06:43", "08:39", "12:48", "14:38", "16:58", "19:00"])
    assert.equal(conf.shuruq, "08:39")
    assert.equal(conf.jumua, "12:30")
    assert.equal(conf.jumua2, "13:30")
    assert.equal(conf.mosqueUuid, "c22619a7-374d-4392-a6bd-a772bd8ea7ce")
})

test("extractConfData screen-payload : base64 invalide ou jour absent → null", () => {
    const calendar = Array.from({ length: 12 }, () => ({}))
    calendar[11]["17"] = ["06:43", "08:39", "12:48", "14:38", "16:58", "19:00"]
    const missingDay = makeScreenPayloadHtml({ jumua: "12:30", calendar })
    assert.equal(extractConfData(missingDay, new Date(2026, 11, 18, 11, 0, 0)), null)
    const malformed = '<h1>X</h1><script id="screen-payload">!!!pas-base64!!!</script>'
    assert.equal(extractConfData(malformed, new Date(2026, 11, 17)), null)
})

test("isSafeSearchInput rejects control chars and long input", () => {
    assert.equal(isSafeSearchInput("Paris"), true)
    assert.equal(isSafeSearchInput("Rueil-Malmaison"), true)
    assert.equal(isSafeSearchInput(""), false)
    assert.equal(isSafeSearchInput(null), false)
    assert.equal(isSafeSearchInput(undefined), false)
    assert.equal(isSafeSearchInput(123), false)
    assert.equal(isSafeSearchInput("a".repeat(MAX_SEARCH_INPUT_LENGTH + 1)), false)
    assert.equal(isSafeSearchInput("javascript:alert(1)"), false)
})

// === T-6 : le bloc « rejects Cc/Cf » a été SUPPRIMÉ de cette suite. ========
//
// Mesure (node, /tmp/opencode/probe2.mjs) : les 108 points de code Cc/Cf du
// BMP — que Node identifie via /^[\p{Cc}\p{Cf}]$/u, c'est-à-dire la base
// Unicode, PAS le regex de production — sont TOUS refusés par isSafeSearchInput
// même après suppression de la ligne `if (UNSAFE_FORMAT_RE.test(raw))`.
// Raison : sous Node, buildSafeSearchRe() réussit (`\p{...}` est supporté) et
// la whitelist `[\p{L}\p{M}\p{N} \-'’.]` exclut déjà Cc et Cf par
// construction. Toute assertion `isSafeSearchInput("a\u202Eb") === false`
// passe donc avec ET sans la garde : elle ne pouvait pas échouer, et
// désactiver la garde laissait cette suite verte.
//
// La garde n'est PAS inutile pour autant : sous le moteur QML V4, `\p{...}`
// lève « Invalid regular expression » (constaté sous Qt 6.11) et le repli
// `buildSafeSearchRe()` retombe sur des plages explicites qui INCLUENT
// U+0600-U+06FF — donc des caractères Cf arabes. C'est là que
// UNSAFE_FORMAT_RE est porteuse, et c'est ce chemin-là que couvre
// `tests/qml/tst_runtime.qml` (test_search_input_unicode_qml_engine), hors
// périmètre de ce fichier. Le comportement reste donc couvert, mais au niveau
// où il est réellement observable : la suite QML.

test("isSafeSearchInput refuse tous les Cc/Cf du BMP sans dependre de UNSAFE_FORMAT_RE", () => {
    // Ce test ne porte PAS sur la garde UNSAFE_FORMAT_RE (redondante sous
    // Node, voir ci-dessus) : il porte sur la WHITELIST, qui doit être étanche
    // à ces 108 caractères par elle-même. Oracle indépendant = les catégories
    // Unicode de Node, pas le regex de production.
    const CC_OR_CF = /^[\p{Cc}\p{Cf}]$/u
    let scanned = 0
    for (let cp = 0; cp <= 0xffff; ++cp) {
        // D2/UI-10 : U+200C (ZWNJ) et U+200D (ZWJ) sont des Cf LÉGITIMES
        // (persan, indic, emoji) — exception explicite, pas un oubli.
        if (cp === 0x200C || cp === 0x200D) continue
        const ch = String.fromCodePoint(cp)
        if (!CC_OR_CF.test(ch)) continue
        ++scanned
        assert.equal(isSafeSearchInput(ch + "a"), false,
            "U+" + cp.toString(16).toUpperCase().padStart(4, "0")
                + " est un Cc/Cf et doit être refusé")
    }
    assert.equal(scanned, 106, "le jeu de contrôle Cc/Cf du BMP a bien été couvert (200C/200D exclus, D2)")
})

// F-17 : \p{M} est ce qui fait accepter une forme DÉCOMPOSÉE. Le commentaire
// de logic.js le signale comme indispensable (presse-papier macOS/Safari, PDF,
// données Apple), mais aucune fixture Node n'était en NFD : retirer \p{M} de
// la whitelist laissait la suite verte. Les marques ne sont pas couvertes par
// UNSAFE_FORMAT_RE (qui rejette Cc/Cf, pas Mn/Mc), donc le refus viendrait
// bien de la whitelist.
test("isSafeSearchInput accepte les formes décomposées NFD (dépend de \\p{M})", () => {
    assert.equal(isSafeSearchInput("Cafe\u0301"), true, "e + U+0301 aiguë combinante")
    assert.equal(isSafeSearchInput("Re\u0301sume\u0301"), true, "deux voyelles combinantes")
    assert.equal(isSafeSearchInput("che\u0327"), true, "c-cedille décomposée")
    assert.equal(isSafeSearchInput("\u0645\u0633\u064E\u062C\u0650\u062F"), true, "arabe vocalisé")
    // Un Combining Diacritical Marks High qui n'est PAS une marque
    // (U+2020 est un format) reste refusé : la frontière est la catégorie.
    assert.equal(isSafeSearchInput("a\u2020b"), false)
    // Contre-épreuve : un pictogramme n'est ni L, ni M, ni N.
    assert.equal(isSafeSearchInput("Mosquée \uD83D\uDE00"), false, "emoji refusé")
})

// F-17 : validation Unicode (README promet arabe/cyrillique/tous scripts).
// I2 : les mêmes scripts sont couverts dans les deux chemins —
// tst_runtime (moteur QML V4, ranges de secours) doit voir les mêmes
// acceptations que ce test (chemin \p{...}).
test("isSafeSearchInput accepts non-Latin scripts (F-17)", () => {
    assert.equal(isSafeSearchInput("مسجد"), true)                 // arabe
    assert.equal(isSafeSearchInput("мечеть"), true)                // cyrillique
    assert.equal(isSafeSearchInput("\u6E05\u771F\u5BFA"), true)             // chinois (Han)
    assert.equal(isSafeSearchInput("Mosquée cairo-9 rue"), true)   // latin accentué + chiffres
    assert.equal(isSafeSearchInput("مسجد السلام"), true)           // arabe avec espace
    assert.equal(isSafeSearchInput("12 rue."), true)               // points autorisés
    assert.equal(isSafeSearchInput("ירושלים"), true)               // hébreu (I2)
    assert.equal(isSafeSearchInput("กรุงเทพ"), true)               // thaï (I2)
    assert.equal(isSafeSearchInput("मस्जिद"), true)             // devanagari (I2)
    assert.equal(isSafeSearchInput("モスク"), true)               // kana (I2)
    assert.equal(isSafeSearchInput("모스크"), true)               // hangul (I2)
    assert.equal(isSafeSearchInput("๑๐"), true)                 // chiffres thaï (I2)
    assert.equal(isSafeSearchInput("१२"), true)                 // chiffres devanagari (I2)
})

test("isSafeSearchInput borne en code points (F-17)", () => {
    assert.equal(isSafeSearchInput("م".repeat(MAX_SEARCH_INPUT_LENGTH)), true)
    assert.equal(isSafeSearchInput("م".repeat(MAX_SEARCH_INPUT_LENGTH + 1)), false)
    // 200 lettres astrales (Deseret, \p{L}) = 400 unités UTF-16 mais 200 code
    // points → accepté si décompte en code points, rejeté si .length UTF-16.
    assert.equal(isSafeSearchInput("\u{10400}".repeat(200)), true)
})

test("sanitizeSearchResults caps and truncates API results", () => {
    const raw = Array.from({ length: MAX_SEARCH_RESULTS + 5 }, (_, i) => ({
        name: "N".repeat(MAX_SEARCH_RESULT_TEXT_LENGTH + 5),
        slug: i === 0 ? "mosque-1" : "mosque-" + i,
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

// T-5 : le désinfectant de slug n'était JAMAIS exercé. Toutes les fixtures
// ci-dessus portent des slugs légaux [A-Za-z0-9._~-], pour lesquels
// `.replace(/[^A-Za-z0-9._~-]/g, "")` est un no-op : la ligne était donc
// transparente. Ces deux entrées la rendent visible — et le nettoyage est
// attendu caractère par caractère, pas « une chaîne approchante ».
test("sanitizeSearchResults écarte (validate-and-skip) les slugs hors [A-Za-z0-9._~-]", () => {
    // NET-03 : jamais tronquer/mangler un slug — « ../../etc/passwd »
    // nettoyé en « ....etcpasswd » désignait une AUTRE mosquée. Un slug
    // invalide fait sauter l'ENTRÉE, pas seulement les caractères.
    const traversal = sanitizeSearchResults([
        { name: "n", slug: "../../etc/passwd", localisation: "l" }
    ])
    assert.equal(traversal.length, 0, "slug avec séparateurs : entrée écartée")

    const hostile = sanitizeSearchResults([
        { name: "n", slug: "a b/c?d#e", localisation: "l" }
    ])
    assert.equal(hostile.length, 0, "espace, /, ? et # : entrée écartée, jamais réécrite")
})

test("sanitizeSearchResults supprime un slug intégralement hostile (pas de résultat vide)", () => {
    // Un slug qui ne survit pas au nettoyage ne doit JAMAIS produire une
    // entrée au slug vide : l'UI cliquerait alors sur une URL qui ne peut
    // pas être construite.
    const items = sanitizeSearchResults([
        { name: "n", slug: "///??#", localisation: "l" },
        { name: "n2", slug: 42, localisation: "l" },
        { name: "n3", slug: "  ", localisation: "l" },
    ])
    assert.equal(items.length, 0)
})

// m-07 : l'ancien code faisait `.toString()` sur `name` et `localisation`
// sans garde de type. `{toString: 1}` levait une TypeError, et cette TypeError
// est levée à l'INTÉRIEUR du try de MosqueSearchPane.qml → la page ENTIÈRE de
// résultats était jetée puis rejouée 3 fois sur les mêmes octets. On vérifie
// les deux propriétés : aucun throw, ET la page est conservée.
test("sanitizeSearchResults isole un champ name non-chaîne sans perdre la page", () => {
    assert.doesNotThrow(() => {
        sanitizeSearchResults([{ name: { toString: 1 }, slug: "ok", localisation: "l" }])
    })
    const items = sanitizeSearchResults([
        { name: "avant", slug: "ok1", localisation: "l" },
        { name: { toString: 1 }, slug: "ok2", localisation: "l" },
        { name: "apres", slug: "ok3", localisation: "l" },
    ])
    assert.equal(items.length, 3, "le champ fautif n'entraîne pas ses voisins")
    assert.equal(items[1].name, "", "un objet n'est jamais rendu en \"[object Object]\"")
    assert.equal(items[1].slug, "ok2", "le reste de l'entrée est conservé")
    assert.equal(items[2].name, "apres", "les entrées suivantes survivent")
    // Même traitement pour localisation, et refus d'un slug non-chaîne.
    const loc = sanitizeSearchResults([{ name: "n", slug: "ok", localisation: {} }])
    assert.equal(loc[0].localisation, "")
    assert.equal(sanitizeSearchResults([{ name: "n", slug: 42, localisation: "l" }]).length, 0)
})

// m-15 : un bidi override dans un nom de mosquée distant dessine un résultat
// dont le propriétaire apparent est une AUTRE mosquée. Ici le contrôle n'est
// PAS redondant (contrairement à isSafeSearchInput) : il n'y a pas de
// whitelist de lettres derrière, le nom est rendu tel quel s'il passait.
test("sanitizeSearchResults vide un nom ou une ville contenant un format Cc/Cf", () => {
    const items = sanitizeSearchResults([
        { name: "A\u202EB", slug: "ok", localisation: "L\u202ER" },
        { name: "A\u200BB", slug: "ok2", localisation: "ville" },
    ])
    // D2 (NET-13/LOG-10/UI-11) : les contrôles bidi/format sont STRIPPÉS
    // caractère par caractère — le nom lisible survit, l'invisible part.
    assert.equal(items[0].name, "AB", "U+202E strippé, le nom reste lisible")
    assert.equal(items[0].localisation, "LR", "…ni dans la ville")
    assert.equal(items[1].name, "AB", "U+200B strippé, pas un blanking du champ")
    assert.equal(items[1].localisation, "ville", "champ sain inchangé")
    assert.equal(items[1].slug, "ok2", "l'entrée reste sélectionnable")
})

test("buildWorldSearchIndex convertit les lignes carte en index local sûr", () => {
    const index = buildWorldSearchIndex([
        ["mosqueederueil", "Mosquée de Rueil-Malmaison", "20 Rue des Mazurières", "Malmaison", "92500"],
        ["bad slug", "Invalide", "", "Ville", "00000"],
        ["ok-vide", "", "", "", ""],
        ["ok-controle", "A\u202EB", "x", "Ville", "75000"],
        ["ok-long", "N".repeat(MAX_SEARCH_RESULT_TEXT_LENGTH + 50), "", "", ""],
        null,
        [42, "Nom", "", "", ""],
    ])
    assert.equal(index.length, 3)
    assert.equal(index[0].slug, "mosqueederueil")
    assert.equal(index[0].localisation, "Malmaison 92500")
    assert.equal(index[1].name, "AB", "les contrôles bidi/format sont strippés")
    assert.equal(Array.from(index[2].name).length, MAX_SEARCH_RESULT_TEXT_LENGTH,
        "nom tronqué en points de code")
})

test("searchWorldMosques matche accents, casse, adresse, code postal et slug", () => {
    const index = buildWorldSearchIndex([
        ["mosqueederueil", "Mosquée de Rueil-Malmaison", "20 Rue des Mazurières", "Malmaison", "92500"],
        ["grande-mosquee-de-lyon", "Grande Mosquée de Lyon", "1 Rue de la Paix", "Lyon", "69001"],
    ])
    const slugsFor = q => Array.from(searchWorldMosques(index, q), r => r.slug)
    assert.deepEqual(slugsFor("mosquee rueil"), ["mosqueederueil"])
    assert.deepEqual(slugsFor("MOSQUEE RUEIL"), ["mosqueederueil"])
    assert.deepEqual(slugsFor("rue des mazurieres"), ["mosqueederueil"])
    assert.deepEqual(slugsFor("92500"), ["mosqueederueil"])
    assert.deepEqual(slugsFor("mosqueederueil"), ["mosqueederueil"])
    assert.deepEqual(slugsFor("zzzz"), [])
    const result = searchWorldMosques(index, "rueil")[0]
    assert.equal(result.name, "Mosquée de Rueil-Malmaison")
    assert.equal(result.localisation, "Malmaison 92500")
    assert.equal("hay" in result, false, "l'index interne n'est pas exposé dans les résultats")
})

test("searchWorldMosques classe la ville avant les sous-chaînes d'adresse et de slug", () => {
    // Cas réel : « nant » doit remonter Nanterre/Nantes avant les mosquées de
    // Tadjnant (slug) et les adresses Turunlinnantie / Henri Dunant.
    const index = buildWorldSearchIndex([
        ["masjid-ltaqwa-tajnant-43007-algeria", "مسجد التقوى", "حي هواري بومدين تاجنانت", "تاجنانت", "43007"],
        ["masjid-darul-aman-helsinki", "Masjid Darul Aman", "Turunlinnantie 14", "HELSINKI", "00930"],
        ["masjid-nour-creil", "Masjid Nour", "57 Rue Henri Dunant", "Creil", "60100"],
        ["institut-ibn-badis-nanterre", "Institut Ibn Badis", "1 rue Jean Jaurès", "Nanterre", "92000"],
        ["mosquee-nantes", "Mosquée de Nantes", "2 rue X", "Nantes", "44000"],
    ])
    const slugsFor = q => Array.from(searchWorldMosques(index, q), r => r.slug)
    const nant = slugsFor("nant")
    assert.equal(nant[0], "institut-ibn-badis-nanterre",
        "une ville en préfixe doit passer avant les sous-chaînes de slug/adresse")
    assert.equal(nant[1], "mosquee-nantes", "deuxième ville en préfixe")
    assert.ok(nant.indexOf("masjid-ltaqwa-tajnant-43007-algeria") > 1,
        "le slug tadjnant ne doit pas passer avant une ville")
    assert.ok(nant.indexOf("masjid-nour-creil") > 1,
        "l'adresse Henri Dunant ne doit pas passer avant une ville")
})

test("searchWorldMosques classe la ville avant une sous-chaîne au milieu d'un mot", () => {
    // Cas réel : « new » doit remonter Newport avant Schöneweider (Berlin) et
    // Second New Cairo (adresse).
    const index = buildWorldSearchIndex([
        ["gazi-osman-pasa-cami-berlin", "Gazi Osman Paşa Cami", "Schöneweider Str. 11", "BERLIN", "12055"],
        ["samh-bn-zyd-b2-lqahrh", "مسجد أسامة بن زيد", "Second New Cairo, Cairo Governorate", "القاهرة", "19519"],
        ["newport-diyanet", "Newport Diyanet", "1 High Street", "NEWPORT", "NP20 2JE"],
    ])
    const slugs = Array.from(searchWorldMosques(index, "new"), r => r.slug)
    assert.equal(slugs[0], "newport-diyanet", "la ville en préfixe passe devant")
    assert.ok(slugs.indexOf("gazi-osman-pasa-cami-berlin") > 0,
        "Schöneweider ne doit pas passer avant Newport")
})

test("searchWorldMosques classe les débuts de mot avant les sous-chaînes en milieu de ville", () => {
    // Cas réel : « rue » doit remonter Rueil (début de mot) avant Teruel,
    // Cintruénigo ou St-Jean-de-la-Ruelle (qui ne contiennent « rue » qu'au
    // milieu d'un mot).
    const index = buildWorldSearchIndex([
        ["markez-islami-teruel", "المركز الاسلامي اندورا", "", "Teruel", "44500"],
        ["ihsen-cintruenigo", "مسجد الإحسان", "calle francisco chivite", "Cintruénigo", "31592"],
        ["al-baraka-sjr", "Mosquée Arrahma", "", "St-Jean-de-la-Ruelle", "45140"],
        ["mosqueederueil", "Mosquée de Rueil-Malmaison", "20 Rue des Mazurières", "Malmaison", "92500"],
    ])
    const slugs = Array.from(searchWorldMosques(index, "rue"), r => r.slug)
    assert.equal(slugs[0], "mosqueederueil",
        "Rueil (début de mot dans le nom) passe avant les villes où « rue » est au milieu")
    assert.ok(slugs.indexOf("markez-islami-teruel") > 0,
        "Teruel (sous-chaîne milieu de mot) ne doit pas passer avant")
})

test("searchWorldMosques plafonne à MAX_SEARCH_RESULTS et tolère les entrées invalides", () => {
    const rows = []
    for (let i = 0; i < MAX_SEARCH_RESULTS + 10; ++i) {
        rows.push(["mosquee-paris-" + i, "Mosquée de Paris " + i, "", "Paris", "75000"])
    }
    const index = buildWorldSearchIndex(rows)
    assert.equal(index.length, MAX_SEARCH_RESULTS + 10)
    assert.equal(searchWorldMosques(index, "paris").length, MAX_SEARCH_RESULTS)
    assert.deepEqual(Array.from(searchWorldMosques(index, "")), [])
    assert.deepEqual(Array.from(searchWorldMosques(index, "   ")), [])
    assert.deepEqual(Array.from(searchWorldMosques(index, null)), [])
    assert.deepEqual(Array.from(searchWorldMosques(null, "paris")), [])
    assert.deepEqual(Array.from(searchWorldMosques([], "paris")), [])
    assert.deepEqual(Array.from(buildWorldSearchIndex(null)), [])
    assert.deepEqual(Array.from(buildWorldSearchIndex("pas un tableau")), [])
})

test("searchNearestMosques trie par distance et renvoie 4 résultats sûrs", () => {
    const index = buildWorldSearchIndex([
        ["mosquee-salam-suresnes", "Mosquée Salam", "5 Rue des Velettes", "Suresnes", "92150", 48.8754612, 2.2274346],
        ["mosquee-arrahma-puteaux", "Mosquée Arrahma", "1 Rue X", "Puteaux", "92800", 48.8843, 2.2392],
        ["institut-ibn-badis-nanterre", "Institut Ibn Badis", "1 Rue Y", "Nanterre", "92000", 48.8925, 2.2190],
        ["mosquee-rueil", "Mosquée de Rueil-Malmaison", "20 Rue des Mazurières", "Malmaison", "92500", 48.8640, 2.1900],
        ["mosquee-colombes", "Mosquée Arrahma", "Rue Z", "Colombes", "92700", 48.9230, 2.2520],
        ["grande-mosquee-lyon", "Grande Mosquée de Lyon", "1 Rue de la Paix", "Lyon", "69001", 45.7600, 4.8300],
        ["sans-coordonnees", "Sans coordonnées", "", "Suresnes", "92150"],
    ])
    const nearest = Array.from(searchNearestMosques(index, 48.8754612, 2.2274346))
    assert.equal(nearest.length, 4, "4 résultats par défaut")
    assert.deepEqual(nearest.map(r => r.slug), [
        "mosquee-salam-suresnes",
        "mosquee-arrahma-puteaux",
        "institut-ibn-badis-nanterre",
        "mosquee-rueil",
    ])
    assert.equal(nearest[0].name, "Mosquée Salam")
    assert.equal(nearest[0].localisation, "Suresnes 92150")
    assert.equal("lat" in nearest[0], false, "coordonnées internes non exposées")
    assert.equal("hay" in nearest[0], false)
    assert.deepEqual(Array.from(searchNearestMosques(index, 48.8754612, 2.2274346, 2))
        .map(r => r.slug), ["mosquee-salam-suresnes", "mosquee-arrahma-puteaux"])
    assert.deepEqual(Array.from(searchNearestMosques(index, 200, 2)), [])
    assert.deepEqual(Array.from(searchNearestMosques(index, 48.8, "2.2")), [])
    assert.deepEqual(Array.from(searchNearestMosques(null, 48.8, 2.2)), [])
    assert.deepEqual(Array.from(searchNearestMosques(index, 0, 0, 0)), [])
})

test("HTML cap (DoS defense)", () => {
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

// `temp_C` — le champ qui alimente `backend.temperature` dans PrayerFetcher.qml
// ((current.temp_C||"") + "°C"). Deux propriétés doivent tenir :
//  - la normalisation doit être BORNEE et TYPÉE (sinon Number(null)=0,
//    Number(true)=1, Number([])=0, Number("")=0 affichent un faux 0/1 °C) ;
//  - l'aller-retour ÉCRITURE (sanitize) -> LECTURE (tryReadWeatherCache) ne
//    doit rien perdre ; il est vérifié plus bas, après les constantes
//    d'horloge dont il a besoin.
test("sanitizeWeatherForCache : DTO borne et temperature typée", () => {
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
    // Le 0 LÉGITIME. L'ancien code faisait String(0 || "") === "" : un vrai
    // 0 °C devenait la chaîne vide. tryReadWeatherCache ne pouvant plus lire
    // "" en 0, ce "" serait un cache mort — refetch à chaque cycle pour les
    // mosquées en gel. C'est ce test qui l'empêche.
    assert.equal(sanitizeWeatherForCache({ temp_C: 0 }).temp_C, "0", "0 °C ne doit pas degenerer en \"\"")
    assert.equal(sanitizeWeatherForCache({ temp_C: "0" }).temp_C, "0")
    assert.equal(sanitizeWeatherForCache({ temp_C: -40 }).temp_C, "-40")
    assert.equal(sanitizeWeatherForCache({ temp_C: "  7  " }).temp_C, "7", "espaces périphériques")
    assert.equal(sanitizeWeatherForCache({ temp_C: "12.0" }).temp_C, "12", "normalisé via Number()")
    // Non-numérique : on n'écrit PAS un "0" (le cache mentirait), on n'écrit
    // pas non plus "null"/"true"/"[object Object]" — la sentinelle "" suffit.
    for (const t of [null, true, false, [], {}, "abc", "", "0x1A", "1e2", "1".repeat(17)]) {
        assert.equal(sanitizeWeatherForCache({ temp_C: t }).temp_C, "",
            "temp_C " + JSON.stringify(t) + " ne doit pas etre ecrit tel quel")
    }
    // Une longueur hors borne ne doit pas non plus etre tronquee en un
    // nombre partiel : on ecrit "" plutot qu'un prefixe trompeur.
    assert.equal(sanitizeWeatherForCache({ temp_C: "1".repeat(40) }).temp_C, "")
})

test("buildWeatherApiUrl uses mawaqit per-mosque endpoint", () => {
    const uuid = "c22619a7-374d-4392-a6bd-a772bd8ea7ce"
    assert.equal(
        buildWeatherApiUrl(uuid),
        "https://mawaqit.net/api/2.0/mosque/" + uuid + "/weather"
    )
    assert.equal(buildWeatherApiUrl(""), "")
    assert.equal(buildWeatherApiUrl(null), "")
})

// Le test ci-dessus ne couvrait que « vide ». Or sans CONF_UUID_RE,
// buildWeatherApiUrl("..") produisait /api/2.0/mosque/../weather — réduit à
// /api/2.0/weather par tout normaliseur d'URL, et ../../etc/passwd sort du
// préfixe attendu. La garde mérite son propre test.
test("buildWeatherApiUrl refuse tout identifiant qui n'est pas une UUID", () => {
    assert.equal(buildWeatherApiUrl(".."), "")
    assert.equal(buildWeatherApiUrl("../../etc/passwd"), "")
    assert.equal(buildWeatherApiUrl("/api/2.0/mosque"), "")
    assert.equal(buildWeatherApiUrl("c22619a7374d4392a6bda772bd8ea7ce"), "", "sans tirets")
    assert.equal(buildWeatherApiUrl("c22619a7 374d 4392 a6bd a772bd8ea7ce"), "", "avec espaces")
    assert.equal(buildWeatherApiUrl("c22619a7-374d-4392-a6bd-a772bd8ea7c"), "", "tronquée")
    assert.equal(buildWeatherApiUrl("c22619a7-374d-4392-a6bd-a772bd8ea7ce/../x"), "")
    // String() : un objet à toString() est accepté s'il produit une UUID —
    // le contrat reste « une UUID », pas « une string ».
    assert.equal(buildWeatherApiUrl({ toString: () => "c22619a7-374d-4392-a6bd-a772bd8ea7ce" }),
        "https://mawaqit.net/api/2.0/mosque/c22619a7-374d-4392-a6bd-a772bd8ea7ce/weather")
    // CONF_UUID_RE est insensible à la casse et l'UUID fournie est conservée
    // telle quelle dans l'URL (encodeURIComponent ne touche pas [0-9a-f-]).
    assert.equal(buildWeatherApiUrl("C22619A7-374D-4392-A6BD-A772BD8EA7CE"),
        "https://mawaqit.net/api/2.0/mosque/C22619A7-374D-4392-A6BD-A772BD8EA7CE/weather")
})

test("extractMosqueUuid from data-remote", () => {
    const html = '<div id="weather" data-remote="/api/2.0/mosque/c22619a7-374d-4392-a6bd-a772bd8ea7ce/weather" class="hot">'
    assert.equal(extractMosqueUuid(html), "c22619a7-374d-4392-a6bd-a772bd8ea7ce")
    assert.equal(extractMosqueUuid("no uuid here"), "")
    assert.equal(extractMosqueUuid(""), "")
    assert.equal(extractMosqueUuid(null), "")
})

test("extractConfData injects mosqueUuid", () => {
    const html = `
        <script>let confData = {"name":"X","times":["04:00","05:30","12:30","15:45","18:20","19:50"]};</script>
        <div id="weather" data-remote="/api/2.0/mosque/abcd1234-5678-90ab-cdef-1234567890ab/weather"></div>
    `
    const conf = extractConfData(html)
    assert.equal(conf.mosqueUuid, "abcd1234-5678-90ab-cdef-1234567890ab")
    assert.equal(conf.name, "X")
})

test("parseMawaqitWeather : normalisation et température non numérique refusée", () => {
    assert.equal(JSON.stringify(parseMawaqitWeather(null)), "null")
    assert.equal(JSON.stringify(parseMawaqitWeather({})), "null")
    const data = { temperature: 23, unit: "C", feeling: "hot", icon: "cloudy" }
    const out = parseMawaqitWeather(data)
    assert.equal(out.temp_C, "23")
    assert.equal(out.icon, "cloudy")
    assert.equal(out.weatherDesc[0].value, "hot")
    // Bad temperature
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: "x" })), "null")
    // Même piège de coercition que sur le cache, mais sur le chemin RÉSEAU :
    // Number(null) = 0, Number(true) = 1, Number([]) = 0. Un `temperature:
    // null` renvoyé par l'API s'affichait « 0 °C » — faux, et indiscernable
    // d'une vraie température. Sémantique partagée avec le cache
    // (coerceTemperature) : nombre fini, ou chaîne numérique bornée.
    for (const t of [null, true, false, [], {}, "", "  ", "abc", "0x1A", "1e2", "+7", "1.", ".5"]) {
        assert.equal(parseMawaqitWeather({ temperature: t }), null,
            "temperature " + JSON.stringify(t) + " doit etre refuse, pas rendu en 0/1")
    }
    assert.equal(parseMawaqitWeather({ temperature: "1".repeat(17) }), null, "17 chiffres")
    assert.equal(parseMawaqitWeather({ temperature: "1".repeat(4000) }), null, "4000 chiffres")
    // Le 0 et le décimal négatifs sont de vraies températures.
    assert.equal(parseMawaqitWeather({ temperature: 0 }).temp_C, "0", "0 °C est une température")
    assert.equal(parseMawaqitWeather({ temperature: -12.5 }).temp_C, "-12.5")
    assert.equal(parseMawaqitWeather({ temperature: " 20 " }).temp_C, "20", "espaces périphériques")
    assert.equal(parseMawaqitWeather({ temperature: "20.0" }).temp_C, "20", "normalisé via Number()")
})

// Le test ci-dessus ne couvrait que unit: "C" (chemin positif). Or le champ
// retourné s'appelle temp_C : afficher 68 « °C » pour du Fahrenheit est un
// mensonge de 36 degrés, affiché tel quel par FullView.
// (La coercition de `temperature` — Number(null)=0, Number(true)=1, Number([])=0
// — est couverte par le cas précédent, qui refuse ces formes.)
test("parseMawaqitWeather refuse une unité non Celsius", () => {
    assert.equal(parseMawaqitWeather({ temperature: 68, unit: "F" }), null, "Fahrenheit")
    assert.equal(parseMawaqitWeather({ temperature: 20, unit: "Kelvin" }), null)
    assert.equal(parseMawaqitWeather({ temperature: 20, unit: "°C" }), null, "degré suivi de C")
    assert.equal(parseMawaqitWeather({ temperature: 20, unit: 20 }), null, "unité numérique")
    assert.equal(parseMawaqitWeather({ temperature: 20, unit: "" }), null, "chaîne vide")
    // En revanche : casse indifférente, et unité ABSENTE tolérée (l'API en
    // publie une sur les endpoints qui donnent des °C).
    assert.equal(parseMawaqitWeather({ temperature: 20, unit: "c" }).temp_C, "20")
    assert.equal(parseMawaqitWeather({ temperature: 20 }).temp_C, "20")
    assert.equal(parseMawaqitWeather({ temperature: 20, unit: undefined }).temp_C, "20")
    // L'unité est refusée APRÈS la validation de la température : un payload
    // sans température numérique reste null quelle que soit son unité.
    assert.equal(parseMawaqitWeather({ temperature: "x", unit: "F" }), null)
})

// M2 : la branche NOMBRE de coerceTemperature n'avait AUCUNE borne de
// plausibilité — 1e21 produisait String() = "1e+21", affiché « 1e+21°C » par
// FullView (via PrayerFetcher), alors que la MÊME valeur en chaîne était
// refusée par TEMP_NUMERIC_RE (pas d'exposant). Le refus était donc une
// question de TYPE, pas de vraisemblance. Bornes désormais partagées par les
// deux branches : |t| ≤ MAX_TEMP_ABS (100 °C — au-delà des records terrestres
// ±90, en deçà de toute valeur d'exposant).
test("coerceTemperature borne aussi la branche nombre (M2)", () => {
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: 1e21 })), "null", "exposant positif")
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: -1e21 })), "null", "exposant négatif")
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: 1e5 })), "null", "100 000 °C")
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: 999999 })), "null", "nombre hors bornes")
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: "999999" })), "null", "chaîne hors bornes")
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: 100.1 })), "null", "juste au-dessus")
    assert.equal(JSON.stringify(parseMawaqitWeather({ temperature: "-100.1" })), "null", "chaîne juste en dessous")
    // Les bornes ne touchent AUCUNE température réelle, même extrême.
    assert.equal(parseMawaqitWeather({ temperature: 100 }).temp_C, "100")
    assert.equal(parseMawaqitWeather({ temperature: -100 }).temp_C, "-100")
    assert.equal(parseMawaqitWeather({ temperature: -89.2 }).temp_C, "-89.2", "record Vostok")
    assert.equal(parseMawaqitWeather({ temperature: 56.7 }).temp_C, "56.7", "record Death Valley")
})

// Même piège de coercition que sur le cache, mais sur le chemin RÉSEAU :
// === T-4 : la table MAWAQIT_ICON_MAP (17 entrées) n'avait AUCUNE couverture.
// Les deux `check("mapMawaqitWeatherIcon")` qui occupaient cette place étaient
// identiques octet pour octet, et leurs trois entrées ("clear-day", "rainy",
// "unknown") sont toutes ABSENTES de la table : elles retombaient sur
// mapWeatherDescToIcon par correspondance partielle ("clear" ⊂ "clear-day",
// "rain" ⊂ "rainy"). La mutation `if (MAWAQIT_ICON_MAP[key])` → `if (false)`
// survivait donc intacte.
//
// Attentes écrites à la main depuis la table, clé par clé : la liste ci-dessous
// est l'UNIQUE description du contrat. Une clé supprimée de logic.js ne trouve
// plus aucun motif dans WEATHER_DESC_PATTERNS et retombe sur le défaut
// "weather-few-clouds" — l'écart est donc visible, la suite ne peut pas
// « s'adapter » à une table amputée.
const ICON_MAP_CONTRACT = [
    ["sunny", "weather-clear"],
    ["clear", "weather-clear"],
    ["night-clear", "weather-clear-night"],
    ["partly-cloudy", "weather-few-clouds"],
    ["few-clouds", "weather-few-clouds"],
    ["cloudy", "weather-clouds"],
    ["overcast", "weather-overcast"],
    ["rain", "weather-showers"],
    ["showers", "weather-showers"],
    ["drizzle", "weather-showers"],
    ["snow", "weather-snow"],
    ["thunder", "weather-storm"],
    ["thunderstorm", "weather-storm"],
    ["storm", "weather-storm"],
    ["fog", "weather-fog"],
    ["mist", "weather-fog"],
    ["hail", "weather-storm"],
]

test("MAWAQIT_ICON_MAP mappe ses 17 jetons mawaqit", () => {
    for (const [token, expected] of ICON_MAP_CONTRACT) {
        assert.equal(mapMawaqitWeatherIcon(token), expected, "jeton " + token)
    }
})

test("mapMawaqitWeatherIcon normalise casse et espaces autour du jeton", () => {
    // Le contenu distant contrôle `icon` sans garantie de casse : l'API
    // mawaqit a déjà renvoyé "Sunny" et " NIGHT-CLEAR " en pratique.
    assert.equal(mapMawaqitWeatherIcon("Sunny"), "weather-clear")
    assert.equal(mapMawaqitWeatherIcon("  SUNNY  "), "weather-clear")
    assert.equal(mapMawaqitWeatherIcon(" night-clear "), "weather-clear-night")
    assert.equal(mapMawaqitWeatherIcon("ThunderStorm"), "weather-storm")
})

// L-2 : `icon` est du contenu DISTANT. Sans `Object.prototype.hasOwnProperty.call`,
// MAWAQIT_ICON_MAP["constructor"] résout la fonction Object() du prototype et la
// renvoie comme nom d'icône — un Function qui finit dans une property string
// QML. Ces noms doivent donc tous tomber sur le chemin mapWeatherDescToIcon,
// c'est-à-dire être refusés par la table.
test("mapMawaqitWeatherIcon refuse les cles du prototype (hasOwnProperty)", () => {
    for (const name of ["constructor", "__proto__", "toString", "hasOwnProperty", "valueOf", "prototype"]) {
        const got = mapMawaqitWeatherIcon(name)
        assert.equal(got, "weather-few-clouds", "clé de prototype " + name + " doit être refusée")
        assert.equal(typeof got, "string", "une Function ne doit jamais sortir du mapping")
    }
})

test("mapMawaqitWeatherIcon retombe sur mapWeatherDescToIcon hors table", () => {
    // Ces trois jetons sont hors table (T-4) mais enthalten des sous-chaînes
    // que mapWeatherDescToIcon sait lire : c'est le repli VOULU.
    assert.equal(mapMawaqitWeatherIcon("clear-day"), "weather-clear")
    assert.equal(mapMawaqitWeatherIcon("rainy"), "weather-showers")
    // Rien ne correspond → défaut documenté.
    assert.equal(mapMawaqitWeatherIcon("unknown"), "weather-few-clouds")
    assert.equal(mapMawaqitWeatherIcon(undefined), "weather-few-clouds")
    assert.equal(mapMawaqitWeatherIcon(null), "weather-few-clouds")
    assert.equal(mapMawaqitWeatherIcon(42), "weather-few-clouds")
    assert.equal(mapMawaqitWeatherIcon({}), "weather-few-clouds")
})

test("mapWeatherDescToIcon", () => {
    assert.equal(mapWeatherDescToIcon("Sunny"), "weather-clear")
    assert.equal(mapWeatherDescToIcon("Partly cloudy"), "weather-few-clouds")
    assert.equal(mapWeatherDescToIcon("Heavy rain"), "weather-showers")
    assert.equal(mapWeatherDescToIcon("Thunderstorm"), "weather-storm")
    assert.equal(mapWeatherDescToIcon(""), "weather-few-clouds")
})

// m-17 : WEATHER_DESC_PATTERNS n'avait pas d'alternative « shower » alors que
// MAWAQIT_ICON_MAP en a une. Les deux tables se contredisaient sur le même
// jeton (« night showers » → défaut, « showers » → weather-showers).
test("mapWeatherDescToIcon accepte showers comme MAWAQIT_ICON_MAP", () => {
    assert.equal(mapWeatherDescToIcon("night showers"), "weather-showers")
    assert.equal(mapMawaqitWeatherIcon("showers"), mapWeatherDescToIcon("showers"))
})

test("extractJsonObjectAt early-exits on </script>", () => {
    const html = '<script>let confData = {"name":"X"}</script>more stuff'
    const obj = extractJsonObjectAt(html, html.indexOf("{"))
    assert.equal(obj, '{"name":"X"}')
})

// === T-33 : les accolades et guillemets À L'INTÉRIEUR d'une chaîne JSON.
// L'extracteur est un compteur de profondeur piloté par `inString` : sans
// cette machine à états, une accolade ou une échappement dans une valeur
// closerait l'objet au mauvais endroit. Chaque cas ci-dessous doit faire un
// aller-retour EXACT (chaîne octet pour octet), pas seulement « un objet a été
// trouvé » : une découpe trop courte passerait un assert non vide.
const IN_STRING_FIXTURES = [
    ['accolades vides dans une valeur', '{"a":"{}","b":1}'],
    ['objet imbriqué sérialisé dans une valeur', '{"a":"{\\"b\\":1}","c":2}'],
    ['guillemet échappé dans une valeur', '{"a":"x\\"y","b":2}'],
    ['backslash échappé en fin de chaîne', '{"a":"x\\\\","b":2}'],
    ['accolade fermante dans une valeur', '{"a":"}","b":2}'],
    ['m-8 : </script> LÉGITIME dans une valeur', '{"a":"</script>","b":2}'],
    ['deux chaînes collées sans séparateur', '{"a":"\\"","b":"\\""}'],
]

test("extractJsonObjectAt : braces et guillemets internes aux chaînes JSON", () => {
    for (const [label, body] of IN_STRING_FIXTURES) {
        const html = "let confData = " + body + "</script>ignored"
        const obj = extractJsonObjectAt(html, html.indexOf("{"))
        assert.equal(obj, body, label)
    }
})

test("extractJsonObjectAt : une chaîne non fermée rend null (pas de découpe)", () => {
    // Contre-épreuve de l'état « inString » : sans guillemet fermant, la
    // profondeur ne redescend jamais et l'appel doit échouer, PAS renvoyer un
    // préfixe tronqué.
    assert.equal(extractJsonObjectAt('let confData = {"a":"jamais fermé', 14), null)
    assert.equal(extractJsonObjectAt('let confData = {"a":"x\\', 14), null)
    // Un </script> AVANT toute accolade : rien n'est ouvert, donc rien à rendre.
    assert.equal(extractJsonObjectAt('let confData = </script>{"a":1}', 14), null)
})

// m-8 (côté extractConfData) : la sortie anticipée </script> est placée APRÈS
// la branche `inString`. Ce test est la régression fonctionnelle complète : le
// nom de mosquée peut contenir ce texte (il vient du HTML distant) et un parse
// avorté faisait perdre la mosquée entière.
test("extractConfData lit un confData contenant </script> dans une valeur", () => {
    const html = '<script>let confData = {"name":"A</script>B","times":["04:00","05:30","12:30","15:45","18:20","19:50"]};</script>'
    const conf = extractConfData(html)
    assert.notEqual(conf, null, "le parse ne doit pas avorter sur un </script> en valeur")
    assert.equal(conf.name, "A</script>B")
    assert.equal(conf.times.length, 6)
})

// Les trois marqueurs de logic.js. Seule la variante `let` avait une fixture ;
// `var` et `const` sont des marqueurs réels du code (logic.js:672) et une
// régression de la liste (ou un site distant qui passe à `const confData`)
// faisait tomber extractConfData à null sans qu'aucun test ne le voie.
const CONF_DATA_MARKERS = [
    ["let confData =", "Marqueur let"],
    ["var confData =", "Marqueur var"],
    ["const confData =", "Marqueur const"],
]

test("extractConfData accepte les trois marqueurs de déclaration", () => {
    for (const [marker, label] of CONF_DATA_MARKERS) {
        const html = "<script>" + marker
            + ' {"name":"Mosque","times":["04:00","05:30","12:30","15:45","18:20","19:50"]}</script>'
        const conf = extractConfData(html)
        assert.notEqual(conf, null, label + " doit être reconnu")
        assert.equal(conf.name, "Mosque", label)
        assert.equal(conf.times.length, 6, label)
    }
})

test("extractConfData accepte confData= collé et sans mot-clé (TST-05)", () => {
    // L'ancien test exigeait l'espacement exact « confData = » — il
    // entérinait la fragilité de l'indexOf littéral (une page minifiée
    // « let confData={…} » était illisible). Contrat désormais : regex à
    // bornes de mot, séparateur flexible (voir tests TST-05 plus bas).
    const glued = '<script>confData={"name":"X","times":["04:00","05:30","12:30","15:45","18:20","19:50"]}</script>'
    const conf = extractConfData(glued)
    assert.notEqual(conf, null)
    assert.equal(conf.name, "X")
})

test("tryReadWeatherCache prefers cachedWeatherUuid over legacy", () => {
    const uuid = "102c2ea0-2f65-4f71-adba-d562a487c021"
    const settings = {
        cachedWeatherData: JSON.stringify({ temp_C: "22", weatherDesc: [], icon: "sunny" }),
        cachedWeatherDataTs: Math.floor(Date.now() / 1000),
        cachedWeatherDataVersion: 2,
        cachedWeatherUuid: uuid,
        cachedWeatherCity: "different-uuid",
    }
    // I-3 : l'API prend un getter pending-aware — closure sur l'objet simple.
    const read = (k, fb) => (k in settings ? settings[k] : fb)
    const result = tryReadWeatherCache(read, uuid, 2, 45 * 60 * 1000)
    assert.equal(result.fresh, true)
    assert.equal(result.data.temp_C, "22")
})

test("tryReadWeatherCache falls back to legacy cachedWeatherCity", () => {
    const uuid = "102c2ea0-2f65-4f71-adba-d562a487c021"
    const settings = {
        cachedWeatherData: JSON.stringify({ temp_C: "22" }),
        cachedWeatherDataTs: Math.floor(Date.now() / 1000),
        cachedWeatherDataVersion: 2,
        cachedWeatherCity: uuid,
    }
    const read = (k, fb) => (k in settings ? settings[k] : fb)
    const result = tryReadWeatherCache(read, uuid, 2, 45 * 60 * 1000)
    assert.equal(result.fresh, true)
    assert.equal(result.data.temp_C, "22")
})

test("tryReadWeatherCache rejects when key mismatches", () => {
    const settings = {
        cachedWeatherData: JSON.stringify({ temp_C: "22" }),
        cachedWeatherDataTs: Math.floor(Date.now() / 1000),
        cachedWeatherDataVersion: 2,
        cachedWeatherUuid: "uuid-a",
    }
    const read = (k, fb) => (k in settings ? settings[k] : fb)
    const result = tryReadWeatherCache(read, "uuid-b", 2, 45 * 60 * 1000)
    assert.equal(result, null)
})

// --- Horloge injectée (5e argument, F-15) ---
// Les trois tests ci-dessus passent 4 arguments et lisent donc Date.now()
// dans la fonction : ils ne peuvent couvrir aucun instant particulier. Ici
// l'horloge est fixée à WNOW, très loin de l'heure réelle — si
// nowSecOverride est ignoré, TOUS les cas ci-dessous basculent.
const WNOW = 2000000000
const WKEY = "102c2ea0-2f65-4f71-adba-d562a487c021"
function wread(tsSec, ttlMs, raw) {
    const settings = {
        cachedWeatherData: raw === undefined
            ? JSON.stringify({ temp_C: "22", weatherDesc: [], icon: "sunny" })
            : raw,
        cachedWeatherDataTs: tsSec,
        cachedWeatherDataVersion: 2,
        cachedWeatherUuid: WKEY
    }
    return (k, fb) => (k in settings ? settings[k] : fb)
}
function wcache(tsSec, ttlMs, raw) {
    return tryReadWeatherCache(wread(tsSec, ttlMs, raw), WKEY, 2, ttlMs, WNOW)
}

test("tryReadWeatherCache : c'est nowSecOverride qui décide de fresh", () => {
    const TTL = 45 * 60 * 1000
    // (a) maintenant exact → frais. Tue : nowSecOverride ignoré.
    assert.equal(wcache(WNOW, TTL).fresh, true, "tsSec == now")
    // (b) +1 jour de dérive NTP → PAS frais. Tue : réintroduction de
    // Math.max(0, nowSec - tsSec) (m-9) — l'âge deviendrait 0 et une météo
    // d'il y a un mois resterait affichée INDÉFINIMENT.
    assert.equal(wcache(WNOW + 86400, TTL).fresh, false, "tsSec dans le futur")
    // (c) tolérance de 60 s de dérive : -30 s passe, -120 s non.
    assert.equal(wcache(WNOW + 30, TTL).fresh, true, "dérive de +30 s tolérée")
    assert.equal(wcache(WNOW + 120, TTL).fresh, false, "dérive de +120 s refusée")
    // (d) frontière du TTL : pile au TTL → frais, une seconde de plus → non.
    assert.equal(wcache(WNOW - 60, 60000).fresh, true, "âge == TTL")
    assert.equal(wcache(WNOW - 61, 60000).fresh, false, "âge > TTL")
    // (e) fresh === false ne veut PAS dire « absent » : la donnée est
    // renvoyée pour l'affichage, seule sa fraîcheur est signalée à l'appelant.
    const r = wcache(WNOW + 86400, TTL)
    assert.notEqual(r, null, "un cache périmé reste lisible")
    assert.equal(r.fresh, false)
    assert.equal(r.data.temp_C, "22")
})

// --- Payload de cache : un JSON brut venu de KConfig ---
// (édité à la main, restauré d'un autre build, écrit par une version
// antérieure) qui alimente FullView.temperature. Ces formes ne doivent
// JAMAIS sortir de tryReadWeatherCache.
test("tryReadWeatherCache : payload malformé → null, jamais propagé", () => {
    const TTL = 45 * 60 * 1000
    // temp_C non numérique : Number("abc") = NaN, Number({}) = NaN.
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"abc"}'), null, "temp_C non numérique")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":{}}'), null, "temp_C objet")
    assert.equal(wcache(WNOW, TTL, "{}"), null, "champ absent")
    // Number(null) = 0, Number(true) = 1, Number(false) = 0, Number([]) = 0,
    // Number("") = 0, Number("  ") = 0. Ces SIX payloads passaient le seul
    // contrôle Number.isFinite et affichaient « 0 °C » / « 1 °C » : une
    // valeur fausse rendue à l'écran par PrayerFetcher.qml
    // (backend.temperature = (current.temp_C||"") + "°C").
    // La sémantique est désormais : nombre fini, ou chaîne numérique bornée.
    // Tout le reste est REFUSÉ — refuser vaut mieux qu'afficher un faux 0.
    const fauxZero = [
        ["null", '{"temp_C":null}'],
        ["true", '{"temp_C":true}'],
        ["false", '{"temp_C":false}'],
        ["[]", '{"temp_C":[]}'],
        ["chaîne vide", '{"temp_C":""}'],
        ["blancs seuls", '{"temp_C":"   "}'],
    ]
    for (const [label, raw] of fauxZero) {
        assert.equal(wcache(WNOW, TTL, raw), null, "temp_C " + label + " doit être refusé, pas rendu à 0/1")
    }
    // Le type est contrôlé AVANT la coercition : neutraliser le typeof
    // (retomber sur un Number(x) nu) fait renaître les 6 lignes ci-dessus.
    // Formes non décimales, que Number() sait pourtant lire :
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"0x1A"}'), null, "hexadécimal")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"1e2"}'), null, "notation exponentielle")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"Infinity"}'), null, "Infinity littéral")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"NaN"}'), null, "NaN littéral")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"+7"}'), null, "signe +")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"1."}'), null, "point final")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":".5"}'), null, "point initial")
    // Longueur bornée : 10 000 chiffres est un nombre que Number() parse,
    // et un Label qui ne peut pas l'afficher. Au-delà de 16 → refus.
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"' + "1".repeat(17) + '"}'), null, "17 chiffres")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"' + "1".repeat(10000) + '"}'), null, "10 000 chiffres")
    // M2 : la frontière « 16 chiffres passe encore » est MORTE avec la borne
    // de plausibilité (±100) partagée par les deux branches — son exemple
    // (1234567890123456 °C, forme longue) était un nombre absurde accepté
    // uniquement parce que la branche nombre n'avait aucune borne et que le
    // test ne mesurait que la LONGUEUR. Même refus pour un nombre JSON en
    // exposant, jumeau de la chaîne "1e2" déjà refusée ci-dessus.
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"1234567890123456"}'), null, "16 chiffres hors bornes")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":1e21}'), null, "exposant JSON")
    // ...et les vraies températures, même record, passent toujours.
    assert.equal(wcache(WNOW, TTL, '{"temp_C":-89.2}').data.temp_C, "-89.2", "record Vostok accepté")
    // Le 0 LÉGITIME reste accepté : c'est un vrai 0 °C, pas une absence.
    assert.equal(wcache(WNOW, TTL, '{"temp_C":0}').data.temp_C, "0", "0 °C est une température")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"0"}').data.temp_C, "0")
    // Bornes du contrat : négatif, décimal, espaces périphériques, et
    // normalisation numérique hereditaire (Number() puis String()).
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"-12.5"}').data.temp_C, "-12.5", "décimal négatif")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":-40}').data.temp_C, "-40")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":" 22 "}').data.temp_C, "22", "espaces périphériques")
    assert.equal(wcache(WNOW, TTL, '{"temp_C":"12.0"}').data.temp_C, "12", "normalisé via Number()")
    // Un tableau est un « object » pour typeof : il était refusé par une
    // garde Array.isArray EXPLICITE, aujourd'hui SUPPRIMÉE car redondante.
    // JSON.parse ne fabrique que des index, donc un tableau ne porte jamais
    // la propriété temp_C -> Number(undefined) = NaN -> refus par la
    // validation numérique. Mesuré après suppression : "[]", "[12]",
    // "[null]", '["temp_C"]' et '[["temp_C","1"]]' ressortent tous null.
    // Les deux gardes se recouvraient donc exactement ; ne conserver que la
    // validation numérique. (Ce ne serait PAS la suppression SIMULTANÉE des
    // deux qui les ferait mourir : le payload "[]" ressortirait alors avec
    // temp_C "NaN" — mesuré.)
    assert.equal(wcache(WNOW, TTL, "[]"), null, "tableau vide")
    assert.equal(wcache(WNOW, TTL, "[12]"), null, "tableau à un élément")
    assert.equal(wcache(WNOW, TTL, '["temp_C"]'), null, "tableau dont un élément nomme temp_C")
    assert.equal(wcache(WNOW, TTL, '[["temp_C","1"]]'), null, "tableau imbriqué")
    // JSON invalide et payload vide : null partout, jamais d'exception.
    assert.equal(wcache(WNOW, TTL, "{pas du json"), null, "JSON malformé")
    assert.equal(wcache(WNOW, TTL, "null"), null, "littéral null")
    assert.equal(wcache(WNOW, TTL, ""), null, "chaîne vide")
    assert.equal(wcache(WNOW, TTL, "   "), null, "blancs seuls")
    // Une clé d'API qui ne correspond pas est refusée AVANT le parse.
    assert.equal(tryReadWeatherCache(wread(WNOW, TTL, '{"temp_C":"22"}'), "autre-cle", 2, TTL, WNOW), null)
    // Aller-retour ÉCRITURE -> LECTURE. Les deux côtés doivent partager la
    // même sémantique, sinon une température se perd (ou se dégrade en 0)
    // entre le moment où on la persiste et celui où on l'affiche.
    // Placé ici, après WNOW/WKEY : la constante d'horloge doit exister.
    for (const t of [0, -40, 7, "12.0", "0", "  7  "]) {
        const written = sanitizeWeatherForCache({ temp_C: t }).temp_C
        const back = wcache(WNOW, TTL, JSON.stringify({ temp_C: written }))
        assert.notEqual(back, null, "aller-retour perdu pour temp_C " + JSON.stringify(t)
            + " (écrit " + JSON.stringify(written) + ")")
    }
})

test("tryReadWeatherCache : weatherDesc et icon sont filtrés, bornés, copiés", () => {
    const TTL = 45 * 60 * 1000
    // weatherDesc non-tableau → tableau VIDÉ (jamais la valeur distante),
    // icon non-chaîne → chaîne vide. Le DTO reste valide, ce sont les
    // champs qui sont normalisés.
    const plat = wcache(WNOW, TTL, JSON.stringify({
        temp_C: "12", weatherDesc: "pas-un-tableau", icon: 42
    }))
    assert.notEqual(plat, null, "temp_C valide : la lecture doit aboutir")
    assert.equal(plat.data.weatherDesc.length, 0)
    assert.equal(plat.data.icon, "", "un icon non-chaîne ne doit pas être propagé")
    // Éléments filtrés : seuls les objets à value:string survivent, 4 au
    // plus, chaque value tronquée à 64 caractères, icon à 32.
    const filtre = wcache(WNOW, TTL, JSON.stringify({
        temp_C: "12",
        weatherDesc: [
            { value: "v".repeat(80) },
            { value: 42 },
            null,
            { value: "troisieme" },
            { value: "quatrieme" },
            { value: "cinquieme" }
        ],
        icon: "i".repeat(60)
    })).data
    assert.equal(filtre.weatherDesc.length, 2, "2 entrées valides, plafond de 4 respecté")
    assert.equal(filtre.weatherDesc[0].value.length, 64, "value tronquée à 64")
    assert.equal(filtre.weatherDesc[1].value, "troisieme")
    assert.equal(filtre.icon.length, 32, "icon tronqué à 32")
    assert.equal(filtre.temp_C, "12", "temp_C numérique rendu en chaîne")
    // temp_C numérique (et non chaîne) reste accepté, normalisé en chaîne.
    assert.equal(wcache(WNOW, TTL, '{"temp_C":12}').data.temp_C, "12")
})

test("capConfDataForCache accepts small payload", () => {
    const conf = { name: "Mosque", times: ["04:00", "05:30", "12:30", "15:45", "18:20", "19:50"] }
    const json = capConfDataForCache(conf)
    assert.equal(typeof json, "string")
    assert.ok(json.length > 0)
    assert.ok(json.length < MAX_CONF_DATA_BYTES)
})

test("capConfDataForCache rejects huge payload", () => {
    const conf = { name: "X", blob: "a".repeat(MAX_CONF_DATA_BYTES + 1000) }
    const result = capConfDataForCache(conf)
    assert.equal(result, null)
})

test("capConfDataForCache handles invalid input", () => {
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

test("GEO_LOCATION_URLS HTTPS-only, ipwho.is then ipapi.co", () => {
    assert.ok(Array.isArray(GEO_LOCATION_URLS))
    assert.ok(GEO_LOCATION_URLS.length >= 2)
    for (const u of GEO_LOCATION_URLS) {
        assert.ok(u.startsWith("https://"), "endpoint must be HTTPS: " + u)
    }
    assert.ok(GEO_LOCATION_URLS[0].startsWith("https://ipwho.is"), "primary should be ipwho.is")
    assert.ok(GEO_LOCATION_URLS.some(u => u.includes("ipapi.co")), "fallback ipapi.co missing")
    assert.ok(!GEO_LOCATION_URLS.some(u => u.includes("ip-api.com")), "legacy HTTP ip-api.com banned")
})

test("geoLocationUrls accessor returns HTTPS copies", () => {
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

test("parseGeoCity reads ipwho.is payload", () => {
    assert.equal(parseGeoCity(JSON.stringify({ success: true, city: "Lille" })), "Lille")
})

test("parseGeoCity reads ipapi.co payload", () => {
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lyon", latitude: 45 })), "Lyon")
})

test("parseGeoLocation extrait ville et coordonnées valides des deux APIs", () => {
    function check(json, city, latitude, longitude) {
        const loc = parseGeoLocation(JSON.stringify(json))
        assert.ok(loc, "localisation attendue")
        assert.equal(loc.city, city)
        assert.equal(loc.latitude, latitude)
        assert.equal(loc.longitude, longitude)
    }
    check({ success: true, city: "  Suresnes  ", latitude: 48.8754612, longitude: 2.2274346 },
        "Suresnes", 48.8754612, 2.2274346)
    check({ city: "Lyon", latitude: 45.76, longitude: 4.83 }, "Lyon", 45.76, 4.83)
    check({ success: true, city: "Lille" }, "Lille", null, null)
    check({ latitude: 48.8, longitude: 2.2 }, "", 48.8, 2.2)
    // Coordonnées hors bornes ou non numériques : la ville seule reste utilisable.
    check({ city: "Lyon", latitude: 200, longitude: 4.8 }, "Lyon", null, null)
    check({ city: "Lyon", latitude: "45.7", longitude: 4.8 }, "Lyon", null, null)
    assert.equal(parseGeoLocation("{not json"), null)
    assert.equal(parseGeoLocation(JSON.stringify({ success: false, city: "Lille" })), null)
    assert.equal(parseGeoLocation(JSON.stringify({})), null)
    assert.equal(parseGeoLocation(JSON.stringify({ city: "Lil\u202Exyz" })), null)
    assert.equal(parseGeoLocation(null), null)
})

test("parseGeoCity rejects junk", () => {
    assert.equal(parseGeoCity("{not json"), null)
    assert.equal(parseGeoCity(JSON.stringify({ success: false })), null)
    assert.equal(parseGeoCity(JSON.stringify({ city: "" })), null)
    assert.equal(parseGeoCity(JSON.stringify({ city: 42 })), null)
    assert.equal(parseGeoCity(JSON.stringify({ city: "  Lille  " })), "Lille")
    assert.equal(parseGeoCity(null), null)
})

// === TTL des annonces (F-04) ===
// announcementsCacheTtlMs() est la SOURCE DE VÉRITÉ du TTL : lue par
// PrayerFetcher.qml (identité de cache) ET par le gate d'hydratation de
// MawaqitBackend.qml. Aucune assertion ne la couvrait — une valeur fausse
// (24 h au lieu de 5 min) invaliderait les deux lecteurs en silence.
test("announcementsCacheTtlMs vaut 5 minutes", () => {
    assert.equal(typeof context.announcementsCacheTtlMs, "function")
    assert.equal(context.announcementsCacheTtlMs(), 5 * 60 * 1000)
    // La constante interne doit rester la source unique : un accesseur qui
    // recalculait autre chose divergerait de ANNOUNCEMENTS_CACHE_TTL_MS.
    assert.equal(getConst("ANNOUNCEMENTS_CACHE_TTL_MS"), 5 * 60 * 1000)
})

// parseGeoCity : les deux gardes ajoutées (format invisibles, borne de
// longueur) n'étaient couvertes par AUCUN test. Un endpoint géo hostile ou
// buggé renvoie 400 Ko de bidi-override : la ville partait alors dans
// searchField.text et n'était refusée qu'ensuite, par isSafeSearchInput,
// avec un message trompeur.
test("parseGeoCity rejette les caractères de format (U+202E, Cc, Cf)", () => {
    // U+202E etc. sont écrits en ÉCHAPPEMENT dans la fixture : un caractère
    // littéral serait invisible dans la source et dépendrait de l'encodage
    // du fichier — exactement le genre de fixture qu'on ne relit plus.
    // Ils sont placés AU MILIEU du nom : String.trim() avale U+FEFF (espace
    // blanche ECMAScript) en fin de chaîne, le fixture serait alors
    // indistinguishable d'un nom valide.
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lil\u202Exyz" })), null, "bidi override U+202E")
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lil\u00ADxyz" })), null, "soft hyphen U+00AD")
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lil\uFEFFxyz" })), null, "BOM U+FEFF")
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lil\u200Bxyz" })), null, "zero-width U+200B")
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lil\u0000xyz" })), null, "NUL U+0000")
    // Un caractère ordinaire en voisinage reste accepté : le refus porte sur
    // l'invisible, pas sur la ville.
    assert.equal(parseGeoCity(JSON.stringify({ city: "Lille-sur-Mer" })), "Lille-sur-Mer")
    // … et trim() reste bien actif sur les espaces ordinaires.
    assert.equal(parseGeoCity(JSON.stringify({ city: "  Lille  " })), "Lille")
})

test("parseGeoCity borne la ville à MAX_GEO_CITY_LENGTH code points", () => {
    assert.equal(MAX_GEO_CITY_LENGTH, 64)
    // Les DEUX côtés de la frontière : 64 accepté, 65 refusé.
    assert.equal(parseGeoCity(JSON.stringify({ city: "L".repeat(64) })), "L".repeat(64))
    assert.equal(parseGeoCity(JSON.stringify({ city: "L".repeat(65) })), null)
    // La borne est en CODE POINTS : 64 émojis font 128 unités UTF-16 et
    // passent. Compter en unités UTF-16 rejetterait à tort les scripts hors
    // BMP — même politique que isSafeSearchInput (F-17).
    const astral = String.fromCodePoint(0x1F3D9).repeat(64)
    assert.equal(parseGeoCity(JSON.stringify({ city: astral })), astral)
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

test("isRetryableHttpStatus classifies status codes", () => {
  assert.equal(extra.isRetryableHttpStatus(undefined), true)
  assert.equal(extra.isRetryableHttpStatus(0), true)          // network error -> retry
  assert.equal(extra.isRetryableHttpStatus(408), true)        // timeout retriable
  assert.equal(extra.isRetryableHttpStatus(429), true)        // rate-limit retriable
  assert.equal(extra.isRetryableHttpStatus(404), false)       // client error fatal
  assert.equal(extra.isRetryableHttpStatus(500), true)        // server error retriable
})

test("isValidTime rejects out-of-range and malformed", () => {
  assert.equal(extra.isValidTime("19:30"), true)
  assert.equal(extra.isValidTime("00:00"), true)
  assert.equal(extra.isValidTime("24:00"), false)
  assert.equal(extra.isValidTime("7:30"), true)   // heure courte tolérée par TIME_RE
  assert.equal(extra.isValidTime(""), false)
})

// Justification EXÉCUTABLE de la suppression du garde
// `if (parts.length !== 2) return false` de isValidTime : tant que TOUTE
// chaîne acceptée par TIME_RE se découpe en exactement 2 morceaux, ce garde
// est inatteignable. La mutation qui le rendrait nécessaire — le deux-points
// rendu facultatif — est tuée par la seconde moitié de ce test.
test("isValidTime : TIME_RE ancrée garantit exactement un deux-points", () => {
  const TIME_RE = getConst("TIME_RE")
  // Formats acceptés + quasi-acceptés : le corpus sert à prouver l'ancrage
  // (pas seulement la présence d'un deux-points).
  const corpus = [
    "00:00", "05:15", "7:30", "23:59", "99:99", "0530", "05-00", "05:0",
    "05:00:30", "05:00\n", "\n05:00", " 05:00", "05:00 ", "", ":", "::",
    "5:", "a:b", "05:", ":30", "1:2:3", "05:00;", "١٢:٣٠", "5:300"
  ]
  for (const s of corpus) {
    if (!TIME_RE.test(s)) continue
    assert.equal(s.split(":").length, 2,
      "TIME_RE accepte " + JSON.stringify(s) + " qui ne se découpe pas en 2")
  }
  // Un « HHMM » sans deux-points ne doit JAMAIS passer : c'est exactement la
  // classe de valeurs que le garde supprimé devait rattraper.
  for (const s of ["0530", "0500", "123", "1:2"]) {
    assert.equal(TIME_RE.test(s), false, "« " + s + " » sans deux-points ne doit pas matcher")
  }
  assert.equal(extra.isValidTime("0530"), false)
  // La plage 0-23 / 0-59 reste portée par isValidTime, pas par la regex :
  // "99:99" matche TIME_RE et n'est PAS un créneau.
  assert.equal(extra.isValidTime("23:59"), true)
  assert.equal(extra.isValidTime("24:00"), false)
  assert.equal(extra.isValidTime("12:60"), false)
  assert.equal(extra.isValidTime("99:99"), false)
})

// Ancrage CALENDRIER, jamais « + 24 h en millisecondes » : un jour civil peut
// durer 23 h, 23 h 30 (Lord Howe) ou 25 h la nuit d'une transition DST.
// L'ancien test ne passait pas de baseDate — donc il dépendait de l'instant
// système, et échouait dès que « maintenant » et « demain » encadraient une
// transition (mesuré : TZ=Pacific/Chatham, le 25/09/2026 — delta 82 800 000
// ms = 23 h au lieu de 24 h).
test("timeToDate ancre sur la base et avance d'un jour de calendrier", () => {
  const base = new Date(2026, 0, 15, 12, 0, 0, 0)   // 15 janvier 2026, midi
  const a = extra.timeToDate("05:15", false, base)  // 15 janv. 05:15
  const b = extra.timeToDate("05:15", true, base)   // 16 janv. 05:15
  assert.equal(a.getHours(), 5)
  assert.equal(a.getMinutes(), 15)
  assert.equal(a.getFullYear(), 2026)
  assert.equal(a.getMonth(), 0)
  assert.equal(a.getDate(), 15)
  assert.equal(b.getHours(), 5)
  assert.equal(b.getMinutes(), 15)
  assert.equal(b.getFullYear(), 2026)
  assert.equal(b.getMonth(), 0)
  assert.equal(b.getDate(), 16)
  // Franchissement de mois : setDate (et non « + 1 » sur un jour indexé).
  const finDeMois = new Date(2026, 0, 31, 23, 0, 0, 0)
  const c = extra.timeToDate("05:15", true, finDeMois)
  assert.equal(c.getMonth(), 1)
  assert.equal(c.getDate(), 1)
  assert.equal(c.getHours(), 5)
})

// F-15 : horloge explicite — timeToDate(hhmm, addDay, baseDate) ancre sur
// la base, computeNextPrayer passe TOUJOURS nowDate (reproduction review
// inversée : nowDate=2026-09-18 vs système → Fajr 2026-09-19, pas 2026-09-13).
test("F-15 timeToDate honore baseDate explicite", () => {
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

test("F-15 computeNextPrayer suit nowDate, pas la date système", () => {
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

test("F-15 computeNextPrayer midi suit nowDate", () => {
  const times = ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"]
  const nowDate = new Date(2026, 8, 18, 10, 0, 0, 0)
  const next = computeNextPrayer(times, nowDate)
  assert.equal(next.index, 2)
  assert.equal(next.time, "13:00")
  assert.equal(next.date.getDate(), 18)
})

test("normalizeMawaqitUrl forces scheme, keeps existing", () => {
  assert.equal(extra.normalizeMawaqitUrl("mawaqit.net/fr/x"), "https://mawaqit.net/fr/x")
  assert.equal(extra.normalizeMawaqitUrl("http://mawaqit.net/fr/x"), "http://mawaqit.net/fr/x")
  assert.equal(extra.normalizeMawaqitUrl("", "https://mawaqit.net/fr/default"), "https://mawaqit.net/fr/default")
})

test("buildSearchApiUrl encodes the query word", () => {
  assert.match(extra.buildSearchApiUrl("saint denis"),
    /^https:\/\/mawaqit\.net\/api\/2\.0\/mosque\/search\?word=saint%20denis$/)
})

test("buildMobilePageUrl builds slug mobile link with locale", () => {
  assert.equal(extra.buildMobilePageUrl("", "FR", "mosqueederueil"),
    "https://mawaqit.net/fr/m/mosqueederueil")
})

test("buildMobilePageUrl derive from parsed canonical URL (F-06)", () => {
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

// Les tests ci-dessus ne couvrent que des URL. La branche « slug explicite »
// valide pourtant lang ET slug avec les DEUX regex du module : sans elles on
// émettait « /fra/m/abc » ou « a%20b », que notre propre parseur rejette —
// et le test de réutilisation fbUrl === annUrl cassait en silence.
test("buildMobilePageUrl refuse une locale ou un slug hors contrat", () => {
  // Signature : (rawUrl, locale, slug).
  assert.equal(extra.buildMobilePageUrl("", "fra", "mosque"), "", "locale de 3 lettres")
  assert.equal(extra.buildMobilePageUrl("", "f", "mosque"), "", "locale d'1 lettre")
  assert.equal(extra.buildMobilePageUrl("", "fr-FR", "mosque"), "", "locale avec région")
  assert.equal(extra.buildMobilePageUrl("", "1r", "mosque"), "", "locale non alphabétique")
  assert.equal(extra.buildMobilePageUrl("", "fr", "a b"), "", "espace dans le slug")
  assert.equal(extra.buildMobilePageUrl("", "fr", "a/b"), "", "chemin injecté")
  assert.equal(extra.buildMobilePageUrl("", "fr", "../x"), "", "traversal de chemin")
  assert.equal(extra.buildMobilePageUrl("", "fr", ""), "", "slug vide → branche URL, rawUrl vide")
  // Frontière de longueur : MAX_SLUG_LENGTH = 128 (128 acceptée, 129 refusée).
  assert.equal(MAX_SLUG_LENGTH, 128)
  assert.equal(extra.buildMobilePageUrl("", "fr", "s".repeat(128)),
    "https://mawaqit.net/fr/m/" + "s".repeat(128))
  assert.equal(extra.buildMobilePageUrl("", "fr", "s".repeat(129)), "")
  // La locale est normalisée en minuscules AVANT le test de la regex.
  assert.equal(extra.buildMobilePageUrl("", "FR", "mosque"),
    "https://mawaqit.net/fr/m/mosque")
  // locale absente → défaut "fr" (et non une URL cassée).
  assert.equal(extra.buildMobilePageUrl("", undefined, "mosque"),
    "https://mawaqit.net/fr/m/mosque")
  assert.equal(extra.buildMobilePageUrl("", "  AR  ", "mosque"),
    "https://mawaqit.net/ar/m/mosque")
})

// === F-09/F-16: validation stricte du DTO conf avant application ===
const normalizeConfPayload = context.normalizeConfPayload
const MAX_CONF_TEXT_LENGTH = getConst("MAX_CONF_TEXT_LENGTH")
const OK_TIMES_6 = ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"]

test("normalizeConfPayload existe et borne texte à 160", () => {
    assert.equal(typeof normalizeConfPayload, "function")
    assert.equal(MAX_CONF_TEXT_LENGTH, 160)
})

test("normalizeConfPayload rejette 6 horaires invalides (F-09)", () => {
    const bad = { name: "M", times: ["xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy"] }
    assert.equal(normalizeConfPayload(bad, ""), null)
})

test("normalizeConfPayload accepte 5 slots + shuruq valide et le propage (F-09)", () => {
    const p = normalizeConfPayload({
        name: "M", times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "06:30"
    }, "")
    assert.notEqual(p, null)
    assert.deepEqual(Array.from(p.times), ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"])
    assert.equal(p.shuruq, "06:30")
})

test("normalizeConfPayload rejette 5 slots sans shuruq valide (F-09)", () => {
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00", "21:00"] }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "6:99" }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "chourouk" }, ""), null)
})

// Le test « 5 slots + shuruq valide » ci-dessus utilise 06:30, soit une
// valeur ENTRE Fajr (05:00) et Dhuhr (13:00) : il ne prouve rien de la
// branche d'ancrage. Un shuruq hors de cette fenêtre est une grille
// décalée d'un créneau (splice positionnel) : elle doit être refusée.
//
// NOTE sur la force de ces fixtures : ce test porte desormais sur la
// MONOTONIE, unique garde du contrat. Le garde d'ancrage explicite a ete
// supprime de normalizeConfPayload car il etait STRICTEMENT redondant :
// apres splice(1, 0, shuruq) la grille vaut [t0, shuruq, t1, ...], donc
// `shuruq < t0` EST l'inversion a l'index 1 et `shuruq > t1` EST l'inversion
// a l'index 2 — la monotonie rendait deja le meme null. Enumeration
// exhaustive de 10 077 696 triplets (t0, t1, shuruq) sur la grille
// d'horaires reelle : ZERO fixture que l'ancrage refuse et que la monotonie
// accepte. Aucune fixture ne pouvait distinguer les deux gardes ; c'est le
// critere de suppression, et il est satisfait.
// Ce que le test couvre, et qui meurt si on neutralise la monotonie
// (mutation mesuree) : le COMPORTEMENT « shuruq hors fenetre -> null », sur
// les DEUX chemins (5 slots via le splice, et 6 slots ou times[1] EST le
// shuruq). Chaque assertion ci-dessous est un cas distinct de ce refus.
test("normalizeConfPayload refuse un shuruq hors de la fenêtre Fajr→Dhuhr (F-16)", () => {
    const cinq = ["05:00", "13:00", "16:00", "19:00", "21:00"]
    // AVANT le Fajr : le soleil ne se lève pas avant l'aube.
    assert.equal(normalizeConfPayload({ times: cinq, shuruq: "04:30" }, ""), null, "shuruq avant le Fajr")
    assert.equal(normalizeConfPayload({ times: cinq, shuruq: "00:01" }, ""), null, "shuruq à minuit")
    // APRÈS le Dhuhr : le même décalage, dans l'autre sens.
    assert.equal(normalizeConfPayload({ times: cinq, shuruq: "14:00" }, ""), null, "shuruq après le Dhuhr")
    assert.equal(normalizeConfPayload({ times: cinq, shuruq: "23:59" }, ""), null, "shuruq en fin de journée")
    // Les deux bornes sont INCLUSES : l'encadrement est large, pas strict.
    const bas = normalizeConfPayload({ times: cinq, shuruq: "05:00" }, "")
    assert.notEqual(bas, null, "shuruq == Fajr accepté")
    assert.equal(bas.shuruq, "05:00")
    const haut = normalizeConfPayload({ times: cinq, shuruq: "13:00" }, "")
    assert.notEqual(haut, null, "shuruq == Dhuhr accepté")
    assert.equal(haut.shuruq, "13:00")
    // La branche est bien l'ancrage, pas une validation de name/city : un
    // payload complet mais hors fenêtre reste refusé.
    assert.equal(normalizeConfPayload({ name: "Grande Mosquee", city: "Lyon", times: cinq, shuruq: "02:00" }, ""), null)
    // Le refus vaut sur le chemin 6 slots aussi : là times[1] EST le shuruq
    // (convention API/HTML) et la propriété Fajr <= Shuruq <= Dhuhr découle
    // directement de la monotonie.
    assert.equal(normalizeConfPayload({ times: ["05:00", "23:00", "13:00", "16:00", "19:00", "21:00"] }, ""), null,
        "6 slots : shuruq après le Dhuhr refusé (par la monotonie)")
    assert.notEqual(normalizeConfPayload({ times: ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"] }, ""), null)
})

// computeNextPrayer parcourt les index 0→5 en supposant l'ordre croissant.
// Une grille désordonnée produit un compte à rebours faux SANS lever la
// moindre erreur : le contrôle de monotonie n'était couvert par aucun test.
test("normalizeConfPayload refuse toute grille non monotone (F-16)", () => {
    // 6 slots valides, UNE seule paire inversée par cas : chaque cas doit
    // être refusé par le seul contrôle de monotonie (vérifié par mutation
    // de CETTE ligne, pas par l'intention du test).
    const desordonnees = [
        ["05:00", "04:00", "12:00", "13:00", "19:00", "21:00"],
        ["05:00", "07:00", "06:00", "13:00", "19:00", "21:00"],
        ["05:00", "07:00", "12:00", "11:00", "19:00", "21:00"],
        ["05:00", "07:00", "12:00", "13:00", "12:30", "21:00"],
        ["05:00", "07:00", "12:00", "13:00", "19:00", "18:00"]
    ]
    for (const times of desordonnees) {
        assert.equal(normalizeConfPayload({ times: times }, ""), null,
            "grille non monotone acceptée : " + times.join(", "))
    }
    // L'ordre croissant passe : le refus porte bien sur l'inversion.
    assert.notEqual(normalizeConfPayload({ times: ["05:00", "07:00", "12:00", "13:00", "19:00", "21:00"] }, ""), null)
    // Deux horaires IDENTIQUES ne sont pas une inversion (grille plate).
    assert.notEqual(normalizeConfPayload({ times: ["05:00", "05:00", "12:00", "13:00", "19:00", "21:00"] }, ""), null)
    // Une seule MINUTE d'inversion suffit (12:59 < 13:00).
    assert.equal(normalizeConfPayload({ times: ["05:00", "07:00", "13:00", "12:59", "19:00", "21:00"] }, ""), null)
})

test("normalizeConfPayload rejette jumua/jumua2 invalides (F-09)", () => {
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, jumua: "99:99" }, ""), null)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, jumua: "pas une heure" }, ""), null)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, jumua2: "25:00" }, ""), null)
    const p = normalizeConfPayload({ times: OK_TIMES_6, jumua: "", jumua2: "" }, "")
    assert.notEqual(p, null)
    assert.equal(p.jumua, "")
    assert.equal(p.jumua2, "")
})

test("normalizeConfPayload rejette tableaux times malformés", () => {
    assert.equal(normalizeConfPayload({ times: [] }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "13:00", "16:00", "19:00"] }, ""), null)   // <5
    assert.equal(normalizeConfPayload({ times: ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00", "22:00"] }, ""), null) // >6
    assert.equal(normalizeConfPayload({ times: "nope" }, ""), null)
    assert.equal(normalizeConfPayload({ times: ["05:00", "06:30", "13:00", "16:00", 42, "21:00"] }, ""), null)
})

test("normalizeConfPayload rejette payloads non-objet", () => {
    assert.equal(normalizeConfPayload(null, ""), null)
    assert.equal(normalizeConfPayload(undefined, ""), null)
    assert.equal(normalizeConfPayload("string", ""), null)
    assert.equal(normalizeConfPayload(42, ""), null)
})

test("normalizeConfPayload borne name/city à 160 car. et défaut '' (F-16)", () => {
    const p = normalizeConfPayload({
        name: "N".repeat(MAX_CONF_TEXT_LENGTH + 200),
        city: 42,
        times: OK_TIMES_6
    }, "")
    assert.equal(p.name.length, MAX_CONF_TEXT_LENGTH)
    assert.equal(p.city, "")
})

test("normalizeConfPayload UUID strict + slug vs expectedSlug (F-16)", () => {
    const uuid = "102c2ea0-2f65-4f71-adba-d562a487c021"
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, uuid: uuid }, "").mosqueUuid, uuid)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, mosqueUuid: uuid }, "").mosqueUuid, uuid)
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, uuid: "not-a-uuid" }, "").mosqueUuid, "")
    // slug : vide → complété par la cible ; divergence → rejet
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6 }, "ma-mosquee").slug, "ma-mosquee")
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, slug: "ma-mosquee" }, "ma-mosquee").slug, "ma-mosquee")
    assert.equal(normalizeConfPayload({ times: OK_TIMES_6, slug: "autre" }, "ma-mosquee"), null)
})

test("normalizeConfPayload normalise announcements + shuruq des 6 slots (F-16)", () => {
    const p = normalizeConfPayload({
        times: OK_TIMES_6,
        announcements: [
            { id: 1, title: "ok", isDesktop: true },
            { title: "non mobile exclu", isMobile: false, isDesktop: true }
        ]
    }, "")
    assert.equal(p.shuruq, "06:30")   // 6 slots : times[1] EST le shuruq
    assert.equal(p.announcements.length, 1)
    assert.equal(p.announcements[0].title, "ok")
})

test("normalizeAnnouncements filtre sur isMobile (mobile-only conservé, desktop-only exclu)", () => {
    const items = normalizeAnnouncements([
        { id: 1, title: "mobile+desktop", isMobile: true, isDesktop: true },
        { id: 2, title: "mobile seul", isMobile: true, isDesktop: false },
        { id: 3, title: "desktop seul", isMobile: false, isDesktop: true },
        { id: 4, title: "sans drapeau", isDesktop: true }
    ])
    assert.equal(items.map(i => i.id).join("|"), "1|2|4")
})

test("extractConfFromSearchResponse renvoie null sur times invalides (F-09)", () => {
    const payload = JSON.stringify([{ slug: "t", name: "X", times: ["xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy"] }])
    assert.equal(extractConfFromSearchResponse(payload, "t"), null)
})

// === F-08 : normalizeAnnouncements — types, bornes, idempotence ===

// Le plafond GLOBAL de 256 KiB (const MAX_ANNOUNCEMENTS_JSON_BYTES + boucle
// « while … items.pop() ») a été SUPPRIMÉ : 20 éléments x (3 x 1200 car. de
// texte + 2048 car. d'image + surcoût JSON) ≈ 114 ko, donc la boucle ne
// pouvait jamais tourner et le test qui l'affirmait ne pouvait jamais
// échouer. Un plafond inatteignable est une promesse non tenue : ce qui
// suit teste les bornes RÉELLES, qui suffisent à borner le volume.
test("normalizeAnnouncements plafonne chaque champ et le nombre d'éléments (F-08)", () => {
    assert.equal(MAX_ANNOUNCEMENTS, 20)
    assert.equal(MAX_ANNOUNCEMENT_TEXT_LENGTH, 1200)
    assert.equal(getConst("MAX_ANNOUNCEMENT_IMAGE_LENGTH"), 2048)
    // URL d'Annonce de longueur EXACTE n (le préfixe est compté, sinon la
    // fixture ment sur la frontière qu'elle prétend tester).
    const PREFIX = "https://mawaqit.net/"
    const url = n => PREFIX + "p".repeat(n - PREFIX.length)
    assert.equal(url(2048).length, 2048)
    // 25 entrées maximales → 20 conservées, chaque champ texte tronqué.
    const raw = Array.from({ length: MAX_ANNOUNCEMENTS + 5 }, (_, i) => ({
        id: i + 1,
        title: "T".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH + 500),
        content: "C".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH + 500),
        updated: "u".repeat(MAX_ANNOUNCEMENT_TEXT_LENGTH + 500),
        image: url(2048),
        isDesktop: true
    }))
    const items = normalizeAnnouncements(raw)
    assert.equal(items.length, 20, "plafond de 20 éléments, pas 21")
    for (const it of items) {
        assert.equal(it.title.length, MAX_ANNOUNCEMENT_TEXT_LENGTH)
        assert.equal(it.content.length, MAX_ANNOUNCEMENT_TEXT_LENGTH)
        assert.equal(it.updated.length, MAX_ANNOUNCEMENT_TEXT_LENGTH, "updated borné comme title/content")
        assert.equal(it.image.length, 2048, "image conservée à 2048 caractères")
    }
    // Frontière image : 2048 acceptée, 2049 refusée (une URL tronquée est
    // cassée ET pourrait tromper le contrôle d'host de isSafeRemoteImageUrl).
    assert.equal(normalizeAnnouncements([{ title: "t", image: url(2048) }])[0].image, url(2048))
    assert.equal(normalizeAnnouncements([{ title: "t", image: url(2049) }])[0].image, "")
    // Le volume total reste donc borné par le PRODUIT des deux bornes — c'est
    // ce qui rend le plafond global de 256 KiB inatteignable.
    const pire = JSON.stringify(items).length
    assert.ok(pire <= MAX_ANNOUNCEMENTS * (3 * MAX_ANNOUNCEMENT_TEXT_LENGTH + 2048 + 200),
        "volume normalisé borné par le produit des bornes, got " + pire)
})

test("normalizeAnnouncements ne lève plus sur champs non-chaîne (F-08)", () => {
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

test("normalizeAnnouncements id = number fini ou '' (F-08)", () => {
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

test("normalizeAnnouncements image > 2048 ou host non-sûre rejetée (F-08)", () => {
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

test("normalizeAnnouncements idempotent (F-08, double passage normalizeConfPayload)", () => {
    const once = normalizeAnnouncements([
        { id: 3, title: " t ", content: 42, image: "https://mawaqit.net/a.png", updated: {}, isDesktop: true }
    ])
    const twice = normalizeAnnouncements(once)
    assert.equal(JSON.stringify(twice), JSON.stringify(once))
})

test("extractConfFromSearchResponse propage shuruq du chemin 5 slots (F-09)", () => {
    const payload = JSON.stringify([{ slug: "t", name: "X", localisation: "L", times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "06:30" }])
    const conf = extractConfFromSearchResponse(payload, "t")
    assert.notEqual(conf, null)
    assert.equal(conf.times.length, 6)
    assert.equal(conf.times[1], "06:30")
    assert.equal(conf.shuruq, "06:30")
})

// === Les 3 branches du sélecteur de extractConfFromSearchResponse ===
// Aucun des 6 appels de test existants ne les déclenchait : tous tombaient
// sur « objet 0, slug déjà exact, pas d'entrée parasite ».

test("extractConfFromSearchResponse saute les entrées null/primitive", () => {
    const bonne = { slug: "bonne", name: "Bonne", times: OK_TIMES_6 }
    // null AVANT le bon élément : sans le `continue`, `data[i].slug` lève une
    // TypeError avalée par le catch → null pour une réponse pourtant bonne.
    assert.equal(extractConfFromSearchResponse(JSON.stringify([null, bonne]), "bonne").slug,
        "bonne", "null avant le bon élément")
    // Idem pour une primitive : une réponse d'API peut contenir un scalaire.
    assert.equal(extractConfFromSearchResponse(JSON.stringify(["piege", 42, bonne]), "bonne").slug,
        "bonne", "primitives avant le bon élément")
    assert.equal(extractConfFromSearchResponse(JSON.stringify([null, [1, 2], bonne]), "bonne").slug,
        "bonne", "tableau imbriqué avant le bon élément")
    // Un tableau qui ne contient QUE des entrées invalides reste null.
    assert.equal(extractConfFromSearchResponse(JSON.stringify([null, 42, "x"]), "bonne"), null)
})

test("extractConfFromSearchResponse compare le slug distant après trim et String()", () => {
    // Espaces autour du slug distant : la boucle compare un slug TRIMÉ…
    const p1 = extractConfFromSearchResponse(
        JSON.stringify([{ slug: "  bonne  ", name: "B", times: OK_TIMES_6 }]), "bonne")
    assert.notEqual(p1, null, "slug distant avec espaces autour")
    assert.equal(p1.slug, "bonne")
    // … et un slug NON-CHAÎNE est ramené à une chaîne par String() avant la
    // comparaison, puis normalisé en slug cible par normalizeConfPayload.
    const p2 = extractConfFromSearchResponse(
        JSON.stringify([{ slug: 1234, name: "B", times: OK_TIMES_6 }]), "1234")
    assert.notEqual(p2, null, "slug numérique distant")
    assert.equal(p2.slug, "1234")
    // expectedSlug est lui aussi trimé : une cible paddingée trouve sa cible.
    const p3 = extractConfFromSearchResponse(
        JSON.stringify([{ slug: "bonne", name: "B", times: OK_TIMES_6 }]), "  bonne  ")
    assert.notEqual(p3, null)
    assert.equal(p3.slug, "bonne")
})

test("extractConfFromSearchResponse sans slug attendu prend le premier objet valide", () => {
    // data[0] peut être null : le repli doit trouver le PREMIER objet, pas
    // s'arrêter dessus (TypeError) ni renvoyer le dernier.
    const p = extractConfFromSearchResponse(JSON.stringify([
        null,
        { slug: "a", name: "Premier", times: OK_TIMES_6 },
        { slug: "b", name: "Second", times: OK_TIMES_6 }
    ]), "")
    assert.notEqual(p, null, "premier objet valide après un null")
    assert.equal(p.name, "Premier")
    assert.equal(p.slug, "a")
    // Un objet SANS horaires reste « valide » pour le sélecteur — c'est
    // normalizeConfPayload qui tranche ensuite, et l'appel renvoie null.
    assert.equal(extractConfFromSearchResponse(JSON.stringify([null, { slug: "a", name: "X" }]), ""), null)
    // Que des entrées invalides : null, pas une exception.
    assert.equal(extractConfFromSearchResponse(JSON.stringify([null, 42, "x"]), ""), null)
})

// DIVERGENCE CONNUE, documentée ici faute de fixture qui la tue : la boucle
// compare le slug en minuscules (`toLowerCase()`), mais normalizeConfPayload
// exige ensuite `slug === target` à la casse près. Un slug distant de casse
// DIFFÉRENTE est donc trouvé par la boucle puis rejeté par le validateur :
// l'appel rend null. Le toLowerCase() de la boucle n'est donc observable
// dans AUCUN cas de test possible (toute correspondance differing-case finit
// en null de toute façon) — un test de ce toLowerCase serait tautologique.
// C'est un risque FONCTIONNEL, pas un défaut de couverture : voir le rapport.
test("extractConfFromSearchResponse : la casse du slug n'est pas discriminante", () => {
    const payload = JSON.stringify([
        { slug: "MosqueEdeRueil", name: "N", times: OK_TIMES_6 }
    ])
    // Un slug mawaqit EST en minuscules par convention ; une URL collee en
    // casse mixte (que parseMawaqitUrl PRESERVE) ne doit pas faire perdre la
    // mosquee. Le slug retenu reste celui de l'URL : c'est lui qui sert de
    // cle de cache et d'identite meteo, il ne doit pas dependre de la
    // casse reponsee par l'API.
    assert.equal(extractConfFromSearchResponse(payload, "mosqueederueil").slug, "mosqueederueil",
        "casse distante différente : accepté, slug canonisé sur celui de l'URL")
    assert.equal(extractConfFromSearchResponse(payload, "MosqueEdeRueil").slug, "MosqueEdeRueil",
        "casse identique : accepté tel quel")
    // En revanche un slug RÉELLEMENT différent reste refusé.
    assert.equal(extractConfFromSearchResponse(payload, "autre-mosquee"), null,
        "slug différent (pas une question de casse) : refusé")
})

// === Lot review.md : NET-03/16, D2 (LOG-10/UI-10/11), LOG-03/05/09/12/16, TST-05/09 ===

test("NET-03 parseMawaqitUrl rejette les slugs . et ..", () => {
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/."), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/.."), null)
    assert.equal(parseMawaqitUrl("https://mawaqit.net/fr/m/.."), null)
    assert.equal(buildMobilePageUrl("", "fr", ".."), "")
    assert.equal(buildMobilePageUrl("", "fr", "."), "")
    assert.equal(buildMobilePageUrl("", "fr", "a".repeat(129)), "", "slug >128 rejeté, jamais tronqué")
    const long = sanitizeSearchResults([{ name: "n", slug: "a".repeat(129), localisation: "l" }])
    assert.equal(long.length, 0, "sanitize : slug >128 → entrée écartée")
})

test("NET-16 normalizeMawaqitUrl : schéma insensible à la casse, jamais http→https", () => {
    assert.equal(normalizeMawaqitUrl("HTTPS://mawaqit.net/fr/x"), "HTTPS://mawaqit.net/fr/x")
    assert.equal(normalizeMawaqitUrl("HtTpS://mawaqit.net/fr/x"), "HtTpS://mawaqit.net/fr/x")
    assert.equal(normalizeMawaqitUrl("HTTP://mawaqit.net/fr/x"), "HTTP://mawaqit.net/fr/x",
        "http:// explicite préservé (rejeté ensuite par parseMawaqitUrl), jamais upgradé")
    assert.equal(normalizeMawaqitUrl("mawaqit.net/fr/x"), "https://mawaqit.net/fr/x")
})

test("D2/UI-10 ZWNJ/ZWJ autorisés (persan/indic), vrais bidi strippés à l'affichage", () => {
    assert.equal(isSafeSearchInput("مسجد\u200cتهران"), true, "ZWNJ persan accepté en recherche")
    assert.equal(isSafeSearchInput("a\u200Db"), true, "ZWJ accepté en recherche")
    assert.equal(stripDisplayControls("A\u202EB\u200BC\u2060D"), "ABCD")
    assert.equal(stripDisplayControls("A\u200CB"), "A\u200CB", "ZWNJ conservé à l'affichage")
    assert.equal(normalizeConfText("  Mosquée\u202EParis  "), "MosquéeParis")
    const ann = normalizeAnnouncements([{ title: "T\u202Eitre", content: "corps\u200B", image: "", updated: "u" }])
    assert.equal(ann[0].title, "Titre")
    assert.equal(ann[0].content, "corps")
    assert.equal(parseGeoCity(JSON.stringify({ city: "تهران\u200c" })), "تهران\u200c")
})

test("LOG-10 sliceCodePoints ne coupe jamais une paire de surrogates", () => {
    assert.equal(sliceCodePoints("a\u{1F600}bc", 2), "a\u{1F600}")
    assert.equal(sliceCodePoints("a\u{1F600}bc", 3), "a\u{1F600}b")
    assert.equal(sliceCodePoints("abc", 10), "abc")
    assert.equal(codePointLength("\u{1F600}a"), 2)
})

const OK_TIMES = ["05:00", "06:30", "12:00", "15:30", "19:00", "21:00"]
const OK_UUID = "123e4567-e89b-12d3-a456-426614174000"

test("LOG-03 Jumu'ah bornée [Shuruq, Asr], jumua2 bornée [jumua, Asr]", () => {
    const before = normalizeConfPayload({ name: "n", times: OK_TIMES, jumua: "05:30", jumua2: "", slug: "x" }, "x")
    assert.equal(before.jumua, "", "jumua avant shuruq → annulée")
    const after = normalizeConfPayload({ name: "n", times: OK_TIMES, jumua: "16:30", jumua2: "", slug: "x" }, "x")
    assert.equal(after.jumua, "", "jumua après Asr → annulée")
    const ok = normalizeConfPayload({ name: "n", times: OK_TIMES, jumua: "13:00", jumua2: "12:30", slug: "x" }, "x")
    assert.equal(ok.jumua, "13:00")
    assert.equal(ok.jumua2, "", "jumua2 avant jumua → annulée")
    const ok2 = normalizeConfPayload({ name: "n", times: OK_TIMES, jumua: "", jumua2: "14:00", slug: "x" }, "x")
    assert.equal(ok2.jumua2, "14:00", "jumua2 sans jumua bornée par shuruq")
})

test("LOG-09 validation conf durcie (slug typé, trim+canonique, uuid typé+lowercase)", () => {
    assert.equal(normalizeConfPayload({ name: "n", times: OK_TIMES, slug: 42 }, "x"), null,
        "slug non-string avec cible → null (pas de contournement du mismatch)")
    const trimmed = normalizeConfPayload({
        name: "n", slug: "x",
        times: [" 5:00 ", "06:30", "12:00", "15:30", "19:00", "21:00"],
        shuruq: " 6:30 ", jumua: " 13:00 ",
        mosqueUuid: 42, uuid: OK_UUID.toUpperCase()
    }, "x")
    assert.equal(trimmed.times[0], "05:00", "heure canonique HH:MM zéro-paddée")
    assert.equal(trimmed.shuruq, "06:30")
    assert.equal(trimmed.jumua, "13:00")
    assert.equal(trimmed.mosqueUuid, OK_UUID, "uuid string de secours utilisé, lowercase")
    assert.equal(normalizeMosqueUuid(OK_UUID.toUpperCase()), OK_UUID)
    assert.equal(normalizeMosqueUuid(42), "")
})

test("LOG-12 confForCache vide les annonces embarquées (copie, pas d'alias)", () => {
    const conf = { name: "n", announcements: [{ title: "a".repeat(500) }] }
    const cached = confForCache(conf)
    assert.equal(cached.announcements.length, 0, "annonces vidées dans la copie")
    assert.equal(conf.announcements.length, 1, "original inchangé")
    assert.equal(confForCache(null), null)
    const json = capConfDataForCache(cached)
    assert.equal(json.includes("aaaa"), false, "pas d'annonce dans le JSON caché")
})

test("LOG-05 cacheAgeFresh tolère 60s de dérive, refuse futur lointain et passé", () => {
    const ttl = 300000
    assert.equal(cacheAgeFresh(1000, 1100, ttl), true)
    assert.equal(cacheAgeFresh(1030, 1000, ttl), true, "futur de 30s toléré")
    assert.equal(cacheAgeFresh(1120, 1000, ttl), false, "futur de 120s refusé")
    assert.equal(cacheAgeFresh(0, 100000, ttl), false, "ts=0 jamais frais")
    assert.equal(cacheAgeFresh(1000, 1000 + 301, ttl), false)
})

test("LOG-16 timeToDate invalide → Date NaN sans lever", () => {
    const base = new Date(2026, 0, 2, 10, 0, 0)
    assert.equal(isNaN(timeToDate("25:99", false, base).getTime()), true)
    assert.equal(isNaN(timeToDate("abc", false, base).getTime()), true)
    assert.equal(timeToDate("05:30", false, base).getHours(), 5)
    assert.equal(minutesOfDay("01:30"), 90)
})

test("TST-05 extractConfData : séparateur flexible, bornes de mot strictes", () => {
    // (pas de deepEqual : l'objet vient du realm vm, prototype différent)
    assert.equal(extractConfData("<script>let confData={\"a\":1}</script>").a, 1)
    assert.equal(extractConfData("<script>confData = {\"a\":2}</script>").a, 2)
    assert.equal(extractConfData("<script>const confData\t=\n{\"a\":3}</script>").a, 3)
    assert.equal(extractConfData("<script>myconfData = {\"a\":4}</script>"), null)
    assert.equal(extractConfData("<script>confData2 = {\"a\":5}</script>"), null)
})
