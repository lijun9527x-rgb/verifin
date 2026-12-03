package top.talyra42.verifin

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.ResultReceiver
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** User-started interval timer. Flutter/UI timers are never the timing authority. */
class FitnessTimerService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var store: FitnessTimerStore
    private var session: JSONObject? = null
    private var timeline: FitnessTimeline? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val tick = Runnable { updateFromClock() }

    override fun onCreate() {
        super.onCreate()
        instance = this
        store = FitnessTimerStore(this)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        @Suppress("DEPRECATION")
        val reply = intent?.getParcelableExtra<ResultReceiver>("reply")
        try {
            // Promote immediately, including when launched by a notification action.
            createChannels()
            val placeholder = NotificationCompat.Builder(this, ONGOING_CHANNEL)
                .setSmallIcon(R.drawable.ic_fitness_timer)
                .setContentTitle(getString(R.string.fitness_timer_title))
                .setOngoing(true).setSilent(true).build()
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ONGOING_ID, placeholder, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(ONGOING_ID, placeholder)
            }
            if (session == null) {
                session = store.read()?.let(store::interrupted)
                timeline = session?.let(store::timeline)
            }
            val arguments = intent?.getStringExtra("arguments")?.let(::JSONObject)
            if (arguments != null) execute(arguments)
            else render()
            reply?.send(0, Bundle().apply { putString("state", snapshot()) })
        } catch (error: Exception) {
            fail(error)
            reply?.send(1, Bundle().apply { putString("error", "FITNESS_FAILED") })
        }
        // Force-stop/OS termination is restored as paused, never replayed as a workout.
        return START_NOT_STICKY
    }

    internal fun command(arguments: JSONObject): String? {
        try {
            execute(arguments)
            return snapshot()
        } catch (error: Exception) {
            fail(error)
            throw error
        }
    }

    internal fun snapshot(): String? {
        val s = session ?: return null
        val t = timeline ?: return null
        return JSONObject(s.toString()).put("remainingMs", t.remaining(SystemClock.elapsedRealtime())).toString()
    }

    private fun execute(args: JSONObject) {
        val command = args.getString("command")
        val now = SystemClock.elapsedRealtime()
        val previousIndex = timeline?.index
        if (command == "start") {
            check(timeline?.active != true) { "A workout is already active" }
            val steps = args.getJSONArray("steps")
            validateSteps(steps)
            val labels = args.getJSONObject("labels")
            val t = FitnessTimeline(List(steps.length()) { steps.getJSONObject(it).getLong("seconds") * 1000 })
            t.start(now)
            val s = JSONObject().put("id", UUID.randomUUID().toString())
                .put("steps", steps).put("labels", labels).put("interrupted", false)
                .put("startedMs", now)
            store.checkpoint(s, t)
            session = s
            timeline = t
            createChannels()
            alert()
        } else {
            val s = session ?: return
            val t = timeline ?: return
            // Old/double taps may never complete the following exercise or another session.
            if (args.optString("sessionId") != s.getString("id")) return
            val advanced = command != "stop" && t.advance(now)
            if (advanced) {
                store.checkpoint(s, t)
                alert()
            }
            val matchingStep = args.optInt("index", -1) == t.index
            when (command) {
                "complete" -> if (matchingStep && t.status == "running" && !t.timed) t.next(now)
                "skip" -> if (matchingStep && t.status == "running") t.next(now)
                "pause" -> t.pause(now)
                "resume" -> {
                    check(notificationsEnabled()) { "Notifications disabled" }
                    s.put("interrupted", false)
                    s.put("startedMs", now)
                    t.resume(now)
                }
                "stop" -> t.stop()
                else -> error("Unknown fitness command")
            }
            store.checkpoint(s, t)
            // Auto-advance already emitted its cue. Do not emit a second copy.
            if (t.status != "stopped" && matchingStep && previousIndex != t.index && !advanced) alert()
            if (command == "stop") getSystemService(NotificationManager::class.java).cancel(ALERT_ID)
        }
        render()
    }

    private fun validateSteps(steps: JSONArray) {
        require(steps.length() in 1..128)
        for (i in 0 until steps.length()) {
            val step = steps.getJSONObject(i)
            require(step.getLong("seconds") in 0..600)
            require(step.getString("kind") in setOf("warmup", "exercise", "rest", "roundRest", "stretch"))
            for (key in listOf("id", "title", "target", "detail")) require(step.getString(key).length <= 2000)
        }
    }

    private fun updateFromClock() {
        try {
            val s = session ?: return
            val t = timeline ?: return
            val now = SystemClock.elapsedRealtime()
            if (now - s.getLong("startedMs") > MAX_SESSION_MS && t.status == "running") {
                t.pause(now)
                s.put("interrupted", true)
                store.checkpoint(s, t)
            } else if (t.advance(now)) {
                store.checkpoint(s, t)
                alert()
            }
            render()
        } catch (error: Exception) {
            fail(error)
        }
    }

    private fun label(key: String): String = session!!.getJSONObject("labels").getString(key)

    private fun current(): JSONObject? = timeline?.let { t ->
        val steps = session!!.getJSONArray("steps")
        if (t.index < steps.length()) steps.getJSONObject(t.index) else null
    }

    private fun contentIntent(): PendingIntent = PendingIntent.getActivity(
        this, 3300, Intent(this, MainActivity::class.java).apply {
            action = ACTION_OPEN
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun notificationAction(command: String, label: String): NotificationCompat.Action {
        val args = JSONObject().put("command", command).put("sessionId", session!!.getString("id"))
            .put("index", timeline!!.index)
        val intent = Intent(this, FitnessTimerService::class.java).apply {
            data = Uri.parse("verifin-fitness://${session!!.getString("id")}/${timeline!!.index}/$command")
            putExtra("arguments", args.toString())
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pending = if (Build.VERSION.SDK_INT >= 26) {
            PendingIntent.getForegroundService(this, command.hashCode(), intent, flags)
        } else {
            PendingIntent.getService(this, command.hashCode(), intent, flags)
        }
        return NotificationCompat.Action.Builder(0, label, pending).build()
    }

    private fun alert() {
        val t = timeline ?: return
        val step = current()
        val title = if (t.status == "finished") label("finished") else when (step?.getString("kind")) {
            "rest", "roundRest" -> label("rest")
            "warmup" -> label("warmup")
            "stretch" -> label("stretch")
            else -> label("move")
        }
        val body = step?.let { it.getString("title") + " · " + it.getString("target") } ?: label("title")
        val notification = NotificationCompat.Builder(this, ALERT_CHANNEL)
            .setSmallIcon(R.drawable.ic_fitness_timer).setContentTitle(title).setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setCategory(NotificationCompat.CATEGORY_ALARM).setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL).setOnlyAlertOnce(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC).setAutoCancel(true)
            .setContentIntent(contentIntent()).build()
        getSystemService(NotificationManager::class.java).notify(ALERT_ID, notification)
    }

    private fun render() {
        handler.removeCallbacks(tick)
        val t = timeline
        if (t?.active != true) {
            if (instance === this) instance = null
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        val step = current()!!
        val notification = NotificationCompat.Builder(this, ONGOING_CHANNEL)
            .setSmallIcon(R.drawable.ic_fitness_timer)
            .setContentTitle(if (t.status == "paused") label("paused") else step.getString("title"))
            .setContentText(step.getString("target")).setOngoing(true).setSilent(true)
            .setOnlyAlertOnce(true).setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(contentIntent())
        if (t.status == "running" && t.timed) {
            notification.setWhen(System.currentTimeMillis() + t.remaining(SystemClock.elapsedRealtime()))
                .setUsesChronometer(true).setChronometerCountDown(true)
        }
        if (t.status == "running" && !t.timed) notification.addAction(notificationAction("complete", label("complete")))
        notification.addAction(notificationAction(if (t.status == "paused") "resume" else "pause",
            label(if (t.status == "paused") "resume" else "pause")))
        notification.addAction(notificationAction("stop", label("stop")))
        getSystemService(NotificationManager::class.java).notify(ONGOING_ID, notification.build())
        if (t.status == "running" && t.timed) {
            if (wakeLock?.isHeld != true) {
                wakeLock = getSystemService(PowerManager::class.java).newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK, "$packageName:fitness_interval",
                ).apply { setReferenceCounted(false); acquire(MAX_SESSION_MS) }
            }
            handler.postDelayed(tick, t.remaining(SystemClock.elapsedRealtime()).coerceIn(1, 60_000))
        } else {
            releaseWakeLock()
        }
    }

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(ONGOING_CHANNEL,
            session?.optJSONObject("labels")?.optString("channel") ?: getString(R.string.fitness_timer_title),
            NotificationManager.IMPORTANCE_LOW).apply { setSound(null, null) })
        manager.createNotificationChannel(NotificationChannel(ALERT_CHANNEL,
            session?.optJSONObject("labels")?.optString("alerts") ?: getString(R.string.fitness_timer_alerts),
            NotificationManager.IMPORTANCE_HIGH).apply { enableVibration(true) })
    }

    private fun notificationsEnabled(): Boolean {
        if (!NotificationManagerCompat.from(this).areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(ALERT_CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        }
        return true
    }

    private fun fail(error: Exception) {
        if (instance === this) instance = null
        Log.e("FitnessTimer", "Fitness timer failed (${error.javaClass.simpleName})")
        // Keep the last committed checkpoint. Reopen restores it as interrupted/paused.
        val notification = NotificationCompat.Builder(this, ALERT_CHANNEL)
            .setSmallIcon(R.drawable.ic_fitness_timer).setContentTitle(getString(R.string.fitness_timer_title))
            .setContentText(getString(R.string.fitness_timer_failed)).setContentIntent(contentIntent())
            .setAutoCancel(true).build()
        getSystemService(NotificationManager::class.java).notify(ALERT_ID, notification)
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        releaseWakeLock()
        if (instance === this) instance = null
        super.onDestroy()
    }

    companion object {
        internal var instance: FitnessTimerService? = null
        const val ACTION_OPEN = "top.talyra42.verifin.OPEN_FITNESS"
        internal const val ONGOING_CHANNEL = "verifin_fitness_timer_v1"
        internal const val ALERT_CHANNEL = "verifin_fitness_alerts_v1"
        private const val ONGOING_ID = 3301
        private const val ALERT_ID = 3302
        private const val MAX_SESSION_MS = 2 * 60 * 60 * 1000L
    }
}
