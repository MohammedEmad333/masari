package com.example.moodle_reminder

import android.content.Context
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    private var pendingCourseLink: String? = null
    private var courseChannel: MethodChannel? = null
    private var dictationChannel: MethodChannel? = null
    private var dictation: AssistantDictation? = null

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        dictation?.onPermissionResult(requestCode)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        dictation?.onWindowFocusChanged(hasFocus)
    }

    override fun onStop() {
        dictation?.cancel()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        dictation?.cancel()
        dictationChannel?.setMethodCallHandler(null)
        dictationChannel = null
        dictation = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleCourseLink(intent)
    }

    private fun handleCourseLink(intent: Intent?) {
        val uri = intent?.data
        if (intent?.action == Intent.ACTION_VIEW && uri?.scheme == "moodlereminder" && uri.host == "course") {
            pendingCourseLink = uri.toString()
            courseChannel?.invokeMethod("courseLink", pendingCourseLink)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        handleCourseLink(intent)
        courseChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moodle_reminder/course_share")
        courseChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeLink" -> {
                    result.success(pendingCourseLink)
                    pendingCourseLink = null
                }
                "shareLink" -> {
                    val link = call.argument<String>("url")
                    if (link == null || !link.startsWith("moodlereminder://course?")) {
                        result.error("INVALID_LINK", "Invalid course link", null)
                    } else {
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, link)
                        }
                        val language = call.argument<String>("language")
                        val chooserTitle = if (language == "ar") "مشاركة المساق" else "Share course"
                        startActivity(Intent.createChooser(send, chooserTitle))
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val channel = MethodChannel(messenger, "moodle_reminder/assistant_dictation")
        dictationChannel = channel
        dictation = AssistantDictation(this) { session, text ->
            channel.invokeMethod("partial", mapOf("previewSession" to session, "text" to text))
        }.also(channel::setMethodCallHandler)
        MethodChannel(
            messenger,
            "moodle_reminder/oracle_session_storage",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method != "flush") {
                result.notImplemented()
            } else {
                // Secure Storage encrypts and writes the value with apply().
                // Commit a marker to the same file so disk failure is observable.
                val saved = applicationContext
                    .getSharedPreferences("FlutterSecureStorage", Context.MODE_PRIVATE)
                    .edit()
                    .putString("masari_account_last_flush", System.nanoTime().toString())
                    .commit()
                if (saved) result.success(null)
                else result.error("SESSION_STORAGE", "Could not persist account state", null)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moodle_reminder/home_widget")
            .setMethodCallHandler { call, result ->
                if (call.method == "updateDeadline") {
                    val title = call.argument<String>("title") ?: ""
                    val due = call.argument<Number>("due")?.toLong() ?: 0L
                    val language = call.argument<String>("language") ?: "en"
                    MoodleWidgetProvider.updateDeadline(applicationContext, title, due, language)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }
}
