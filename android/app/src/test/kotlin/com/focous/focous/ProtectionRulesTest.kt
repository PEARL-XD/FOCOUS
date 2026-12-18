package com.focous.focous

import java.util.Calendar
import java.util.GregorianCalendar
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ProtectionRulesTest {
    private val plan = JSONObject("""
        {"mode":"hard","limits":[
          {"package":"a","name":"A","minutes":30,"weekendMinutes":60},
          {"package":"b","name":"B","minutes":50,"mode":"reminder","openingPause":true}],
         "sharedBudgets":[{"id":"pair","apps":["a","b"],"name":"Shared","minutes":40}],
         "focusBlocks":[{"id":"sleep","days":[5],"startMinute":1438,"endMinute":3,"apps":["b"]}],
         "otherGoalSteps":[{"id":"write","title":"Write a line","day":"2026-12-11"}]}
    """.trimIndent())

    private fun rules(day: Int = 11, hour: Int = 12, minute: Int = 0) =
        ProtectionRules(plan, GregorianCalendar(2026, Calendar.DECEMBER, day, hour, minute)) { true }

    @Test fun hardDailyAndReminderOverridesRespectSharedSpend() {
        val rules = rules()
        val a = rules.apps.getValue("a")
        val b = rules.apps.getValue("b")
        assertTrue(a.hard)
        assertFalse(b.hard)
        assertTrue(b.openingPause)
        val spend = mapOf("a" to 20 * 60000L, "b" to 20 * 60000L)
        assertTrue(rules.restriction(a, spend)!!.hard)
        assertFalse(rules.restriction(b, spend)!!.hard)
        assertTrue(rules.atBudget(spend))
        assertTrue(rules.usageSummary(a, spend, null, 0).contains("40 min used · 0 min left"))
        assertNull(rules.restriction(a, mapOf("a" to 30 * 60000L - 1)))
        assertTrue(rules.restriction(a, mapOf("a" to 30 * 60000L))!!.hard)
    }

    @Test fun defaultTimeChecksUseContinuousMinutesAndExcludeTimeBehindAShield() {
        val rule = rules().apps.getValue("a")
        val timeline = UsageLedger { _, from, to ->
            val covered = (minOf(to, 40000L) - maxOf(from, 10000L)).coerceAtLeast(0L)
            to - from - covered
        }
        timeline.reset(setOf("a"), 0)
        timeline.resume("a", "Video", 0)
        assertEquals(0, rule.checkpoint(timeline.sample(629999).visitMilliseconds))
        assertEquals(1, rule.checkpoint(timeline.sample(630000).visitMilliseconds))
        assertEquals(2, rule.checkpoint(timeline.sample(1230000).visitMilliseconds))
        assertEquals(0, rule.copy(nudgeMinutes = 0).checkpoint(1230000))
        timeline.pause("a", "Video", 1230000)
        timeline.resume("a", "Video", 1235000)
        val returned = timeline.sample(1235500)
        assertEquals(0, rule.checkpoint(returned.visitMilliseconds))
        assertEquals(1200500L, returned.milliseconds.getValue("a"))
    }

    @Test fun customTimeCheckKeepsTheUnfinishedStepAndTheLiveBalance() {
        val rule = rules().apps.getValue("a").copy(message = "Put the phone down")
        val text = rule.timeCheckMessage(FocusStep("write", "Write the opening", true), "5 min used · 1 min left")
        assertTrue(text.contains("Write the opening"))
        assertTrue(text.contains("5 min used · 1 min left"))
        assertTrue(text.contains("Put the phone down"))
    }

    @Test fun shortOvernightBlockUsesStartDayAndEndsExactlyAtBoundary() {
        assertFalse(rules(11,23,57).scheduledNow)
        assertTrue(rules(11,23,58).scheduledNow)
        val active = rules(12,0,2)
        assertEquals(60, active.apps.getValue("a").minutes)
        assertTrue(active.scheduledNow)
        assertTrue(active.restriction(active.apps.getValue("b"), emptyMap())!!.hard)
        assertFalse(rules(12,0,3).scheduledNow)
        assertFalse(rules(13,0,2).scheduledNow)
    }

    @Test fun taskInAnotherGoalOutranksBudgetAndCompletionRestoresUnderlyingRule() {
        plan.put("taskLock", JSONObject("""{"stepId":"write","apps":["b"]}"""))
        val spend = mapOf("a" to 40 * 60000L)
        val before = rules()
        assertEquals("write", before.lockedStep?.id)
        assertEquals("schedule:task", before.restriction(before.apps.getValue("b"),spend)!!.key)
        plan.getJSONArray("otherGoalSteps").getJSONObject(0).put("done",true)
        val after = rules()
        assertNull(after.lockedStep)
        assertFalse(after.restriction(after.apps.getValue("b"),spend)!!.hard)
    }
}
