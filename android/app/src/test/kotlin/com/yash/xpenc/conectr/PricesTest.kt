package com.yash.xpenc.conectr

import java.io.IOException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class PricesTest {
    private val nav = """
        Scheme Code;ISIN Div Payout/ ISIN Growth;ISIN Div Reinvestment;Scheme Name;Plan;Option;Net Asset Value;Date

        Open Ended Schemes(Equity Scheme - Flexi Cap Fund)

        PPFAS Mutual Fund

        122639;INF879O01027;-;Parag Parikh Flexi Cap Fund;Direct Plan;Growth Option;95.6431;29-Dec-2026
        122640;INF879O01019;-;Parag Parikh Flexi Cap Fund;Regular Plan;Growth Option;88.1;29-Dec-2026
        100001;INF000000001;-;Parag Old Flexi Fund;Direct Plan;Growth Option;10.5;29-Dec-2019
        100002;-;-;No Price Fund;Direct Plan;Growth Option;N.A.;29-Dec-2026
        100003;INF000000003;-;Six Column Fund - Growth;12.25;28-Dec-2026
    """.trimIndent()

    private val asked = mutableListOf<String>()
    private var clock = 1_800_000_000_000L
    private var answer: (String) -> String = { nav }

    @Before
    fun setUp() {
        Prices.forget()
        Prices.now = { clock }
        Prices.fetch = { url ->
            asked += url
            answer(url)
        }
    }

    private fun prices(vararg codes: String, currency: String = "INR") = JSONObject(
        Prices.call(
            "prices",
            JSONObject()
                .put("currency", currency)
                .put("codes", org.json.JSONArray(codes.toList()))
                .toString(),
        ),
    )

    private fun search(kind: String, query: String): List<String> {
        val reply = JSONObject(
            Prices.call(
                    "priceSearch",
                JSONObject().put("kind", kind).put("query", query).toString(),
            ),
        )
        val list = reply.getJSONArray("results")
        return (0 until list.length()).map { list.getJSONObject(it).getString("code") }
    }

    @Test
    fun `a fund's price and its day, asked of nobody by name`() {
        val quote = prices("amfi:122639", "amfi:100003", "amfi:999").getJSONObject("quotes")
        assertEquals(95.6431, quote.getJSONObject("amfi:122639").getDouble("price"), 0.0)
        assertEquals("2026-12-29", quote.getJSONObject("amfi:122639").getString("asOf"))
        assertEquals(12.25, quote.getJSONObject("amfi:100003").getDouble("price"), 0.0)
        assertFalse(quote.has("amfi:999"))
        assertTrue(asked.none { "122639" in it })
    }

    @Test
    fun `a search and the price after it are one download, a later one is new`() {
        search("amfi", "parag flexi")
        prices("amfi:122639")
        assertEquals(1, asked.size)
        clock += 11 * 60 * 1000L
        answer = { throw IOException("offline") }
        assertEquals("offline", prices("amfi:122639").getString("error"))
    }

    @Test
    fun `an error page is never taken for the list`() {
        answer = { "<html>Sorry</html>" }
        assertEquals("offline", prices("amfi:122639").getString("error"))
        answer = { nav }
        assertTrue(prices("amfi:122639").has("quotes"))
    }

    @Test
    fun `funds are in rupees only`() {
        val reply = prices("amfi:122639", currency = "USD")
        assertEquals(0, reply.getJSONObject("quotes").length())
        assertTrue(asked.isEmpty())
    }

    @Test
    fun `a coin's price, in the user's currency`() {
        answer = { """{"bitcoin":{"inr":4549948,"last_updated_at":1798614783},"odd":{}}""" }
        val quotes = prices("coingecko:bitcoin", "coingecko:odd", "coingecko:a/b?c").getJSONObject("quotes")
        assertEquals(1, quotes.length())
        val quote = quotes.getJSONObject("coingecko:bitcoin")
        assertEquals(4549948.0, quote.getDouble("price"), 0.0)
        assertEquals(1798614783000L, quote.getLong("asOf"))
        assertTrue(asked.single().contains("vs_currencies=inr"))
        assertFalse(asked.single().contains("a%2Fb"))
    }

    @Test
    fun `one source down leaves the other`() {
        answer = { url -> if ("coingecko" in url) throw Prices.Busy() else nav }
        val reply = prices("amfi:122639", "coingecko:bitcoin")
        assertTrue(reply.getJSONObject("quotes").has("amfi:122639"))
        assertEquals("coingecko", reply.getJSONArray("failed").getString(0))
        assertEquals("busy", prices("coingecko:bitcoin").getString("error"))
    }

    @Test
    fun `search finds a fund by its words or ISIN, not one long closed`() {
        assertEquals(listOf("amfi:122639"), search("amfi", "parag flexi direct"))
        assertEquals(listOf("amfi:122640"), search("amfi", "inf879o01019"))
        assertEquals(emptyList<String>(), search("amfi", "p"))
    }

    @Test
    fun `search finds a coin`() {
        answer = { """{"coins":[{"id":"bitcoin","name":"Bitcoin","symbol":"BTC"},{"id":"no/way","name":"x"}]}""" }
        assertEquals(listOf("coingecko:bitcoin"), search("coingecko", "bit coin"))
        assertTrue(asked.single().endsWith("query=bit+coin"))
    }

    @Test
    fun `nonsense is refused, not thrown`() {
        assertEquals("unreadable", JSONObject(Prices.call("prices", "nope")).getString("error"))
        assertEquals("unreadable", JSONObject(Prices.call("prices", null)).getString("error"))
    }
}
