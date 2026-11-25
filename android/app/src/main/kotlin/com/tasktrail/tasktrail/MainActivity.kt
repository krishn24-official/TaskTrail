package com.tasktrail.tasktrail

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity is required by local_auth (fingerprint / PIN prompt).
class MainActivity : FlutterFragmentActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tasktrail/usage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasAccess" -> result.success(hasUsageAccess())
                    "openSettings" -> {
                        openUsageAccessSettings()
                        result.success(null)
                    }
                    "query" -> {
                        val from = call.argument<Number>("from")!!.toLong()
                        val to = call.argument<Number>("to")!!.toLong()
                        // Reading a week of events can take a moment: keep it
                        // off the UI thread.
                        val main = Handler(Looper.getMainLooper())
                        Thread {
                            try {
                                val segments = querySegments(from, to)
                                main.post { result.success(segments) }
                            } catch (e: Exception) {
                                main.post { result.error("usage", e.message, null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Whether the user turned on Settings → Usage access for TaskTrail. */
    private fun hasUsageAccess(): Boolean {
        val ops = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /**
     * Opens TaskTrail's own Usage access switch. Where the phone doesn't
     * support opening a specific app, falls back to the full list.
     */
    private fun openUsageAccessSettings() {
        val direct = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, Uri.parse("package:$packageName"))
        try {
            startActivity(direct)
        } catch (e: Exception) {
            startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
        }
    }

    /** Home-screen apps; time on the home screen isn't "using an app". */
    private fun homePackages(): Set<String> {
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        return packageManager.queryIntentActivities(home, 0)
            .map { it.activityInfo.packageName }
            .toSet()
    }

    /**
     * Turns Android's foreground events in [from, to) (epoch ms) into
     * stretches of time per app: {package, label, start, end}.
     */
    private fun querySegments(from: Long, to: Long): List<Map<String, Any>> {
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val events = usm.queryEvents(from, to)
        val skip = homePackages()
        val labels = HashMap<String, String>()
        val out = ArrayList<Map<String, Any>>()

        fun label(pkg: String): String = labels.getOrPut(pkg) {
            try {
                packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
            } catch (e: Exception) {
                pkg
            }
        }

        fun add(pkg: String, start: Long, end: Long) {
            if (end > start && pkg !in skip) {
                out.add(mapOf("package" to pkg, "label" to label(pkg), "start" to start, "end" to end))
            }
        }

        var current: String? = null
        var start = from
        // When the current app paused; switching between its own screens
        // pauses and resumes it, which shouldn't split the stretch.
        var pausedAt: Long? = null
        var seenAny = false

        fun close(end: Long) {
            current?.let { add(it, start, pausedAt ?: end) }
            current = null
            pausedAt = null
        }

        val e = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            val t = e.timeStamp
            val pkg = e.packageName ?: continue
            when (e.eventType) {
                1 -> { // ACTIVITY_RESUMED (MOVE_TO_FOREGROUND)
                    if (pkg == current) {
                        pausedAt = null
                    } else {
                        close(t)
                        current = pkg
                        start = t
                    }
                }
                2, 23 -> { // ACTIVITY_PAUSED, ACTIVITY_STOPPED
                    if (pkg == current) {
                        if (pausedAt == null) pausedAt = t
                    } else if (current == null && !seenAny) {
                        // Was already open when the range began.
                        add(pkg, from, t)
                    }
                }
                16, 17, 26 -> close(t) // screen off, lock screen shown, shutdown
            }
            seenAny = true
        }
        close(to)
        return out
    }
}
