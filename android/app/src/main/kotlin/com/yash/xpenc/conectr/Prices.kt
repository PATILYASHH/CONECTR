package com.yash.xpenc.conectr

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * Prices for XPENC's investments, which has no internet of its own:
 *
 * - `call("prices", {"currency": "INR", "codes": ["amfi:122639",
 *   "coingecko:bitcoin"]})` → `{"quotes": {code: {"price", "asOf"}},
 *   "failed": ["coingecko"]}`. `asOf` is a day for a fund (its NAV's), and
 *   milliseconds for a coin. A code nobody knows is just not in there.
 * - `call("priceSearch", {"kind": "amfi" | "coingecko", "query"})` →
 *   `{"results": [{"code", "name", "detail"}]}`.
 *
 * Either answers `{"error": "offline" | "busy"}` when it can't. Runs on the
 * provider's binder thread; XPENC waits off its main thread.
 *
 * Funds: AMFI's own list of every NAV, downloaded whole and searched here,
 * so nobody learns which funds the user holds. Coins: CoinGecko, asked for
 * the coins by name. XPENC sends codes only, never quantities, and nothing
 * it sends is kept.
 */
object Prices {
    val METHODS = setOf("prices", "priceSearch")

    private const val AMFI = "amfi"
    private const val COINGECKO = "coingecko"
    private const val NAV_URL = "https://www.amfiindia.com/spages/NAVAll.txt"
    private const val COINGECKO_URL = "https://api.coingecko.com/api/v3"

    private const val MAX_ARG = 16 * 1024
    private const val MAX_CODES = 100
    private const val MAX_RESULTS = 40
    private const val MAX_BYTES = 10 * 1024 * 1024
    private const val NAV_FRESH_MS = 10 * 60 * 1000L

    private val FUND_ID = Regex("^\\d{1,10}$")
    private val COIN_ID = Regex("^[A-Za-z0-9._-]{1,100}$")
    private val CURRENCY = Regex("^[A-Za-z]{3}$")

    class Busy : IOException("Too many requests")

    /** Reads a URL; swapped out in tests. */
    internal var fetch: (String) -> String = ::download
    internal var now: () -> Long = System::currentTimeMillis

    fun call(method: String, arg: String?): String = try {
        if (arg == null || arg.length > MAX_ARG) throw JSONException("bad request")
        val request = JSONObject(arg)
        val reply = if (method == "prices") quotes(request) else search(request)
        reply.toString()
    } catch (e: Busy) {
        error("busy")
    } catch (e: IOException) {
        error("offline")
    } catch (e: JSONException) {
        error("unreadable")
    }

    private fun error(what: String) = JSONObject().put("error", what).toString()

    private fun quotes(request: JSONObject): JSONObject {
        val currency = request.optString("currency")
        val list = request.optJSONArray("codes") ?: JSONArray()
        val codes = (0 until minOf(list.length(), MAX_CODES)).map { list.optString(it) }
        fun ids(source: String, shape: Regex) = codes
            .filter { it.startsWith("$source:") }
            .map { it.substringAfter(':') }
            .filter { shape.matches(it) }
            .toSet()

        val quotes = JSONObject()
        val failed = JSONArray()
        var problem: IOException? = null
        // One source down is no reason to go without the other.
        fun from(source: String, ids: Set<String>, read: (Set<String>) -> Map<String, JSONObject>) {
            if (ids.isEmpty()) return
            try {
                for ((id, quote) in read(ids)) quotes.put("$source:$id", quote)
            } catch (e: IOException) {
                problem = e
                failed.put(source)
            } catch (e: JSONException) {
                failed.put(source)
            }
        }
        // AMFI's prices are in rupees and nothing else.
        if (currency == "INR") {
            from(AMFI, ids(AMFI, FUND_ID)) { ids ->
                allFunds()
                    .filter { it.id in ids }
                    .associate { it.id to JSONObject().put("price", it.price).put("asOf", it.day) }
            }
        }
        if (CURRENCY.matches(currency)) {
            from(COINGECKO, ids(COINGECKO, COIN_ID)) { ids -> coinPrices(ids, currency.lowercase()) }
        }
        problem?.let { if (quotes.length() == 0) throw it }
        return JSONObject().put("quotes", quotes).put("failed", failed)
    }

    private fun search(request: JSONObject): JSONObject {
        val query = request.optString("query").trim()
        val results = JSONArray()
        if (query.length < 2) return JSONObject().put("results", results)
        if (request.optString("kind") == AMFI) {
            for (f in searchFunds(allFunds(), query)) {
                results.put(
                    JSONObject().put("code", "$AMFI:${f.id}").put("name", f.name).put("detail", f.plan),
                )
            }
        } else {
            val found = JSONObject(fetch("$COINGECKO_URL/search?query=${encode(query)}"))
                .optJSONArray("coins") ?: JSONArray()
            for (i in 0 until minOf(found.length(), MAX_RESULTS)) {
                val coin = found.optJSONObject(i) ?: continue
                val id = coin.optString("id")
                if (!COIN_ID.matches(id)) continue
                results.put(
                    JSONObject()
                        .put("code", "$COINGECKO:$id")
                        .put("name", coin.optString("name"))
                        .put("detail", coin.optString("symbol")),
                )
            }
        }
        return JSONObject().put("results", results)
    }

    // ── Funds ───────────────────────────────────────────────────────────────

    internal data class Fund(
        val id: String,
        val isins: List<String>,
        val name: String,
        val plan: String,
        val price: Double,
        val day: String,
    )

    /**
     * The funds in AMFI's file: `code;ISIN;ISIN;name;plan;option;NAV;date`.
     * It had no plan and option once, so price and date are read from the
     * end. Headings, and funds without a price, are skipped.
     */
    internal fun funds(text: String): Sequence<Fund> = text.lineSequence().mapNotNull { line ->
        val p = line.split(';').map { it.trim() }
        if (p.size < 6 || !FUND_ID.matches(p[0])) return@mapNotNull null
        val price = p[p.size - 2].toDoubleOrNull()?.takeIf { it > 0 && it.isFinite() }
            ?: return@mapNotNull null
        val day = isoDay(p.last()) ?: return@mapNotNull null
        Fund(
            id = p[0],
            isins = p.subList(1, 3).filter { it.length == 12 },
            name = p[3],
            plan = p.subList(4, p.size - 2).filter { it.isNotEmpty() && it != "-" }.joinToString(" · "),
            price = price,
            day = day,
        )
    }

    private val MONTHS = listOf(
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec",
    )

    /** `29-Dec-2026` → `2026-12-29`, whatever the phone's language. */
    private fun isoDay(s: String): String? {
        val m = Regex("^(\\d{1,2})-([A-Za-z]{3})-(\\d{4})$").find(s) ?: return null
        val month = MONTHS.indexOf(m.groupValues[2].lowercase()) + 1
        if (month == 0) return null
        return "${m.groupValues[3]}-${"$month".padStart(2, '0')}-${m.groupValues[1].padStart(2, '0')}"
    }

    /** Every word in the name or plan, or the ISIN; the closest first. */
    internal fun searchFunds(all: List<Fund>, query: String): List<Fund> {
        fun plain(s: String) = s.lowercase().replace(Regex("[^a-z0-9]+"), " ").trim()
        val words = plain(query).split(' ').filter { it.isNotEmpty() }
        if (words.isEmpty()) return emptyList()
        // Funds that closed long ago stay in the file with their last price.
        val newest = all.maxOfOrNull { it.day } ?: return emptyList()
        val year = newest.take(4).toInt()
        val live = all.filter { it.day >= "${year - 1}${newest.drop(4)}" }
        return live
            .filter { f ->
                val text = plain("${f.name} ${f.plan}")
                f.isins.any { it.equals(query.trim(), ignoreCase = true) } || words.all { it in text }
            }
            .sortedWith(compareBy({ it.name.length }, { it.name }, { it.plan }))
            .take(MAX_RESULTS)
    }

    private var list: List<Fund> = emptyList()
    private var listAt = 0L

    /**
     * Every fund with a price. Never written to the phone's storage, which
     * AMFI's terms don't allow; kept in memory for a few minutes, so a
     * search and the price after it are one download.
     */
    @Synchronized
    private fun allFunds(): List<Fund> {
        if (list.isNotEmpty() && now() - listAt in 0 until NAV_FRESH_MS) return list
        val read = funds(fetch(NAV_URL)).toList()
        // An error page isn't a price list.
        if (read.isEmpty()) throw IOException("Not AMFI's list")
        list = read
        listAt = now()
        return read
    }

    /** Between tests. */
    @Synchronized
    internal fun forget() {
        list = emptyList()
    }

    // ── Coins ───────────────────────────────────────────────────────────────

    private fun coinPrices(ids: Set<String>, currency: String): Map<String, JSONObject> {
        val reply = JSONObject(
            fetch(
                "$COINGECKO_URL/simple/price?ids=${encode(ids.sorted().joinToString(","))}" +
                    "&vs_currencies=$currency&include_last_updated_at=true&precision=full",
            ),
        )
        return ids.mapNotNull { id ->
            val coin = reply.optJSONObject(id) ?: return@mapNotNull null
            val price = coin.optDouble(currency)
            if (!(price > 0) || !price.isFinite()) return@mapNotNull null
            val at = coin.optLong("last_updated_at") * 1000
            id to JSONObject().put("price", price).put("asOf", if (at > 0) at else now())
        }.toMap()
    }

    private fun encode(s: String) = URLEncoder.encode(s, "UTF-8")

    private fun download(url: String): String {
        val c = URL(url).openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 10_000
            c.readTimeout = 20_000
            c.setRequestProperty("Accept", "application/json, text/plain")
            when (val status = c.responseCode) {
                200 -> Unit
                429 -> throw Busy()
                else -> throw IOException("HTTP $status")
            }
            val out = java.io.ByteArrayOutputStream()
            c.inputStream.use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    if (out.size() > MAX_BYTES) throw IOException("Too big")
                }
            }
            return out.toString("UTF-8")
        } finally {
            c.disconnect()
        }
    }
}
