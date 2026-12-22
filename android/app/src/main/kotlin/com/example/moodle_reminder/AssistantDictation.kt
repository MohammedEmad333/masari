package com.example.moodle_reminder

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Resources
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/** Never falls back to a network-capable recognizer or requests a language download. */
internal class AssistantDictation(
    private val activity: Activity,
    private val showPartial: (sessionId: Long, text: String) -> Unit,
) : MethodChannel.MethodCallHandler {
    private val handler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var active: MethodChannel.Result? = null
    private var previewSession: Long? = null
    private var locale = Locale.ENGLISH
    private var offeredTag: String? = null
    private var listeningLocale: Locale? = null
    private var supportTimeout: Runnable? = null
    private var permissionPending = false
    private var readyForSpeech = false
    private var speechBegan = false
    private var speechEnded = false
    private val timeout = Runnable {
        finish(dictationWatchdogStatus(readyForSpeech), cancelRecognizer = true)
    }
    private val permissionFocusTimeout = Runnable { finish("permission_focus_timeout") }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(
                call.argument<String>("language"),
                call.argument<String>("installedAlternative"),
                call.argument<Number>("previewSession")?.toLong(),
                result,
            )
            "cancel" -> {
                cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start(language: String?, alternative: String?, preview: Long?, result: MethodChannel.Result) {
        val preflight = when {
            active != null || permissionPending -> "busy"
            activity.isFinishing -> "unavailable"
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S -> "unsupported_android"
            else -> try {
                if (SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) null else "no_local_service"
            } catch (_: RuntimeException) {
                "availability_failed"
            }
        }
        if (preflight != null) {
            result.success(mapOf("status" to preflight))
            return
        }
        locale = if (language == "ar") Locale.forLanguageTag("ar") else Locale.ENGLISH
        offeredTag = alternative
        previewSession = preview
        active = result
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            permissionPending = true
            try {
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_MIC)
            } catch (_: RuntimeException) {
                permissionPending = false
                finish("permission_request_failed")
            }
        } else {
            listen()
        }
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != REQUEST_MIC) return
        permissionPending = false
        if (active == null) return
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            // Start only when the foreground activity has regained focus after the prompt.
            if (activity.hasWindowFocus()) listen()
            else handler.postDelayed(permissionFocusTimeout, 5_000)
        } else {
            finish("permission_denied")
        }
    }

    fun onWindowFocusChanged(hasFocus: Boolean) {
        if (hasFocus && !permissionPending && active != null && recognizer == null) listen()
        if (!hasFocus && recognizer != null) cancel()
    }

    private fun listen() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || active == null || recognizer != null) return
        handler.removeCallbacks(permissionFocusTimeout)
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            finish("permission_denied")
            return
        }
        val local = try {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
        } catch (_: SecurityException) {
            finish("permission_or_policy")
            return
        } catch (_: RuntimeException) {
            finish("recognizer_create_failed")
            return
        }
        recognizer = local
        try {
            local.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    if (recognizer === local) readyForSpeech = true
                }
                override fun onBeginningOfSpeech() {
                    if (recognizer === local) {
                        readyForSpeech = true
                        speechBegan = true
                    }
                }
                override fun onRmsChanged(rmsdB: Float) = Unit
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEndOfSpeech() {
                    if (recognizer === local) speechEnded = true
                }
                override fun onPartialResults(partialResults: Bundle?) {
                    if (recognizer !== local) return
                    val session = previewSession ?: return
                    val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()?.trim()?.takeIf { it.isNotEmpty() } ?: return
                    showPartial(session, text)
                }
                override fun onEvent(eventType: Int, params: Bundle?) = Unit

                override fun onResults(results: Bundle?) {
                    if (recognizer !== local) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()?.trim()?.takeIf { it.isNotEmpty() }
                    if (text == null) finish("empty_final_result") else finish("ok", text)
                }

                override fun onError(error: Int) {
                    if (recognizer !== local) return
                    val status = dictationCallbackStatus(error, readyForSpeech)
                    val language = if (status == "language_unsupported" || status == "language_unavailable") {
                        displayLanguage(listeningLocale ?: locale)
                    } else null
                    finish(status, requestedLanguage = language)
                }
            })
            chooseLanguage(local)
        } catch (_: SecurityException) {
            finish("permission_or_policy", cancelRecognizer = true)
        } catch (_: RuntimeException) {
            finish("recognizer_start_failed", cancelRecognizer = true)
        }
    }

    private fun request(locale: Locale? = null, partial: Boolean = false) = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        if (locale != null) putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale.toLanguageTag())
        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, partial)
        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
    }

    private fun displayLanguage(language: Locale): String = language.getDisplayName(locale)

    private fun chooseLanguage(local: SpeechRecognizer) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // Android 12/12L cannot report local support. Keep the existing
            // app-language request on those versions.
            startListening(local, locale)
            return
        }
        val system = Resources.getSystem().configuration.locales
        val deviceLocales = (0 until system.size()).map { system[it] }
        fun proceed(installed: List<String>?, missing: List<String> = emptyList()) {
            if (recognizer !== local) return
            when (val choice = dictationLanguage(locale, deviceLocales, installed, offeredTag, missing)) {
                is DictationLanguage.Listen -> startListening(local, choice.locale)
                is DictationLanguage.Offer -> finish(
                    "installed_alternative",
                    requestedLanguage = displayLanguage(locale),
                    alternativeTag = choice.locale.toLanguageTag(),
                    alternativeLanguage = displayLanguage(choice.locale),
                )
                DictationLanguage.Missing -> finish("language_unavailable", requestedLanguage = displayLanguage(locale))
                DictationLanguage.AlternativeNotReady -> finish("alternative_not_ready")
            }
        }
        // Query on the SAME on-device service, asking for available languages
        // without requiring the language-only tag that some services reject.
        val probe = DictationSupportProbe { recognizer === local }
        fun complete(installed: List<String>?, missing: List<String> = emptyList()) {
            if (!probe.tryComplete()) return
            supportTimeout?.let(handler::removeCallbacks)
            supportTimeout = null
            proceed(installed, missing)
        }
        val fallback = Runnable { complete(null) }
        supportTimeout = fallback
        handler.postDelayed(fallback, 1_500)
        try {
            local.checkRecognitionSupport(request(), activity.mainExecutor, object : RecognitionSupportCallback {
                override fun onSupportResult(support: RecognitionSupport) {
                    complete(
                        support.installedOnDeviceLanguages,
                        support.supportedOnDeviceLanguages + support.pendingOnDeviceLanguages,
                    )
                }

                override fun onError(error: Int) = complete(null)
            })
        } catch (_: RuntimeException) {
            complete(null)
        }
    }

    private fun startListening(local: SpeechRecognizer, selected: Locale) {
        listeningLocale = selected
        try {
            handler.postDelayed(timeout, 20_000)
            local.startListening(request(selected, partial = previewSession != null))
        } catch (_: SecurityException) {
            finish("permission_or_policy", cancelRecognizer = true)
        } catch (_: RuntimeException) {
            finish("recognizer_start_failed", cancelRecognizer = true)
        }
    }

    fun cancel() = finish("cancelled", cancelRecognizer = true)

    private fun finish(
        status: String,
        text: String? = null,
        cancelRecognizer: Boolean = false,
        requestedLanguage: String? = null,
        alternativeTag: String? = null,
        alternativeLanguage: String? = null,
    ) {
        handler.removeCallbacks(timeout)
        handler.removeCallbacks(permissionFocusTimeout)
        supportTimeout?.let(handler::removeCallbacks)
        supportTimeout = null
        // Keep diagnostic state only long enough to return it to the active screen.
        val selectedTag = listeningLocale?.toLanguageTag()
        val started = speechBegan
        val ended = speechEnded
        listeningLocale = null
        previewSession = null
        speechBegan = false
        speechEnded = false
        offeredTag = null
        val result = active
        active = null
        val old = recognizer
        recognizer = null
        readyForSpeech = false
        if (old != null) {
            if (cancelRecognizer) runCatching { old.cancel() }
            runCatching { old.destroy() }
        }
        result?.success(buildMap {
            put("status", status)
            if (text != null) put("text", text)
            if (requestedLanguage != null) put("requestedLanguage", requestedLanguage)
            if (alternativeTag != null) put("alternativeTag", alternativeTag)
            if (alternativeLanguage != null) put("alternativeLanguage", alternativeLanguage)
            if (status in DICTATION_NO_TEXT_STATUSES && selectedTag != null) {
                put("selectedLanguageTag", selectedTag)
                put("speechBegan", started)
                put("speechEnded", ended)
            }
        })
    }

    private companion object {
        const val REQUEST_MIC = 0x4D53
    }
}

// Do not log or pass through a provider message or transcript for failures.
internal fun dictationCallbackStatus(error: Int, ready: Boolean): String = when (error) {
    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission_denied"
    SpeechRecognizer.ERROR_NO_MATCH -> "speech_no_match"
    SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "speech_input_timeout"
    SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "language_unsupported"
    SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "language_unavailable"
    SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "service_disconnected"
    SpeechRecognizer.ERROR_AUDIO -> "audio_failed"
    SpeechRecognizer.ERROR_RECOGNIZER_BUSY, SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> "busy"
    else -> if (ready) "recognition_failed" else "recognizer_not_ready"
}

internal val DICTATION_NO_TEXT_STATUSES = setOf(
    "speech_input_timeout", "speech_no_match", "empty_final_result", "missing_final_result",
)

internal fun dictationWatchdogStatus(ready: Boolean): String =
    if (ready) "missing_final_result" else "recognizer_not_ready"
