package com.yash.xpenc.conectr

import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Places on their way from ExoMaps to PLANR, as the two apps call CONECTR. */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [36])
class PlaceNewsTest {
    private val phone = Phone()

    private val names = """{"version":1,"places":[{"id":"p1","name":"Home"},{"id":"p2","name":"Office"}]}"""
    private val asked = """{"version":1,"places":[{"id":"p1","metres":150}],"wifi":["Office"]}"""

    @Before
    fun ready() {
        phone.has(EXOMAPS)
        phone.has(PLANR)
    }

    private fun exomaps(method: String, arg: String? = null) =
        phone.ask<ExomapsProvider>("com.yash.xpenc.conectr.exomaps", EXOMAPS, method, arg)

    private fun planr(method: String, arg: String? = null) =
        phone.ask<PlanrProvider>("com.yash.xpenc.conectr.planr", PLANR, method, arg)

    private fun news(at: Long, there: Boolean? = null, onWifi: Boolean? = null, metres: Int = 150) = JSONObject()
        .put("version", 1).put("at", at)
        .put("places", JSONArray().put(JSONObject().put("id", "p1").put("metres", metres).apply { if (there != null) put("there", there).put("since", 7) }))
        .put("wifi", JSONArray().put(JSONObject().put("name", "Office").apply { if (onWifi != null) put("on", onWifi) }))
        .toString()

    private fun heard(): JSONObject? = planr("places")?.getString("json")?.let(::JSONObject)

    @Test
    fun planrHearsNothingUntilExoMapsSaidYes() {
        assertTrue(planr("watch", asked)!!.getBoolean("ok"))
        assertNull(heard())
        assertFalse("nor may it say where the user is", exomaps("presence", news(1000, there = true))!!.getBoolean("ok"))
        assertNull(heard())
        assertEquals("ExoMaps knows what for", asked, exomaps("watchList")!!.getString("json"))
    }

    @Test
    fun namesAndNewsReachPlanr() {
        assertTrue(exomaps("places", names)!!.getBoolean("ok"))
        assertEquals(names, heard().toString())
        assertNull("PLANR hasn't asked for anything yet", planr("places")!!.getString("watch"))
        planr("watch", asked)
        assertEquals(asked, planr("places")!!.getString("watch"))
        assertTrue(exomaps("presence", news(1000, there = true, onWifi = false))!!.getBoolean("ok"))
        assertEquals(
            """{"places":[{"id":"p1","metres":150,"there":true,"since":7}],"wifi":[{"name":"Office","on":false}],"at":1000}""",
            heard()!!.getJSONObject("news").toString(),
        )
        exomaps("presence", news(2000))
        assertEquals(
            "watched, but not known yet",
            """{"places":[{"id":"p1","metres":150}],"wifi":[{"name":"Office"}],"at":2000}""",
            heard()!!.getJSONObject("news").toString(),
        )
    }

    /** Names and times. No coordinates, and no network that no routine asks for. */
    @Test
    fun nothingElseGetsThrough() {
        exomaps("places", """{"version":1,"me":[19.07,72.87],"places":[{"id":"p1","name":"Home","lat":19.07,"lon":72.87,"address":"12 Hill Road"}]}""")
        planr("watch", asked)
        exomaps(
            "presence",
            """{"version":1,"at":1000,"lat":19.07,"accuracy":12,
                "places":[{"id":"p1","metres":150,"there":true,"since":7,"lat":19.07,"distance":40},
                          {"id":"p1","metres":500,"there":true,"since":7},{"id":"p2","metres":150,"there":false,"since":7}],
                "wifi":[{"name":"Office","on":true,"bssid":"00:11"},{"name":"Neighbour","on":false}]}""",
        )
        assertEquals(
            """{"version":1,"places":[{"id":"p1","name":"Home"}],"news":{"places":[{"id":"p1","metres":150,"there":true,"since":7}],"wifi":[{"name":"Office","on":true}],"at":1000}}""",
            heard().toString(),
        )
    }

    /** "Tell PLANR when I arrive or leave" is turned off. */
    @Test
    fun aNoInExoMapsForgetsEverything() {
        exomaps("places", names)
        planr("watch", asked)
        exomaps("presence", news(1000, there = true))
        assertTrue(exomaps("places", null)!!.getBoolean("ok"))
        assertNull(heard())
        assertFalse(exomaps("presence", news(2000, there = true))!!.getBoolean("ok"))
        exomaps("places", names)
        assertFalse("the old news is gone too", heard()!!.has("news"))
    }

    /** Waking an app costs something, so it happens only when there is something to hear. */
    @Test
    fun planrIsWokenForNewsOnly() {
        val woken = phone.planrsDoor()
        fun wakes(what: String, by: () -> Unit) {
            woken.clear()
            by()
            assertEquals(what, listOf("places"), woken.toList())
        }
        fun sleeps(what: String, by: () -> Unit) {
            woken.clear()
            by()
            assertEquals(what, emptyList<String>(), woken.toList())
        }
        val hour = 3_600_000L
        wakes("a yes") { exomaps("places", names) }
        sleeps("the same names") { exomaps("places", names) }
        sleeps("where the user is, but nobody asked") { exomaps("presence", news(8 * hour, there = true)) }
        sleeps("its own question") { planr("watch", asked) }
        wakes("the first news") { exomaps("presence", news(9 * hour)) }
        wakes("at Home") { exomaps("presence", news(9 * hour + 1, there = true)) }
        sleeps("still at Home") { exomaps("presence", news(10 * hour, there = true)) }
        wakes("left") { exomaps("presence", news(11 * hour, there = false)) }
        wakes("on the network") { exomaps("presence", news(11 * hour, there = false, onWifi = true)) }
        wakes("PLANR had given up on it") { exomaps("presence", news(13 * hour + 1, there = false, onWifi = true)) }
        wakes("the clock was set back") { exomaps("presence", news(12 * hour, there = false, onWifi = true)) }
        wakes("a new name") { exomaps("places", names.replace("Office", "Work")) }
        wakes("a no") { exomaps("places", null) }
        sleeps("a no again") { exomaps("places", null) }
    }

    /** PLANR asks back while CONECTR still knocks. */
    @Test
    fun planrCanReadWhileItIsBeingWoken() {
        planr("watch", asked)
        var read: String? = null
        val other = Executors.newSingleThreadExecutor()
        phone.planrsDoor { read = other.submit<String?> { heard()?.toString() }.get(5, TimeUnit.SECONDS) }
        exomaps("places", names)
        assertEquals(names, read)
        other.shutdown()
    }

    /** Say, while it is being updated. */
    @Test
    fun aPlanrThatFailsStopsNothing() {
        phone.planrsDoor { error("not now") }
        assertTrue(exomaps("places", names)!!.getBoolean("ok"))
        assertEquals(names, heard().toString())
    }

    @Test
    fun exoMapsHearsWhatToLookOutFor() {
        var changes = 0
        phone.app.contentResolver.registerContentObserver(
            Uri.parse("content://com.yash.xpenc.conectr.exomaps/watch"), false,
            object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) { changes++ }
            },
        )
        exomaps("places", names)
        planr("watch", asked)
        exomaps("presence", news(1000, there = true, onWifi = true))
        planr("watch", asked)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals("once for the same list", 1, changes)
        val other = """{"version":1,"places":[],"wifi":["Office"]}"""
        planr("watch", other)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, changes)
        assertEquals(other, exomaps("watchList")!!.getString("json"))
        assertEquals(
            "no routine asks for Home any more, so CONECTR forgets it",
            """{"places":[],"wifi":[{"name":"Office","on":true}],"at":1000}""",
            heard()!!.getJSONObject("news").toString(),
        )
    }

    @Test
    fun whatAnAppSaidGoesWithTheApp() {
        exomaps("places", names)
        planr("watch", asked)
        exomaps("presence", news(1000, there = true))
        phone.lost(EXOMAPS)
        assertNull(heard())
        phone.has(EXOMAPS)
        assertNull("it has to say yes again", heard())
        phone.lost(PLANR)
        assertNull(exomaps("watchList")!!.getString("json"))
        phone.has(PLANR)
        assertNull(planr("places")!!.getString("watch"))
    }

    @Test
    fun nonsenseChangesNothing() {
        exomaps("places", names)
        planr("watch", asked)
        exomaps("presence", news(1000, there = true))
        val before = heard().toString()
        val long = "x".repeat(300_000)
        for (bad in listOf("", "{", "[]", "{}", """{"version":2,"places":[],"wifi":[],"at":5}""", """{"version":1,"places":7,"wifi":7,"at":5}""", """{"version":1,"places":[{"id":"p1","name":"$long"}],"wifi":[],"at":5}""")) {
            assertFalse(bad.take(60), exomaps("places", bad)!!.getBoolean("ok"))
            assertFalse(bad.take(60), exomaps("presence", bad)!!.getBoolean("ok"))
            assertFalse(bad.take(60), planr("watch", bad)!!.getBoolean("ok"))
        }
        assertFalse("when?", exomaps("presence", """{"version":1,"places":[],"wifi":[]}""")!!.getBoolean("ok"))
        assertFalse(exomaps("presence", null)!!.getBoolean("ok"))
        assertFalse(planr("watch", null)!!.getBoolean("ok"))
        assertEquals(before, heard().toString())
        assertEquals(asked, exomaps("watchList")!!.getString("json"))
    }

    @Test
    fun entriesThatMakeNoSenseAreLeftOut() {
        exomaps("places", """{"version":1,"places":[7,null,{"id":"p1"},{"name":"Nowhere"},{"id":"","name":"x"},{"id":"p2","name":"Office"}]}""")
        planr("watch", """{"version":1,"places":[7,{"id":"p1","metres":150},{"id":"p2","metres":150}],"wifi":[7,"Office"]}""")
        exomaps("presence", """{"version":1,"at":5,"places":[7,{"id":"p1","metres":150,"there":"yes","since":7},{"id":"p2"}],"wifi":[null,{"on":true},{"name":"Office","on":1}]}""")
        assertEquals(
            """{"version":1,"places":[{"id":"p2","name":"Office"}],"news":{"places":[{"id":"p1","metres":150}],"wifi":[{"name":"Office"}],"at":5}}""",
            heard().toString(),
        )
    }

    @Test
    fun nobodyElseMayAsk() {
        for (method in listOf("places", "presence", "watchList")) {
            assertThrows(SecurityException::class.java) { phone.ask<ExomapsProvider>("com.yash.xpenc.conectr.exomaps", PLANR, method, null) }
        }
        for (method in listOf("places", "watch")) {
            assertThrows(SecurityException::class.java) { phone.ask<PlanrProvider>("com.yash.xpenc.conectr.planr", EXOMAPS, method, null) }
        }
    }

    private companion object {
        const val EXOMAPS = "com.exosynk.exomaps"
        const val PLANR = "com.exosynk.planr"
    }
}
