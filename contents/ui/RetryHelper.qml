// Reusable exponential backoff retry state machine.
// Caller sets attempt=0 to reset, listens to exhausted, calls schedule().
import QtQuick

QtObject {
    id: helper

    property int maxRetries: 3
    property int maxDelayMs: 30000
    property int baseDelayMs: 1000
    property int attempt: 0
    property bool exhausted: attempt >= maxRetries

    signal retryScheduled(int delayMs)
    signal retryExhausted()

    function reset() {
        attempt = 0
    }

    function nextDelay() {
        const backoff = Math.min(maxDelayMs, Math.pow(2, attempt) * baseDelayMs)
        // LOG-17/D4 : jitter DESCENDANT seul ×(0.75 + rand·0.25) — jamais
        // plus long que le backoff nominal, désynchronise les retries
        // sans allonger l'attente en pire cas.
        return Math.max(1, Math.round(backoff * (0.75 + Math.random() * 0.25)))
    }

    // overrideMs (NET-15, Retry-After serveur) : délai jamais inférieur
    // au backoff jitterisé, jamais supérieur à 300 s. Absent/invalide →
    // backoff seul.
    function schedule(overrideMs) {
        if (exhausted) {
            retryExhausted()
            return -1
        }
        attempt += 1
        let delay = nextDelay()
        if (typeof overrideMs === "number" && isFinite(overrideMs) && overrideMs > 0)
            delay = Math.max(delay, Math.min(overrideMs, 300000))
        retryScheduled(delay)
        return delay
    }
}
