package com.yash.xpenc.conectr

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import java.io.File
import java.text.NumberFormat
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Currency
import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * NFCC's way in: an NFC tag that logs an expense in XPENC, or food or water
 * in FITNS, through CONECTR.
 *
 * A tap in NFCC becomes the same kind of suggestion an AI app makes
 * (`ai_requests`, see docs/superpowers/specs/2026-12-23-ai-mcp-design.md):
 * XPENC or FITNS shows it and applies it only when the user accepts. NFCC
 * never writes into either app and never sees their data beyond what it needs
 * to set a tag up.
 *
 * - `call("status")`: `json` — whether XPENC and FITNS share with CONECTR,
 *   XPENC's accounts and categories (from the AI snapshot XPENC handed over),
 *   and how many taps wait to go out.
 * - `call("propose", json)`: one log from a tap — `{app, action, payload,
 *   label}` with `app`/`action` one of xpenc/add_transaction,
 *   fitns/add_food, fitns/add_water. Checked here as the MCP server checks
 *   an AI app's, then kept in `nfcc/outbox/` for the next AI sync
 *   (`ai_sync.dart`) to send. Answers `ok`, and `id` or `error`.
 * - `call("sync")`: run the AI sync now.
 *
 * Answers only NFCC: the caller must be `com.nfccontrol.nfcc_mobile`. NFCC's
 * builds are signed by whoever builds them (CI, F-Droid), so the first
 * certificate seen is pinned until NFCC is reinstalled, as the other
 * providers do for builds they don't know. A debuggable CONECTR build skips
 * the check.
 */
class NfccProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        val context = context ?: return null
        if (method !in METHODS) return null
        if (!callerIsNfcc(context)) throw SecurityException("Only NFCC may use this.")
        return when (method) {
            "status" -> Bundle().apply { putString("json", status(context).toString()) }
            "propose" -> propose(context, arg)
            "sync" -> Bundle().apply {
                AiHandoff.enqueueSync(context)
                putBoolean("ok", true)
            }
            else -> null
        }
    }

    // ── status ──────────────────────────────────────────────────────────────

    private fun status(context: Context): JSONObject {
        val xpenc = snapshot(context, "xpenc")
        val fitns = snapshot(context, "fitns")
        val out = JSONObject()
            .put("version", 1)
            .put("queued", outbox(context).list()?.count { it.endsWith(".json") } ?: 0)
        signedIn(context)?.let { out.put("signedIn", it) }

        val x = JSONObject()
            .put("installed", installed(context, XPENC_PACKAGE))
            .put("sharing", xpenc != null)
            .put("canSuggest", xpenc != null && tapsAllowed(xpenc))
        if (xpenc != null) {
            x.put("currency", xpenc.optString("currency", "INR"))
            val accounts = JSONArray()
            xpenc.optJSONArray("accounts")?.let { list ->
                for (i in 0 until list.length()) {
                    val a = list.optJSONObject(i) ?: continue
                    accounts.put(
                        JSONObject()
                            .put("id", a.optLong("id"))
                            .put("name", a.optString("name"))
                            .put("type", a.optString("type"))
                            .put("currency", a.optString("currency", xpenc.optString("currency", "INR"))),
                    )
                }
            }
            val categories = JSONArray()
            xpenc.optJSONArray("categories")?.let { list ->
                for (i in 0 until list.length()) {
                    val c = list.optJSONObject(i) ?: continue
                    categories.put(
                        JSONObject()
                            .put("id", c.optLong("id"))
                            .put("name", c.optString("name"))
                            .put("kind", c.optString("kind"))
                            .put("parent", if (c.isNull("parent")) JSONObject.NULL else c.optLong("parent")),
                    )
                }
            }
            x.put("accounts", accounts).put("categories", categories)
        }
        out.put("xpenc", x)
        out.put(
            "fitns",
            JSONObject()
                .put("installed", installed(context, FitnsProvider.FITNS_PACKAGE))
                .put("sharing", fitns != null),
        )
        return out
    }

    /** Whether the last AI sync found CONECTR signed in; null before any. */
    private fun signedIn(context: Context): Boolean? {
        var newest: Pair<Long, Boolean>? = null
        for (app in listOf("xpenc", "fitns", "planr", "exomaps")) {
            val f = File(File(File(context.filesDir, app), "ai"), "requests.json")
            if (!f.exists()) continue
            val o = runCatching { JSONObject(f.readText()) }.getOrNull() ?: continue
            if (!o.has("signedIn")) continue
            val at = o.optLong("syncedAt")
            if (newest == null || at > newest.first) newest = at to o.optBoolean("signedIn")
        }
        return newest?.second
    }

    // ── propose ─────────────────────────────────────────────────────────────

    private fun propose(context: Context, arg: String?): Bundle {
        val result = Bundle()
        fun fail(why: String): Bundle = result.apply {
            putBoolean("ok", false)
            putString("error", why)
        }
        if (arg == null || arg.length > MAX_ARG) return fail("Nothing to log.")
        val o = try {
            JSONObject(arg)
        } catch (e: JSONException) {
            return fail("NFCC sent something CONECTR can't read.")
        }
        val app = o.optString("app")
        val action = o.optString("action")
        val payload = o.optJSONObject("payload") ?: return fail("Nothing to log.")
        val label = o.optString("label").trim().take(40).ifEmpty { null }

        val outbox = outbox(context).apply { mkdirs() }
        if ((outbox.list()?.count { it.endsWith(".json") } ?: 0) >= MAX_QUEUED) {
            return fail("$MAX_QUEUED taps are already waiting to go out. Open CONECTR once you're online.")
        }

        val checked: Pair<JSONObject, String> = try {
            when ("$app/$action") {
                "xpenc/add_transaction" -> checkTransaction(context, payload)
                "fitns/add_food" -> checkFood(context, payload)
                "fitns/add_water" -> checkWater(context, payload)
                else -> return fail("CONECTR can't log $action in $app.")
            }
        } catch (e: Refused) {
            return fail(e.message ?: "Refused.")
        }
        val (clean, summary) = checked
        val id = UUID.randomUUID().toString()
        val item = JSONObject()
            .put("id", id)
            .put("app", app)
            .put("action", action)
            .put("payload", clean)
            .put("summary", (if (label != null) "$summary · NFC tag \"$label\"" else "$summary · NFC tag").take(300))
            .put("at", System.currentTimeMillis())
        val name = String.format(
            Locale.ROOT, "%013d-%06d-%s.json",
            System.currentTimeMillis(), sequence.incrementAndGet() % 1_000_000, id,
        )
        if (!writeAtomically(File(outbox, name), item.toString())) return fail("CONECTR couldn't save it.")
        AiHandoff.enqueueSync(context)
        return result.apply {
            putBoolean("ok", true)
            putString("id", id)
            putString("summary", item.getString("summary"))
        }
    }

    private class Refused(message: String) : Exception(message)

    /** As `checkTransaction` in the `mcp` function: expense or income only. */
    private fun checkTransaction(context: Context, p: JSONObject): Pair<JSONObject, String> {
        val s = snapshot(context, "xpenc")
            ?: throw Refused("Turn on \"Share with AI apps\" in XPENC first.")
        if (!tapsAllowed(s)) {
            throw Refused("Turn on ORBTR in XPENC first: Settings, CONECTR.")
        }
        val type = p.optString("type")
        if (type != "expense" && type != "income") throw Refused("A tag logs an expense or an income.")
        val amount = wholeNumber(p, "amount") ?: throw Refused("The amount is missing.")
        if (amount <= 0 || amount > MAX_AMOUNT) throw Refused("The amount must be above zero.")
        val date = p.optString("date").ifEmpty { LocalDate.now().toString() }
        if (!isDay(date)) throw Refused("The date must look like 2026-12-26.")
        val accountId = wholeNumber(p, "accountId") ?: throw Refused("Pick an XPENC account for this tag.")

        val accounts = s.optJSONArray("accounts") ?: JSONArray()
        var account: JSONObject? = null
        for (i in 0 until accounts.length()) {
            val a = accounts.optJSONObject(i) ?: continue
            if (a.optLong("id") == accountId) account = a
        }
        if (account == null) throw Refused("That account isn't in XPENC any more. Pick it again in NFCC.")

        val categoryId = wholeNumber(p, "categoryId")
        var category: JSONObject? = null
        if (categoryId != null) {
            val categories = s.optJSONArray("categories") ?: JSONArray()
            for (i in 0 until categories.length()) {
                val c = categories.optJSONObject(i) ?: continue
                if (c.optLong("id") == categoryId) category = c
            }
            if (category == null) throw Refused("That category isn't in XPENC any more. Pick it again in NFCC.")
            if (category.optString("kind") != type) {
                throw Refused("\"${category.optString("name")}\" is an ${category.optString("kind")} category.")
            }
        }
        val payee = text(p, "payee", 80)
        val note = text(p, "note", 300)

        val clean = JSONObject()
            .put("type", type)
            .put("amount", amount)
            .put("date", date)
            .put("accountId", accountId)
        if (categoryId != null) clean.put("categoryId", categoryId)
        if (payee != null) clean.put("payee", payee)
        if (note != null) clean.put("note", note)

        val currency = account.optString("currency").ifEmpty { s.optString("currency", "INR") }
        val at = if (payee != null) " at $payee" else ""
        val into = if (category != null) " → ${category.optString("name")}" else ""
        val summary = "Add $type ${money(amount, currency)}$at on ${shortDay(date)}, ${account.optString("name")}$into"
        return clean to summary
    }

    /** As `propose_fitns_food` in the `mcp` function. */
    private fun checkFood(context: Context, p: JSONObject): Pair<JSONObject, String> {
        snapshot(context, "fitns") ?: throw Refused("Turn on sharing with AI apps in FITNS first.")
        val name = text(p, "name", 80) ?: throw Refused("The food needs a name.")
        val kcal = number(p, "kcal") ?: throw Refused("The calories are missing.")
        if (kcal < 0 || kcal > 5000) throw Refused("Calories must be between 0 and 5000.")
        val clean = JSONObject().put("name", name).put("kcal", kcal)
        for ((key, max) in listOf("proteinG" to 500.0, "carbsG" to 1000.0, "fatG" to 500.0)) {
            val v = number(p, key) ?: continue
            if (v < 0 || v > max) throw Refused("$key must be between 0 and ${max.toInt()}.")
            clean.put(key, v)
        }
        val serving = text(p, "serving", 40)
        if (serving != null) clean.put("serving", serving)
        val meal = p.optString("meal")
        if (meal.isNotEmpty()) {
            if (meal !in MEALS) throw Refused("The meal must be breakfast, lunch, dinner or snacks.")
            clean.put("meal", meal)
        }
        val date = p.optString("date")
        if (date.isNotEmpty()) {
            if (!isDay(date)) throw Refused("The date must look like 2026-12-26.")
            clean.put("date", date)
        }
        val what = "Add $name${if (serving != null) " ($serving)" else ""}, ${Math.round(kcal)} kcal"
        val where = if (meal.isNotEmpty()) ", to $meal" else ""
        val day = if (date.isNotEmpty()) " on ${shortDay(date)}" else ""
        return clean to "$what$where$day"
    }

    /** As `propose_fitns_water` in the `mcp` function. */
    private fun checkWater(context: Context, p: JSONObject): Pair<JSONObject, String> {
        snapshot(context, "fitns") ?: throw Refused("Turn on sharing with AI apps in FITNS first.")
        val ml = wholeNumber(p, "ml") ?: throw Refused("How much water?")
        if (ml < 10 || ml > 5000) throw Refused("Water must be between 10 and 5000 ml.")
        return JSONObject().put("ml", ml) to "Add $ml ml of water"
    }

    // ── helpers ─────────────────────────────────────────────────────────────

    private fun snapshot(context: Context, app: String): JSONObject? {
        val f = File(File(File(context.filesDir, app), "ai"), "snapshot.json")
        if (!f.exists()) return null
        return runCatching { JSONObject(f.readText()) }.getOrNull()
            ?.takeIf { it.optString("format") == "$app-ai" }
    }

    /** XPENC's own switch for tags; an older one has only the AI apps' one. */
    private fun tapsAllowed(xpenc: JSONObject): Boolean =
        if (xpenc.has("taps")) xpenc.optString("taps") != "off" else xpenc.optBoolean("canSuggest", true)

    private fun outbox(context: Context) = File(File(context.filesDir, "nfcc"), "outbox")

    private fun wholeNumber(o: JSONObject, key: String): Long? {
        if (!o.has(key) || o.isNull(key)) return null
        val v = o.opt(key)
        return when (v) {
            is Int -> v.toLong()
            is Long -> v
            is Double -> if (v == Math.rint(v)) v.toLong() else throw Refused("$key must be a whole number.")
            is String -> v.toLongOrNull() ?: throw Refused("$key must be a whole number.")
            else -> throw Refused("$key must be a whole number.")
        }
    }

    private fun number(o: JSONObject, key: String): Double? {
        if (!o.has(key) || o.isNull(key)) return null
        val v = o.optDouble(key, Double.NaN)
        if (v.isNaN() || v.isInfinite()) throw Refused("$key must be a number.")
        return v
    }

    private fun text(o: JSONObject, key: String, max: Int): String? {
        if (!o.has(key) || o.isNull(key)) return null
        val s = o.optString(key).trim()
        return if (s.isEmpty()) null else s.take(max)
    }

    private fun isDay(s: String): Boolean {
        if (!DAY.matches(s)) return false
        return try {
            LocalDate.parse(s).toString() == s
        } catch (e: DateTimeParseException) {
            false
        }
    }

    private fun shortDay(s: String): String =
        LocalDate.parse(s).format(DateTimeFormatter.ofPattern("d MMM", Locale.ENGLISH))

    private fun money(minor: Long, currency: String): String {
        val value = minor / 100.0
        return try {
            val f = NumberFormat.getCurrencyInstance(if (currency == "INR") Locale("en", "IN") else Locale.US)
            f.currency = Currency.getInstance(currency)
            val whole = minor % 100 == 0L
            f.minimumFractionDigits = if (whole) 0 else 2
            f.maximumFractionDigits = if (whole) 0 else 2
            f.format(value)
        } catch (e: IllegalArgumentException) {
            String.format(Locale.ROOT, "%s %.2f", currency, value)
        }
    }

    private fun writeAtomically(file: File, text: String): Boolean {
        val temp = File(file.path + ".tmp")
        temp.writeText(text)
        if (temp.renameTo(file)) return true
        file.delete()
        return temp.renameTo(file).also { if (!it) temp.delete() }
    }

    private fun installed(context: Context, pkg: String): Boolean = try {
        context.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    private fun callerIsNfcc(context: Context): Boolean {
        if (callingPackage != NFCC_PACKAGE) return false
        val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (debuggable) return true
        val digests = XpencProvider.certDigests(context.packageManager, NFCC_PACKAGE)
        if (digests.isEmpty()) return false
        return matchesPin(context, digests)
    }

    /** Trust on first use, as [PlanrProvider.matchesPin]. */
    @Synchronized
    private fun matchesPin(context: Context, digests: List<String>): Boolean {
        val installedAt = try {
            context.packageManager.getPackageInfo(NFCC_PACKAGE, 0).firstInstallTime
        } catch (e: PackageManager.NameNotFoundException) {
            return false
        }
        val certs = digests.sorted().joinToString(",")
        val prefs = context.getSharedPreferences(PIN_PREFS, Context.MODE_PRIVATE)
        val pinned = prefs.getString(KEY_CERTS, null)
        if (pinned != null && prefs.getLong(KEY_INSTALLED_AT, -1L) == installedAt) return pinned == certs
        prefs.edit().putString(KEY_CERTS, certs).putLong(KEY_INSTALLED_AT, installedAt).apply()
        return true
    }

    // Only through call().
    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun getType(uri: Uri): String? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    companion object {
        /** Keep in step with `ConectrBridge.kt` in NFCC. */
        const val NFCC_PACKAGE = "com.nfccontrol.nfcc_mobile"
        private const val XPENC_PACKAGE = "com.yash.xpenc"
        private val METHODS = setOf("status", "propose", "sync")
        private val MEALS = setOf("breakfast", "lunch", "dinner", "snacks")
        private val DAY = Regex("^\\d{4}-\\d{2}-\\d{2}$")
        private const val MAX_ARG = 16 * 1024
        private const val MAX_QUEUED = 30
        private const val MAX_AMOUNT = 100_000_000_000L
        private val sequence = AtomicLong()
        private const val PIN_PREFS = "nfcc_pin"
        private const val KEY_CERTS = "certs"
        private const val KEY_INSTALLED_AT = "installedAt"
    }
}
