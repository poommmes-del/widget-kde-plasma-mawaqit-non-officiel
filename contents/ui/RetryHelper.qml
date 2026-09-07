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
        return Math.min(maxDelayMs, Math.pow(2, attempt) * baseDelayMs)
    }

    function schedule() {
        if (exhausted) {
            retryExhausted()
            return -1
        }
        attempt += 1
        const delay = nextDelay()
        retryScheduled(delay)
        return delay
    }
}
