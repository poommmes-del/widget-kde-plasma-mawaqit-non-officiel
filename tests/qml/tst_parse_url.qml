import QtQuick 2.15
import QtTest 1.3
import "../../contents/ui/logic.js" as Logic

// F-06 — le parseur strict doit se comporter à l'identique sous le moteur
// JS QML (V4) et sous Node : pas de global URL, regex simples uniquement.
TestCase {
    name: "ParseMawaqitUrlQml"

    function test_canonical_desktop() {
        const p = Logic.parseMawaqitUrl("https://mawaqit.net/fr/mosqueederueil")
        verify(p !== null)
        compare(p.lang, "fr")
        compare(p.slug, "mosqueederueil")
        compare(p.isMobile, false)
        compare(p.canonical, "https://mawaqit.net/fr/mosqueederueil")
    }

    function test_mobile_never_extracts_m() {
        const p = Logic.parseMawaqitUrl("https://mawaqit.net/fr/m/slug")
        verify(p !== null)
        compare(p.slug, "slug")
        compare(p.isMobile, true)
        compare(Logic.extractSlugFromMawaqitUrl("https://mawaqit.net/fr/m/slug"), "slug")
    }

    function test_www_is_stripped_from_canonical() {
        const p = Logic.parseMawaqitUrl("https://www.mawaqit.net/ar/m/x")
        verify(p !== null)
        compare(p.canonical, "https://mawaqit.net/ar/m/x")
    }

    function test_rejects_query_extra_path_and_http() {
        compare(Logic.isValidMawaqitUrl("https://mawaqit.net/fr/slug?x=1"), false)
        compare(Logic.isValidMawaqitUrl("https://mawaqit.net/fr/slug/extra"), false)
        compare(Logic.isValidMawaqitUrl("http://mawaqit.net/fr/slug"), false)
        compare(Logic.isValidMawaqitUrl("https://mawaqit.net.evil.com/fr/slug"), false)
    }

    // F-19 — durcissement isSafeRemoteImageUrl, vérifié sous le moteur QML :
    // credentials (@), port explicite, @ en query/fragment, longueur > 2048.
    function test_safe_remote_image_url_hardened() {
        verify(Logic.isSafeRemoteImageUrl("https://mawaqit.net/images/foo.png"))
        verify(Logic.isSafeRemoteImageUrl("https://images.mawaqit.net/foo.png"))
        verify(Logic.isSafeRemoteImageUrl("https://mawaqit.net/img/foo.png?size=large"))
        verify(Logic.isSafeRemoteImageUrl("https://mawaqit.net/img/a:b.png"))
        compare(Logic.isSafeRemoteImageUrl("https://user:pass@mawaqit.net/img.png"), false)
        compare(Logic.isSafeRemoteImageUrl("https://user@mawaqit.net/img.png"), false)
        compare(Logic.isSafeRemoteImageUrl("https://mawaqit.net:8443/img.png"), false)
        compare(Logic.isSafeRemoteImageUrl("https://images.mawaqit.net:443/img.png"), false)
        compare(Logic.isSafeRemoteImageUrl("https://mawaqit.net/img.png?x=a@b"), false)
        compare(Logic.isSafeRemoteImageUrl("https://mawaqit.net/img.png#frag@x"), false)
        const base = "https://mawaqit.net/"
        let ok = base
        while (ok.length < 2048) ok += "a"
        verify(Logic.isSafeRemoteImageUrl(ok))
        compare(Logic.isSafeRemoteImageUrl(ok + "a"), false)
        compare(Logic.isSafeRemoteImageUrl("https://mawaqit.net.evil.com/a.png"), false)
    }
}
