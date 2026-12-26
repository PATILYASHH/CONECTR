package com.yash.xpenc.conectr

import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import java.io.File
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * Places for PLANR's routines ("when you arrive at Home"), on this phone.
 * ExoMaps knows where the user is and PLANR mustn't, so CONECTR carries names
 * and yes or no between them. Nothing of it is uploaded, and AI apps never
 * get it from here.
 *
 * - PLANR says what its routines wait for, [setWatch]:
 *   `{"version":1,"places":[{"id","metres"}],"wifi":["name"]}`. ExoMaps reads
 *   it, [watchList], and hears of a new one on `content://…exomaps/watch`.
 * - ExoMaps, once the user turned "Tell PLANR when I arrive or leave" on,
 *   says which places there are, [setPlaces]:
 *   `{"version":1,"places":[{"id","name"}]}` (null: turned off again), and
 *   where the user is, [setPresence]: `{"version":1,"at":ms,
 *   "places":[{"id","metres","there","since"}],"wifi":[{"name","on"}]}`.
 *   Without `there` or `on` it's looking, but can't tell yet.
 * - PLANR reads both, [forPlanr], and is woken for news ([PlanrDoor]).
 *
 * Whatever else either app might send stays out: only the fields above are
 * kept, and of the news only what a routine asks for at this moment.
 */
internal object PlaceNews {
    /** PLANR doesn't trust older news (`PlaceNews.kt` there). */
    private const val PLANR_TRUSTS_MS = 120 * 60_000L

    // One answer to PLANR holds all three, and a call between apps about
    // 500,000 characters.
    private const val MAX_NAMES = 200_000
    private const val MAX_NEWS = 50_000
    private const val MAX_WATCH = 100_000

    private fun namesFile(context: Context) = File(File(context.filesDir, ExomapsProvider.APP), "places.json")
    private fun newsFile(context: Context) = File(File(context.filesDir, ExomapsProvider.APP), "presence.json")
    private fun watchFile(context: Context) = File(File(context.filesDir, "planr"), "watch.json")

    // ── ExoMaps ────────────────────────────────────────────────────────────

    /** The user's places by name, or null when they stopped telling PLANR. */
    fun setPlaces(context: Context, json: String?): Boolean {
        val isNew = synchronized(this) {
            val before = kept(namesFile(context))
            if (json == null) {
                if (!forgetPlaces(context)) return false
                before != null
            } else {
                val places = read(json, MAX_NAMES)?.optJSONArray("places") ?: return false
                val names = JSONObject().put("version", 1).put("places", namesOf(places)).toString()
                if (names != before && !keep(namesFile(context), names)) return false
                names != before
            }
        }
        if (isNew) PlanrDoor.knock(context, "places")
        return true
    }

    /**
     * Where the user is, as far as routines ask. False while ExoMaps hasn't
     * said which places there are: it wasn't allowed to, or CONECTR is new
     * on this phone and has to hear them again.
     */
    fun setPresence(context: Context, json: String?): Boolean {
        val isNew = synchronized(this) {
            if (!namesFile(context).exists()) return false
            val said = json?.let { read(it, MAX_NEWS) }?.let(::newsIn) ?: return false
            val news = said.askedFor(watched(context))
            val before = keptNews(context) ?: News(JSONArray(), JSONArray(), news.at)
            if (!keep(newsFile(context), news.toJson().toString())) return false
            !news.saysTheSameAs(before) || news.at < before.at || news.at - before.at > PLANR_TRUSTS_MS
        }
        if (isNew) PlanrDoor.knock(context, "places")
        return true
    }

    /** What to look out for, or null when no PLANR asks. */
    @Synchronized
    fun watchList(context: Context): String? {
        if (!installed(context, PlanrProvider.PLANR_PACKAGE)) watchFile(context).delete()
        return kept(watchFile(context))
    }

    // ── PLANR ──────────────────────────────────────────────────────────────

    /** What PLANR's routines wait for now. Kept as it came: PLANR compares it. */
    fun setWatch(context: Context, json: String?): Boolean {
        val isNew = synchronized(this) {
            val list = json?.let { read(it, MAX_WATCH) } ?: return false
            if (list.optJSONArray("places") == null || list.optJSONArray("wifi") == null) return false
            if (json == kept(watchFile(context))) return true
            if (!keep(watchFile(context), json)) return false
            keptNews(context)?.askedFor(list)?.let { keep(newsFile(context), it.toJson().toString()) }
            true
        }
        if (isNew) context.contentResolver.notifyChange(Uri.parse("content://${ExomapsProvider.AUTHORITY}/watch"), null)
        return true
    }

    /**
     * `json`: the places with their names and, under `news`, where the user
     * is; null while ExoMaps doesn't tell. `watch`: the list last asked for.
     */
    @Synchronized
    fun forPlanr(context: Context): Bundle {
        // ExoMaps gone: what it said last would stay in PLANR forever.
        if (!ExomapsProvider.installed(context)) forgetPlaces(context)
        val json = kept(namesFile(context))?.let(::JSONObject)
        json?.put("news", keptNews(context)?.toJson())
        return Bundle().apply {
            putString("json", json?.toString())
            putString("watch", kept(watchFile(context)))
        }
    }

    // ── What is kept ───────────────────────────────────────────────────────

    private class News(val places: JSONArray, val wifi: JSONArray, val at: Long) {
        fun saysTheSameAs(other: News) =
            places.toString() == other.places.toString() && wifi.toString() == other.wifi.toString()

        /** Only what is on [list]; a routine asks for a place with a distance. */
        fun askedFor(list: JSONObject?): News {
            val asked = list?.optJSONArray("places").objects().map { it.optString("id") to it.optInt("metres") }.toSet()
            val networks = list?.optJSONArray("wifi").entries().toSet()
            return News(
                JSONArray(places.objects().filter { it.optString("id") to it.optInt("metres") in asked }),
                JSONArray(wifi.objects().filter { it.opt("name") in networks }),
                at,
            )
        }

        fun toJson(): JSONObject = JSONObject().put("places", places).put("wifi", wifi).put("at", at)
    }

    private fun keptNews(context: Context): News? = kept(newsFile(context))?.let(::JSONObject)?.let(::newsIn)

    private fun watched(context: Context): JSONObject? = watchList(context)?.let(::JSONObject)

    private fun namesOf(places: JSONArray) = JSONArray(
        places.objects().mapNotNull {
            val id = it.text("id") ?: return@mapNotNull null
            val name = it.text("name") ?: return@mapNotNull null
            JSONObject().put("id", id).put("name", name)
        },
    )

    private fun newsIn(json: JSONObject): News? {
        val at = (json.opt("at") as? Number)?.toLong() ?: return null
        val places = json.optJSONArray("places") ?: return null
        val wifi = json.optJSONArray("wifi") ?: return null
        return News(
            JSONArray(
                places.objects().mapNotNull {
                    val id = it.text("id") ?: return@mapNotNull null
                    val metres = it.opt("metres") as? Number ?: return@mapNotNull null
                    val there = it.opt("there") as? Boolean
                    JSONObject().put("id", id).put("metres", metres.toInt()).put("there", there)
                        .put("since", (it.opt("since") as? Number)?.toLong()?.takeIf { there != null })
                },
            ),
            JSONArray(
                wifi.objects().mapNotNull {
                    val name = it.text("name") ?: return@mapNotNull null
                    JSONObject().put("name", name).put("on", it.opt("on") as? Boolean)
                },
            ),
            at,
        )
    }

    private fun read(json: String, longest: Int): JSONObject? {
        if (json.length > longest) return null
        return try {
            JSONObject(json).takeIf { it.optInt("version") == 1 }
        } catch (e: JSONException) {
            null
        }
    }

    private fun JSONArray?.entries(): List<Any?> = if (this == null) emptyList() else List(length()) { opt(it) }

    private fun JSONArray?.objects(): List<JSONObject> = entries().filterIsInstance<JSONObject>()

    private fun JSONObject.text(key: String): String? = (opt(key) as? String)?.takeIf { it.isNotBlank() }

    private fun kept(file: File): String? = file.takeIf { it.exists() }?.readText()

    private fun keep(file: File, text: String): Boolean {
        file.parentFile?.mkdirs()
        return AiHandoff.writeAtomically(file, text)
    }

    private fun forgetPlaces(context: Context): Boolean =
        listOf(newsFile(context), namesFile(context)).all { !it.exists() || it.delete() }

    private fun installed(context: Context, pkg: String): Boolean = try {
        context.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }
}
