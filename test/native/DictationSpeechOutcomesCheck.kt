package com.example.moodle_reminder

fun main() {
    val expected = mapOf(
        9 to "permission_denied",
        6 to "speech_input_timeout",
        7 to "speech_no_match",
        12 to "language_unsupported",
        13 to "language_unavailable",
        11 to "service_disconnected",
        3 to "audio_failed",
        8 to "busy",
        10 to "busy"
    )
    for ((error, status) in expected) {
        check(dictationCallbackStatus(error, false) == status)
        check(dictationCallbackStatus(error, true) == status)
    }
    for (error in listOf(1, 2, 4, 5, 100)) {
        check(dictationCallbackStatus(error, false) == "recognizer_not_ready")
        check(dictationCallbackStatus(error, true) == "recognition_failed")
    }
    check(dictationWatchdogStatus(false) == "recognizer_not_ready")
    check(dictationWatchdogStatus(true) == "missing_final_result")
    check(DICTATION_NO_TEXT_STATUSES == setOf("speech_input_timeout", "speech_no_match", "empty_final_result", "missing_final_result"))
    println("31 native terminal-outcome and metadata-scope checks passed")
}
