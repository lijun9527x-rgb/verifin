package top.talyra42.verifin

/** Pure monotonic timeline. A zero-duration step always waits for explicit completion. */
internal class FitnessTimeline(
    val durationsMs: List<Long>,
    var index: Int = 0,
    var status: String = "running",
    var deadlineMs: Long = 0,
    var remainingMs: Long = durationsMs.firstOrNull() ?: 0,
) {
    init {
        require(durationsMs.isNotEmpty() && durationsMs.size <= 128)
        require(durationsMs.all { it in 0..600_000 })
        require(index in 0..durationsMs.size)
        require(status in setOf("running", "paused", "finished", "stopped"))
    }

    val active get() = status == "running" || status == "paused"
    val timed get() = index < durationsMs.size && durationsMs[index] > 0

    fun remaining(now: Long): Long = when {
        status == "running" && timed -> (deadlineMs - now).coerceAtLeast(0)
        status == "paused" -> remainingMs
        else -> 0
    }

    fun start(now: Long) {
        deadlineMs = if (timed) now + remainingMs else 0
    }

    /** Catch up timed intervals from their original deadlines; never skip a rep step. */
    fun advance(now: Long): Boolean {
        val before = index
        while (status == "running" && timed && now >= deadlineMs) {
            next(deadlineMs)
        }
        return before != index
    }

    fun next(now: Long) {
        if (!active) return
        index++
        if (index >= durationsMs.size) {
            status = "finished"
            deadlineMs = 0
            remainingMs = 0
        } else {
            remainingMs = durationsMs[index]
            deadlineMs = if (status == "running" && timed) now + remainingMs else 0
        }
    }

    fun pause(now: Long) {
        if (status != "running") return
        advance(now)
        if (!active) return
        remainingMs = remaining(now)
        status = "paused"
        deadlineMs = 0
    }

    fun resume(now: Long) {
        if (status != "paused") return
        status = "running"
        start(now)
    }

    fun stop() {
        status = "stopped"
        deadlineMs = 0
        remainingMs = 0
    }
}
