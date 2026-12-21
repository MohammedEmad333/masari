package com.example.moodle_reminder

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Never falls back to a network-capable recognizer or requests a language download. */
internal class AssistantDictation(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val handler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var active: MethodChannel.Result? = null
    private var locale = "en"
    private var permissionPending = false
    private var readyForSpeech = false
    private val timeout = Runnable {
        finish(if (readyForSpeech) "timeout" else "recognizer_not_ready", cancelRecognizer = true)
    }
    private val permissionFocusTimeout = Runnable { finish("permission_focus_timeout") }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(call.argument<String>("language"), result)
            "cancel" -> {
                cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start(language: String?, result: MethodChannel.Result) {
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
        locale = if (language == "ar") "ar" else "en"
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
                    if (recognizer === local) readyForSpeech = true
                }
                override fun onRmsChanged(rmsdB: Float) = Unit
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEndOfSpeech() = Unit
                override fun onPartialResults(partialResults: Bundle?) = Unit
                override fun onEvent(eventType: Int, params: Bundle?) = Unit

                override fun onResults(results: Bundle?) {
                    if (recognizer !== local) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()?.trim()?.takeIf { it.isNotEmpty() }
                    if (text == null) finish("no_speech") else finish("ok", text)
                }

                override fun onError(error: Int) {
                    if (recognizer !== local) return
                    finish(dictationCallbackStatus(error, readyForSpeech))
                }
            })
            val request = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            handler.postDelayed(timeout, 20_000)
            local.startListening(request)
        } catch (_: SecurityException) {
            finish("permission_or_policy", cancelRecognizer = true)
        } catch (_: RuntimeException) {
            finish("recognizer_start_failed", cancelRecognizer = true)
        }
    }

    fun cancel() = finish("cancelled", cancelRecognizer = true)

    private fun finish(status: String, text: String? = null, cancelRecognizer: Boolean = false) {
        handler.removeCallbacks(timeout)
        handler.removeCallbacks(permissionFocusTimeout)
        val result = active
        active = null
        val old = recognizer
        recognizer = null
        readyForSpeech = false
        if (old != null) {
            if (cancelRecognizer) runCatching { old.cancel() }
            runCatching { old.destroy() }
        }
        result?.success(if (text == null) mapOf("status" to status) else mapOf("status" to status, "text" to text))
    }

    private companion object {
        const val REQUEST_MIC = 0x4D53
    }
}

// Do not log or pass through a provider message or transcript for failures.
internal fun dictationCallbackStatus(error: Int, ready: Boolean): String = when (error) {
    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission_denied"
    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "no_speech"
    SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "language_unsupported"
    SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "language_unavailable"
    SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "service_disconnected"
    SpeechRecognizer.ERROR_AUDIO -> "audio_failed"
    SpeechRecognizer.ERROR_RECOGNIZER_BUSY, SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> "busy"
    else -> if (ready) "recognition_failed" else "recognizer_not_ready"
}
