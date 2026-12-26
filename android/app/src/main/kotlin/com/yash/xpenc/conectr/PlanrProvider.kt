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
 * What Connector shares with PLANR, on the phone. PLANR is offline like XPENC;
 * Connector is the one that sits between them.
 *
 * - `call("dues")`: XPENC's upcoming dues — cash reminders, bills, card bills,
 *   money lent or borrowed — as XPENC last handed them over
 *   (`XpencProvider.call("dues")`, kept in `xpenc/dues.json`). `json` is null
 *   while XPENC isn't sharing them. PLANR turns each into a reminder.
 * - `call("pendingBackup")`: `planr/inbox.json` — the backup pulled from
 *   another phone waiting for PLANR, and which file this phone's data is
 *   built on (`inboxFor` in `xpenc_inbox.dart`; the same shape as XPENC's).
 * - `openFile(…/pending-backup)`: that backup itself, read-only.
 * - `call("confirmImport", sha, {at})`: PLANR took it in — [sha] its git
 *   blob sha, `at` when. Kept in `planr/imported.json` for the next sync to
 *   apply, which counts it only for the very file waiting
 *   (`BackupSyncService.applyXpencImport`).
 * - `call("aiSnapshot" | "aiRequests" | "aiAnswer" | "aiSync")`: CONECTR for
 *   AI — PLANR's snapshot for AI apps and their suggestions ([AiHandoff]);
 *   suggestions changing is announced on `content://…planr/ai`.
 * - `call("watch", json)` and `call("places")`: what PLANR's routines wait
 *   for, and what ExoMaps says about it ([PlaceNews]).
 * - Changes: `notifyChange(content://com.yash.xpenc.conectr.planr)`, watched
 *   by PLANR while it runs.
 *
 * Answers only PLANR: the caller must be `com.exosynk.planr`, signed by one of
 * [PLANR_CERTS] — or, until those are known, by the certificate the PLANR
 * install first seen here was signed with (trust on first use, pinned until
 * PLANR is reinstalled). A debuggable Connector build skips the check, so it
 * works with a locally built PLANR.
 */
class PlanrProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        context?.let { AiHandoff.watch(it.applicationContext, "planr", AUTHORITY) }
        return true
    }

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        val context = context ?: return null
        if (method !in METHODS && method !in AiHandoff.METHODS) return null
        if (!callerIsPlanr(context)) throw SecurityException("Only PLANR may read this.")
        if (method in AiHandoff.METHODS) return AiHandoff.call(context, "planr", method, arg, extras)
        if (method == "places") return PlaceNews.forPlanr(context)
        if (method == "watch") return Bundle().apply { putBoolean("ok", PlaceNews.setWatch(context, arg)) }
        if (method == "pendingBackup") {
            return Bundle().apply {
                putString("json", planrFile(context, INBOX).takeIf { it.exists() }?.readText())
            }
        }
        if (method == "confirmImport") {
            return Bundle().apply { putBoolean("ok", recordImport(context, arg, extras?.getLong("at") ?: 0L)) }
        }
        val file = File(File(context.filesDir, "xpenc"), XpencProvider.DUES)
        // XPENC gone: its last list would go stale in PLANR forever.
        if (!installed(context, XPENC_PACKAGE)) file.delete()
        return Bundle().apply { putString("json", file.takeIf { it.exists() }?.readText()) }
    }

    /** The pulled backup, read-only, for PLANR alone. */
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        val context = context ?: return null
        if (uri.path != "/pending-backup" || mode != "r") throw FileNotFoundException(uri.toString())
        if (!callerIsPlanr(context)) throw SecurityException("Only PLANR may read this.")
        val file = planrFile(context, PENDING)
        if (!file.exists()) throw FileNotFoundException("No backup waiting.")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    private fun planrFile(context: Context, name: String) = File(File(context.filesDir, "planr"), name)

    /** Written like `XpencProvider.confirmImport`: `{"sha": …, "at": ms}`. */
    private fun recordImport(context: Context, sha: String?, at: Long): Boolean {
        if (sha == null || !SHA.matches(sha) || at <= 0L) return false
        val dir = File(context.filesDir, "planr").apply { mkdirs() }
        val record = File(dir, IMPORTED)
        val temp = File(record.path + ".tmp")
        temp.writeText(JSONObject().put("sha", sha).put("at", at).toString())
        if (!temp.renameTo(record)) {
            record.delete()
            if (!temp.renameTo(record)) return false
        }
        return true
    }

    private fun callerIsPlanr(context: Context): Boolean {
        if (callingPackage != PLANR_PACKAGE) return false
        val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (debuggable) return true
        val digests = XpencProvider.certDigests(context.packageManager, PLANR_PACKAGE)
        if (digests.isEmpty()) return false
        if (digests.any { it in PLANR_CERTS }) return true
        return matchesPin(context, digests)
    }

    /**
     * Trust on first use. Only one app can hold PLANR's package name, so the
     * first one to ask is pinned with its certificates and the time it was
     * installed. A later caller must match the pin; a different signature
     * is trusted only after PLANR was uninstalled and installed again (a new
     * install time) — say, moving from a GitHub build to Play.
     */
    @Synchronized
    private fun matchesPin(context: Context, digests: List<String>): Boolean {
        val installedAt = try {
            context.packageManager.getPackageInfo(PLANR_PACKAGE, 0).firstInstallTime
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

    private fun installed(context: Context, pkg: String): Boolean = try {
        context.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    // Read-only, and only through call().
    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun getType(uri: Uri): String? =
        if (uri.path == "/pending-backup") "application/json" else null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    companion object {
        /** Keep in step with `Conectr.AUTHORITY` in PLANR. */
        private const val AUTHORITY = "com.yash.xpenc.conectr.planr"
        internal const val PLANR_PACKAGE = "com.exosynk.planr"
        private val METHODS = setOf("dues", "pendingBackup", "confirmImport", "places", "watch")

        // Written by `FileXpencInbox` (dir `planr`), in filesDir.
        private const val INBOX = "inbox.json"
        private const val PENDING = "pending_backup.json"
        private const val IMPORTED = "imported.json"
        private val SHA = Regex("^[0-9a-f]{40}$")
        private const val XPENC_PACKAGE = "com.yash.xpenc"
        private const val PIN_PREFS = "planr_pin"
        private const val KEY_CERTS = "certs"
        private const val KEY_INSTALLED_AT = "installedAt"

        /**
         * SHA-256 of each certificate PLANR is signed with — read off each
         * published APK with `apksigner verify --print-certs`:
         * the ExoSynk Labs release key, from PLANR 0.7.0 (GitHub Releases).
         * TODO: add the Play build's (Play Console → App integrity → App
         * signing key certificate) and F-Droid's once PLANR is there. Any
         * other signature falls back to the first-use pin ([matchesPin]).
         */
        private val PLANR_CERTS = setOf(
            "f88cab92b854477a74f0f91a78a4f5ff325d7ffbd21ead5e6d511ee8dbb566f2",
        )

        /** Tells PLANR, if it's watching, that XPENC's dues changed. */
        fun notifyChanged(context: Context) {
            context.contentResolver.notifyChange(Uri.parse("content://$AUTHORITY"), null)
        }
    }
}
