package top.talyra42.verifin

import org.junit.Assert.*
import org.junit.Test

/** Monotonic timing tests; no Flutter clock, wall-clock time or real sleeps. */
class FitnessTimelineTest {
    @Test fun timedExerciseAutomaticallyEntersRestAndThenWaitsForRepetitions() {
        val t = FitnessTimeline(listOf(30_000, 40_000, 0, 40_000))
        t.start(1000)
        assertFalse(t.advance(30_999))
        assertTrue(t.advance(31_000))
        assertEquals(1, t.index)
        assertEquals(40_000L, t.remaining(31_000))
        assertTrue(t.advance(71_000))
        assertEquals(2, t.index)
        assertFalse(t.advance(900_000))
        t.next(900_000)
        assertEquals(40_000L, t.remaining(900_000))
    }

    @Test fun pausePreservesTimeAndResumeReanchorsDeadline() {
        val t = FitnessTimeline(listOf(40_000, 0))
        t.start(1000)
        t.pause(11_000)
        assertEquals(30_000L, t.remaining(999_000))
        assertFalse(t.advance(999_000))
        t.resume(1_000_000)
        assertEquals(1_030_000L, t.deadlineMs)
        t.advance(1_030_000)
        assertEquals(1, t.index)
    }

    @Test fun lateCallbackUsesOriginalBoundariesAndEmitsOnlyCurrentStep() {
        val t = FitnessTimeline(listOf(30_000, 40_000, 0, 40_000))
        t.start(0)
        t.advance(100_000)
        assertEquals(2, t.index)
        assertEquals("running", t.status)
        assertFalse(t.advance(1_000_000))
    }

    @Test fun stopAndFinishDoNotRestartOrAdvance() {
        val t = FitnessTimeline(listOf(0, 1000))
        t.start(0)
        t.next(100)
        t.advance(1100)
        assertEquals("finished", t.status)
        t.next(2000)
        assertEquals(2, t.index)
        val stopped = FitnessTimeline(listOf(1000))
        stopped.start(0)
        stopped.stop()
        assertFalse(stopped.advance(9999))
        stopped.resume(9999)
        assertEquals("stopped", stopped.status)
    }

    @Test fun nativeCheckpointReconstructionPreservesDeadline() {
        val t = FitnessTimeline(listOf(30_000, 40_000, 0))
        t.start(1000)
        t.advance(31_000)
        val restored = FitnessTimeline(t.durationsMs, t.index, t.status, t.deadlineMs, t.remaining(40_000))
        assertEquals(31_000L, restored.remaining(40_000))
        restored.advance(71_000)
        assertEquals(2, restored.index)
    }
}
