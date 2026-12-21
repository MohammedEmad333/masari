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
    private val timeout = Runnable { finish("timeout", cancelRecognizer = true) }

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
        if (active != null || permissionPending || activity.isFinishing) {
            result.success(mapOf("status" to "unavailable"))
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            !runCatching { SpeechRecognizer.isOnDeviceRecognitionAvailable(activity) }.getOrDefault(false)
        ) {
            result.success(mapOf("status" to "unavailable"))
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
                finish("permission_denied")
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
        try {
            val local = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            recognizer = local
            local.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) = Unit
                override fun onBeginningOfSpeech() = Unit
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
                    finish(when (error) {
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission_denied"
                        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "no_speech"
                        else -> "unavailable"
                    })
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
        } catch (_: RuntimeException) {
            finish("unavailable", cancelRecognizer = true)
        }
    }

    fun cancel() = finish("cancelled", cancelRecognizer = true)

    private fun finish(status: String, text: String? = null, cancelRecognizer: Boolean = false) {
        handler.removeCallbacks(timeout)
        val result = active
        active = null
        val old = recognizer
        recognizer = null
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
