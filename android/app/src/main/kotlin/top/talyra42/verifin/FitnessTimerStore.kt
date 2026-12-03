package top.talyra42.verifin

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject

/** Native session checkpoint, separate from ledger and Flutter preferences. */
internal class FitnessTimerStore(private val context: Context) {
    private val preferences = context.getSharedPreferences("verifin_fitness_timer", Context.MODE_PRIVATE)

    fun read(): JSONObject? = preferences.getString("session", null)?.let(::JSONObject)

    fun save(session: JSONObject) {
        check(preferences.edit().putString("session", session.toString()).commit()) {
            "Could not persist fitness session"
        }
    }

    fun bootCount(): Int = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)

    fun timeline(session: JSONObject): FitnessTimeline {
        val steps = session.getJSONArray("steps")
        return FitnessTimeline(
            List(steps.length()) { steps.getJSONObject(it).getLong("seconds") * 1000 },
            session.getInt("index"), session.getString("status"),
            session.getLong("deadlineMs"), session.getLong("remainingMs"),
        )
    }

    fun checkpoint(session: JSONObject, timeline: FitnessTimeline) {
        session.put("index", timeline.index)
            .put("status", timeline.status)
            .put("deadlineMs", timeline.deadlineMs)
            .put("remainingMs", timeline.remaining(SystemClock.elapsedRealtime()))
            .put("bootCount", bootCount())
        save(session)
    }

    /** Reboot/force stop cannot silently restart an old workout. Restore as paused. */
    fun interrupted(session: JSONObject): JSONObject {
        val t = timeline(session)
        if (t.status == "running") {
            t.status = "paused"
            t.deadlineMs = 0
            session.put("interrupted", true)
            checkpoint(session, t)
        }
        return session
    }
}
