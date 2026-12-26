package com.yash.xpenc.conectr

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * PLANR does some of what AI apps suggest without asking, so it hears of new
 * suggestions even while it's closed. The Dart sync writes them.
 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [36])
class PlanrIsWokenTest {
    private val phone = Phone()
    private val woken = phone.run {
        has("com.exosynk.planr")
        planrsDoor()
    }

    private fun id(n: Int) = "00000000-0000-0000-0000-00000000000$n"

    private fun wait(app: String, vararg ids: Int): List<String?> {
        val dir = File(phone.app.filesDir, "$app/ai").apply { mkdirs() }
        File(dir, "requests.json").writeText(
            JSONObject().put("syncedAt", System.nanoTime())
                .put("requests", JSONArray(ids.map { JSONObject().put("id", id(it)) })).toString(),
        )
        woken.clear()
        AiHandoff.changed(phone.app, app, "com.yash.xpenc.conectr.$app")
        return woken.toList()
    }

    @Test
    fun onlyBySomethingNew() {
        assertEquals("nothing waits", emptyList<String>(), wait("planr"))
        assertEquals(listOf("ai"), wait("planr", 1))
        assertEquals("still the same", emptyList<String>(), wait("planr", 1))
        assertEquals("one more", listOf("ai"), wait("planr", 1, 2))
        assertEquals("one was answered", emptyList<String>(), wait("planr", 2))
        assertEquals(listOf("ai"), wait("planr", 2, 3))
        assertEquals(emptyList<String>(), wait("planr"))
    }

    @Test
    fun onlyByItsOwn() {
        assertEquals(emptyList<String>(), wait("xpenc", 1))
        assertEquals(emptyList<String>(), wait("fitns", 2))
    }

    /** It is on the way to the server, so nobody has to do it any more. */
    @Test
    fun notByWhatItAnswered() {
        File(phone.app.filesDir, "planr/ai/answers").mkdirs()
        File(phone.app.filesDir, "planr/ai/answers/0000000000001-000001-${id(1)}.json").writeText("{}")
        assertEquals(emptyList<String>(), wait("planr", 1))
        assertEquals(listOf("ai"), wait("planr", 1, 2))
    }

    /** Another app could take the name of PLANR's door while PLANR isn't there. */
    @Test
    fun nobodyElseIsWoken() {
        val bad = phone.planrsDoor(of = "com.bad.app")
        wait("planr", 1)
        assertEquals(emptyList<String>(), bad.toList())
    }

    @Test
    fun anOldPlanrHasNoDoor() {
        phone.noDoor()
        assertEquals(emptyList<String>(), wait("planr", 1))
    }
}
