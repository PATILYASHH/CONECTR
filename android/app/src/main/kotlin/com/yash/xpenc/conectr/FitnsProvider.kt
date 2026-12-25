package com.yash.xpenc.conectr

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileNotFoundException
import org.json.JSONObject

/**
 * What CONECTR shares with FITNS, on the phone. FITNS is offline like XPENC
 * and PLANR, and has no INTERNET permission either.
 *
 * - `call("pendingBackup")`: `fitns/inbox.json` — the backup pulled from
 *   another phone waiting for FITNS (`inboxFor` in `xpenc_inbox.dart`; the
 *   same shape as XPENC's). FITNS shows it and restores it only on a yes.
 * - `openFile(…/pending-backup)`: that backup itself, read-only.
 * - `call("confirmImport", sha, {at})`: FITNS restored it — [sha] its git
 *   blob sha, `at` when. Kept in `fitns/imported.json` for the next sync to
 *   apply, which counts it only for the very file waiting.
 * - `openFile(…/trips)`: the walks and rides ExoMaps shares with FITNS, as it
 *   last handed them over ([ExomapsProvider], `call("trips")`). They pass
 *   through on the phone and are never uploaded.
 * - `call("aiSnapshot" | "aiRequests" | "aiAnswer" | "aiSync" |
 *   "aiConfirmAccept")`: CONECTR for AI — FITNS's summary for AI apps and
 *   their suggestions ([AiHandoff]); suggestions changing is announced on
 *   `content://…fitns/ai`.
 *
 * Answers only FITNS: the caller must be `com.trakvrs.fitns`, signed by one
 * of [FITNS_CERTS] or, for a build signed with another key, by the
 * certificate the FITNS install first seen here was signed with (pinned until
 * FITNS is reinstalled). A debuggable CONECTR build skips the check, so it
 * works with a locally built FITNS.
 */
class FitnsProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        context?.let { AiHandoff.watch(it.applicationContext, APP, AUTHORITY) }
        return true
    }

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        val context = context ?: return null
        if (method !in METHODS && method !in AiHandoff.METHODS) return null
        if (!callerIsFitns(context)) throw SecurityException("Only FITNS may read this.")
        return when (method) {
            "pendingBackup" -> Bundle().apply {
                putString("json", fitnsFile(context, INBOX).takeIf { it.exists() }?.readText())
            }
            "confirmImport" -> Bundle().apply {
                putBoolean("ok", recordImport(context, arg, extras?.getLong("at") ?: 0L))
            }
            else -> AiHandoff.call(context, APP, method, arg, extras)
        }
    }

    /** The pulled backup or ExoMaps' trips, read-only, for FITNS alone. */
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        val context = context ?: return null
        if (mode != "r") throw FileNotFoundException(uri.toString())
        val file = when (uri.path) {
            "/pending-backup" -> fitnsFile(context, PENDING)
            "/trips" -> ExomapsProvider.tripsFile(context)
            else -> throw FileNotFoundException(uri.toString())
        }
        if (!callerIsFitns(context)) throw SecurityException("Only FITNS may read this.")
        // ExoMaps gone: so are the trips it shared.
        if (uri.path == "/trips" && !ExomapsProvider.installed(context)) file.delete()
        if (!file.exists()) throw FileNotFoundException("Nothing there.")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    private fun fitnsFile(context: Context, name: String) = File(File(context.filesDir, APP), name)

    /** Written like `PlanrProvider.recordImport`: `{"sha": …, "at": ms}`. */
    private fun recordImport(context: Context, sha: String?, at: Long): Boolean {
        if (sha == null || !SHA.matches(sha) || at <= 0L) return false
        val record = fitnsFile(context, IMPORTED)
        record.parentFile?.mkdirs()
        val temp = File(record.path + ".tmp")
        temp.writeText(JSONObject().put("sha", sha).put("at", at).toString())
        if (!temp.renameTo(record)) {
            record.delete()
            if (!temp.renameTo(record)) return false
        }
        return true
    }

    private fun callerIsFitns(context: Context): Boolean {
        if (callingPackage != FITNS_PACKAGE) return false
        val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (debuggable) return true
        val digests = XpencProvider.certDigests(context.packageManager, FITNS_PACKAGE)
        if (digests.isEmpty()) return false
        if (digests.any { it in FITNS_CERTS }) return true
        return matchesPin(context, digests)
    }

    /** Trust on first use, as [PlanrProvider.matchesPin]. */
    @Synchronized
    private fun matchesPin(context: Context, digests: List<String>): Boolean {
        val installedAt = try {
            context.packageManager.getPackageInfo(FITNS_PACKAGE, 0).firstInstallTime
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

    // Read-only, and only through call() and openFile().
    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun getType(uri: Uri): String? = when (uri.path) {
        "/pending-backup", "/trips" -> "application/json"
        else -> null
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    companion object {
        /** The folder under filesDir and the `app` on the server. */
        const val APP = "fitns"

        /** Keep in step with `ConectrBridge.AUTHORITY` in FITNS. */
        private const val AUTHORITY = "com.yash.xpenc.conectr.fitns"
        const val FITNS_PACKAGE = "com.trakvrs.fitns"
        private val METHODS = setOf("pendingBackup", "confirmImport")

        // Written by `FileXpencInbox` (dir `fitns`), in filesDir.
        private const val INBOX = "inbox.json"
        private const val PENDING = "pending_backup.json"
        private const val IMPORTED = "imported.json"
        private val SHA = Regex("^[0-9a-f]{40}$")
        private const val PIN_PREFS = "fitns_pin"
        private const val KEY_CERTS = "certs"
        private const val KEY_INSTALLED_AT = "installedAt"

        /**
         * SHA-256 of each certificate FITNS is signed with: the release key of
         * the APKs on FITNS's GitHub Releases, read off v1.0.0.
         * TODO: add the Play build's (Play Console → App integrity → App
         * signing key certificate) and F-Droid's. Any other signature falls
         * back to the first-use pin ([matchesPin]).
         */
        private val FITNS_CERTS = setOf(
            "9a7e4649b48782c4e99e9ebc2e0059d5e73820b12c827101c63df206bf12a9a2",
        )
    }
}
