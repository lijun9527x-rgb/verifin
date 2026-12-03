package top.talyra42.verifin

import android.Manifest
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ResultReceiver
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/** Uses MainActivity's existing MethodChannel and permission dispatcher. */
internal class FitnessTimerBridge(private val activity: MainActivity) {
    private var permissionResult: MethodChannel.Result? = null
    private val handler = Handler(Looper.getMainLooper())
    private val pendingReplies = mutableSetOf<MethodChannel.Result>()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "fitnessPermission" -> requestPermission(result)
                "fitnessState" -> {
                    val live = FitnessTimerService.instance
                    val state = if (live != null) live.snapshot() else {
                        val store = FitnessTimerStore(activity)
                        store.read()?.let(store::interrupted)?.toString()
                    }
                    result.success(state)
                }
                "fitnessCommand" -> {
                    val args = JSONObject(call.arguments as Map<*, *>)
                    val command = args.getString("command")
                    if ((command == "start" || command == "resume") && !notificationsEnabled()) {
                        result.error("NOTIFICATIONS_DISABLED", null, null)
                        return
                    }
                    val live = FitnessTimerService.instance
                    if (live != null) {
                        result.success(live.command(args))
                        return
                    }
                    pendingReplies.add(result)
                    val reply = object : ResultReceiver(handler) {
                        override fun onReceiveResult(resultCode: Int, resultData: Bundle?) {
                            if (!pendingReplies.remove(result)) return
                            if (resultCode == 0) result.success(resultData?.getString("state"))
                            else result.error("FITNESS_FAILED", null, null)
                        }
                    }
                    ContextCompat.startForegroundService(activity, Intent(activity, FitnessTimerService::class.java).apply {
                        putExtra("arguments", args.toString())
                        putExtra("reply", reply)
                    })
                    handler.postDelayed({
                        if (pendingReplies.remove(result)) result.error("FITNESS_TIMEOUT", null, null)
                    }, 10_000)
                }
            }
        } catch (error: Exception) {
            pendingReplies.remove(result)
            android.util.Log.e("FitnessTimer", "Fitness bridge failed (${error.javaClass.simpleName})")
            result.error("FITNESS_FAILED", null, null)
        }
    }

    private fun notificationsEnabled(): Boolean {
        if (!NotificationManagerCompat.from(activity).areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = activity.getSystemService(NotificationManager::class.java)
            for (id in listOf(FitnessTimerService.ALERT_CHANNEL, FitnessTimerService.ONGOING_CHANNEL)) {
                if (manager.getNotificationChannel(id)?.importance == NotificationManager.IMPORTANCE_NONE) return false
            }
        }
        return true
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(activity,
                Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            if (permissionResult != null) {
                result.error("PERMISSION_BUSY", null, null)
                return
            }
            permissionResult = result
            ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_CODE)
        } else {
            result.success(notificationsEnabled())
        }
    }

    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_CODE) return false
        permissionResult?.success(notificationsEnabled())
        permissionResult = null
        return true
    }

    fun close() {
        permissionResult?.error("ACTIVITY_CLOSED", null, null)
        permissionResult = null
        for (result in pendingReplies) result.error("ACTIVITY_CLOSED", null, null)
        pendingReplies.clear()
        handler.removeCallbacksAndMessages(null)
    }

    companion object { private const val REQUEST_CODE = 3303 }
}
