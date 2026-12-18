package com.focous.focous

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UsageLedgerTest {
    private val ledger = UsageLedger { _, from, until -> until - from }.apply {
        reset(setOf("clock", "other"), 0L)
    }

    @Test fun transientLauncherCannotEndAnOngoingVisit() {
        ledger.resume("clock", "Clock", 0)
        val id = ledger.sample(300000).visit
        ledger.resume("launcher", "Home", 312000)
        ledger.pause("launcher", "Home", 312050)
        ledger.pause("launcher", "Home", 312070)
        val sample = ledger.sample(360050)
        assertEquals("clock", sample.foreground)
        assertEquals(id, sample.visit)
        assertEquals(360000L, sample.visitMilliseconds)
        assertEquals(360000L, sample.milliseconds.getValue("clock"))
    }

    @Test fun appThatActuallyPausedDoesNotReturnAfterLauncher() {
        ledger.resume("clock", "Clock", 0)
        ledger.resume("launcher", "Home", 400)
        ledger.pause("clock", "Clock", 450)
        ledger.pause("launcher", "Home", 600)
        val sample = ledger.sample(800)
        assertNull(sample.foreground)
        assertEquals(400L, sample.milliseconds.getValue("clock"))
    }

    @Test fun lockScreenEndsAllOverlappingVisits() {
        ledger.resume("clock", "Clock", 0)
        val visit = ledger.sample(100).visit
        ledger.resume("other", "Main", 100)
        ledger.screenOff(500)
        assertNull(ledger.sample(510).foreground)
        ledger.resume("clock", "Clock", 550)
        val sample = ledger.sample(650)
        assertNotEquals(visit, sample.visit)
        assertEquals(100L, sample.visitMilliseconds)
        assertEquals(mapOf("other" to 400L, "clock" to 200L), sample.milliseconds)
    }

    @Test fun activityHandoffKeepsVisitWithoutChargingTheGap() {
        ledger.resume("clock", "Clock", 0)
        val id = ledger.sample(100).visit
        ledger.pause("clock", "Clock", 100)
        ledger.resume("clock", "Alarm", 600)
        ledger.pause("clock", "Clock", 620)
        val sample = ledger.sample(700)
        assertEquals(id, sample.visit)
        assertEquals(200L, sample.visitMilliseconds)
    }
}
