package com.yash.xpenc.conectr

import android.content.Context
import android.net.Uri
import android.os.FileObserver
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import dev.fluttercommunity.workmanager.BackgroundWorker
import dev.fluttercommunity.workmanager.buildTaskInputData
import java.io.File
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONException
import org.json.JSONObject

/**
 * CONECTR for AI, on the phone: what XPENC, PLANR, ExoMaps and FITNS share
 * with AI apps, and the changes AI apps propose. Each app's provider
 * ([XpencProvider], [PlanrProvider], [ExomapsProvider], [FitnsProvider])
 * hands its own app's calls here; the Dart side (`ai_sync.dart`) does the
 * network part. Files live in `filesDir/<app>/ai/`:
 *
 * - `snapshot.json`: the app's latest AI snapshot (`call("aiSnapshot", json)`),
 *   or `snapshot.off` once the app stopped sharing (`json` null), which has
 *   the next sync delete the server's copy.
 * - `answers/`: what the user did with each suggestion
 *   (`call("aiAnswer", requestId, {status, result})`), one file each.
 * - `requests.json`: the suggestions waiting for this app, written by the
 *   Dart sync (`call("aiRequests")` reads it). A change is announced on
 *   `content://<authority>/ai`, and PLANR is woken for something new, because
 *   it may do some of it without asking ([PlanrDoor]).
 * - `call("aiSync")`: run the sync now — the app opening, say.
 *
 * Design: docs/superpowers/specs/2026-12-23-ai-mcp-design.md.
 */
object AiHandoff {
    val METHODS = setOf("aiSnapshot", "aiRequests", "aiAnswer", "aiSync", "aiConfirmAccept")

    private const val MAX_SNAPSHOT_BYTES = 2 * 1024 * 1024
    private const val MAX_RESULT_BYTES = 4 * 1024
    private val REQUEST_ID = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
    private val ANSWERS = setOf("applied", "rejected", "failed")
    private val sequence = AtomicLong()

    /** Keep in step with `aiSyncTask` in auto_sync.dart. */
    private const val AI_SYNC_TASK = "connector-ai-sync"

    /** What each app's snapshot says it is. */
    private fun format(app: String) = "$app-ai"

    private fun dir(context: Context, app: String) = File(File(context.filesDir, app), "ai")

    /** One provider call for [app]; null for a method that isn't ours. */
    fun call(context: Context, app: String, method: String, arg: String?, extras: android.os.Bundle?): android.os.Bundle? =
        when (method) {
            "aiSnapshot" -> android.os.Bundle().apply { putBoolean("ok", storeSnapshot(context, app, arg)) }
            "aiRequests" -> android.os.Bundle().apply { putString("json", waitingRequests(context, app)) }
            "aiAnswer" -> android.os.Bundle().apply {
                putBoolean("ok", queueAnswer(context, app, arg, extras?.getString("status"), extras?.getString("result")))
            }
            "aiConfirmAccept" -> android.os.Bundle().apply {
                putBoolean("ok", confirmAccept(context, app, arg, extras?.getString("token")))
            }
            "aiSync" -> android.os.Bundle().apply {
                enqueueSync(context)
                putBoolean("ok", true)
            }
            else -> null
        }

    // ── Accept from the notification ───────────────────────────────────────

    /** Extras CONECTR puts on the app's launch intent; see MainActivity. */
    const val EXTRA_ACCEPT = "com.yash.xpenc.conectr.extra.AI_ACCEPT"
    const val EXTRA_TOKEN = "com.yash.xpenc.conectr.extra.AI_TOKEN"
    const val EXTRA_OPEN = "com.yash.xpenc.conectr.extra.AI_OPEN"
    private const val ACCEPT_TTL_MS = 10 * 60_000L

    /**
     * A one-time token for the user's Accept tap on suggestion [id]. The app
     * hands it back through [confirmAccept] before applying anything, so no
     * other app can accept a suggestion by launching that app itself.
     */
    fun issueAcceptToken(context: Context, app: String, id: String): String? {
        if (!REQUEST_ID.matches(id)) return null
        val dir = File(dir(context, app), "accept").apply { mkdirs() }
        val token = java.util.UUID.randomUUID().toString()
        return if (writeAtomically(File(dir, "$id.token"), token)) token else null
    }

    private fun confirmAccept(context: Context, app: String, id: String?, token: String?): Boolean {
        if (id == null || token == null || !REQUEST_ID.matches(id)) return false
        val file = File(File(dir(context, app), "accept"), "$id.token")
        if (!file.exists()) return false
        val ok = runCatching { file.readText() }.getOrNull() == token &&
            System.currentTimeMillis() - file.lastModified() < ACCEPT_TTL_MS
        file.delete()
        return ok
    }

    /**
     * `requests.json` without the suggestions the user already answered but
     * that haven't reached the server yet, so nothing is applied twice.
     */
    private fun waitingRequests(context: Context, app: String): String? {
        val dir = dir(context, app)
        val text = File(dir, "requests.json").takeIf { it.exists() }?.readText() ?: return null
        val answered = File(dir, "answers").list()
            ?.filter { it.endsWith(".json") }
            // <millis>-<seq>-<uuid>.json; the uuid is the last 36 characters.
            ?.map { it.removeSuffix(".json").takeLast(36) }
            ?.toSet().orEmpty()
        if (answered.isEmpty()) return text
        return try {
            val root = JSONObject(text)
            val list = root.optJSONArray("requests") ?: return text
            val kept = org.json.JSONArray()
            for (i in 0 until list.length()) {
                val r = list.optJSONObject(i) ?: continue
                if (r.optString("id") !in answered) kept.put(r)
            }
            root.put("requests", kept).toString()
        } catch (_: JSONException) {
            null
        }
    }

    /**
     * Keeps [json] as the app's snapshot, or marks sharing off when it's
     * null. Only a plausible snapshot of the app's own format is kept; the
     * server's tools check the rest.
     */
    private fun storeSnapshot(context: Context, app: String, json: String?): Boolean {
        val dir = dir(context, app).apply { mkdirs() }
        val snapshot = File(dir, "snapshot.json")
        val off = File(dir, "snapshot.off")
        if (json == null) {
            snapshot.delete()
            off.writeText(System.currentTimeMillis().toString())
        } else {
            if (json.length > MAX_SNAPSHOT_BYTES) return false
            val ok = try {
                val o = JSONObject(json)
                o.optString("format") == format(app) && o.optInt("version") == 1 && o.optLong("updatedAt") > 0
            } catch (e: JSONException) {
                false
            }
            if (!ok) return false
            if (!writeAtomically(snapshot, json)) return false
            off.delete()
        }
        enqueueSync(context)
        return true
    }

    /** The user accepted, rejected or couldn't apply a suggestion. */
    private fun queueAnswer(context: Context, app: String, id: String?, status: String?, result: String?): Boolean {
        if (id == null || !REQUEST_ID.matches(id) || status !in ANSWERS) return false
        if (result != null) {
            if (result.length > MAX_RESULT_BYTES) return false
            try {
                JSONObject(result)
            } catch (e: JSONException) {
                return false
            }
        }
        val answers = File(dir(context, app), "answers").apply { mkdirs() }
        val name = String.format(
            Locale.ROOT, "%013d-%06d-%s.json",
            System.currentTimeMillis(), sequence.incrementAndGet() % 1_000_000, id,
        )
        val body = JSONObject().put("id", id).put("status", status)
        if (result != null) body.put("result", JSONObject(result))
        if (!writeAtomically(File(answers, name), body.toString())) return false
        enqueueSync(context)
        return true
    }

    internal fun writeAtomically(file: File, text: String): Boolean {
        val temp = File(file.path + ".tmp")
        temp.writeText(text)
        if (temp.renameTo(file)) return true
        file.delete()
        return temp.renameTo(file).also { if (!it) temp.delete() }
    }

    /** One-off run of the Dart AI sync, like `XpencProvider.enqueueSharedSync`. */
    fun enqueueSync(context: Context) {
        val request = OneTimeWorkRequest.Builder(BackgroundWorker::class.java)
            .setInputData(buildTaskInputData(AI_SYNC_TASK, null, null, AI_SYNC_TASK))
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        WorkManager.getInstance(context).enqueueUniqueWork(AI_SYNC_TASK, ExistingWorkPolicy.APPEND_OR_REPLACE, request)
    }

    private const val KNOCK_PREFS = "planr_knock"
    private const val KEY_IDS = "ids"

    private val observers = mutableMapOf<String, FileObserver>()

    /** Tells [app] when its waiting suggestions change, whichever engine wrote them. */
    @Suppress("DEPRECATION")
    @Synchronized
    fun watch(context: Context, app: String, authority: String) {
        if (app in observers) return
        val dir = dir(context, app).apply { mkdirs() }
        observers[app] = object : FileObserver(dir.path, MOVED_TO or CLOSE_WRITE) {
            override fun onEvent(event: Int, path: String?) {
                if (path == "requests.json") changed(context, app, authority)
            }
        }.also { it.startWatching() }
    }

    internal fun changed(context: Context, app: String, authority: String) {
        context.contentResolver.notifyChange(Uri.parse("content://$authority/ai"), null)
        if (app != "planr") return
        // The file is written at every sync, mostly with the same in it.
        val waiting = waitingIds(context, app)
        val prefs = context.getSharedPreferences(KNOCK_PREFS, Context.MODE_PRIVATE)
        val heardOf = prefs.getStringSet(KEY_IDS, null).orEmpty()
        if (waiting != heardOf) prefs.edit().putStringSet(KEY_IDS, waiting).apply()
        if ((waiting - heardOf).isNotEmpty()) PlanrDoor.knock(context, "ai")
    }

    private fun waitingIds(context: Context, app: String): Set<String> = try {
        val list = waitingRequests(context, app)?.let(::JSONObject)?.optJSONArray("requests")
        if (list == null) emptySet() else List(list.length()) { list.optJSONObject(it)?.optString("id").orEmpty() }.toSet()
    } catch (_: JSONException) {
        emptySet()
    }
}
