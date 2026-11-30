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

/**
 * What Connector shares with PLANR, on the phone. PLANR is offline like XPENC;
 * Connector is the one that sits between them.
 *
 * - `call("dues")`: XPENC's upcoming dues — cash reminders, bills, card bills,
 *   money lent or borrowed — as XPENC last handed them over
 *   (`XpencProvider.call("dues")`, kept in `xpenc/dues.json`). `json` is null
 *   while XPENC isn't sharing them. PLANR turns each into a reminder.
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
    override fun onCreate(): Boolean = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        val context = context ?: return null
        if (method != "dues") return null
        if (!callerIsPlanr(context)) throw SecurityException("Only PLANR may read this.")
        val file = File(File(context.filesDir, "xpenc"), XpencProvider.DUES)
        // XPENC gone: its last list would go stale in PLANR forever.
        if (!installed(context, XPENC_PACKAGE)) file.delete()
        return Bundle().apply { putString("json", file.takeIf { it.exists() }?.readText()) }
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
        /** Keep in step with `Conectr.AUTHORITY` in PLANR. */
        private const val AUTHORITY = "com.yash.xpenc.conectr.planr"
        private const val PLANR_PACKAGE = "com.exosynk.planr"
        private const val XPENC_PACKAGE = "com.yash.xpenc"
        private const val PIN_PREFS = "planr_pin"
        private const val KEY_CERTS = "certs"
        private const val KEY_INSTALLED_AT = "installedAt"

        /**
         * SHA-256 of each certificate PLANR is signed with — read off each
         * published APK with `apksigner verify --print-certs`.
         *
         * TODO before PLANR's official release (5 Dec 2026): add the
         * permanent ExoSynk Labs key's digest, plus the Play build's (Play
         * Console → App integrity → App signing key certificate). PLANR up to
         * 0.5.2 was signed with a throwaway CI debug key, so there's nothing
         * to list from it. Listed keys are always trusted; any other
         * signature falls back to the first-use pin ([matchesPin]), so the
         * sync works before this list is filled in.
         */
        private val PLANR_CERTS = emptySet<String>()

        /** Tells PLANR, if it's watching, that XPENC's dues changed. */
        fun notifyChanged(context: Context) {
            context.contentResolver.notifyChange(Uri.parse("content://$AUTHORITY"), null)
        }
    }
}
