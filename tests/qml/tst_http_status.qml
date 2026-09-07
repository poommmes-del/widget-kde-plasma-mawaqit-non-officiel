import QtQuick 2.15
import QtTest 1.3
import "../../contents/ui/logic.js" as Logic

TestCase {
    name: "HttpStatusClassification"

    // Erreurs transport (pas de réponse HTTP) = retryable
    function test_no_status_is_retryable() {
        compare(Logic.isRetryableHttpStatus(0), true)
        compare(Logic.isRetryableHttpStatus(undefined), true)
    }

    // 408 timeout / 429 rate-limit = transitoires, retryables
    function test_408_and_429_are_retryable() {
        compare(Logic.isRetryableHttpStatus(408), true)
        compare(Logic.isRetryableHttpStatus(429), true)
    }

    // Autres 4xx = permanent (mosquée absente/interdite), JAMAIS retryable
    function test_other_4xx_not_retryable() {
        compare(Logic.isRetryableHttpStatus(400), false)
        compare(Logic.isRetryableHttpStatus(403), false)
        compare(Logic.isRetryableHttpStatus(404), false)
    }

    // 5xx / 3xx = transitoires, retryables (comportement historique)
    function test_5xx_and_3xx_retryable() {
        compare(Logic.isRetryableHttpStatus(500), true)
        compare(Logic.isRetryableHttpStatus(503), true)
        compare(Logic.isRetryableHttpStatus(302), true)
    }
}
