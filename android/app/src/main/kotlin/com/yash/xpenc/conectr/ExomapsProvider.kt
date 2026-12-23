package com.yash.xpenc.conectr

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Bundle

/**
 * ExoMaps' way in: CONECTR for AI only (no backups yet). ExoMaps hands over
 * its snapshot of saved places and location alarms (`exomaps-ai`, never
 * live location) and reads, answers and confirms AI suggestions, exactly as
 * PLANR does through [PlanrProvider]. Files live in `filesDir/exomaps/ai/`
 * ([AiHandoff]); changed suggestions are announced on `content://…exomaps/ai`.
 *
 * Answers only ExoMaps: the caller must be `com.exosynk.exomaps`, signed by
 * one of [EXOMAPS_CERTS] or, until those are known, by the certificate the
 * first ExoMaps install to ask was signed with (pinned until a reinstall).
 * A debuggable CONECTR build skips the check.
 */
class ExomapsProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        context?.let { AiHandoff.watch(it.applicationContext, APP, AUTHORITY) }
        return true
    }

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        val context = context ?: return null
        if (method !in AiHandoff.METHODS) return null
        if (!callerIsExomaps(context)) throw SecurityException("Only ExoMaps may read this.")
        return AiHandoff.call(context, APP, method, arg, extras)
    }

    private fun callerIsExomaps(context: Context): Boolean {
        if (callingPackage != EXOMAPS_PACKAGE) return false
        val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (debuggable) return true
        val digests = XpencProvider.certDigests(context.packageManager, EXOMAPS_PACKAGE)
        if (digests.isEmpty()) return false
        if (digests.any { it in EXOMAPS_CERTS }) return true
        return matchesPin(context, digests)
    }

    /** Trust on first use, as [PlanrProvider.matchesPin]. */
    @Synchronized
    private fun matchesPin(context: Context, digests: List<String>): Boolean {
        val installedAt = try {
            context.packageManager.getPackageInfo(EXOMAPS_PACKAGE, 0).firstInstallTime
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
        /** The folder under filesDir and the `app` on the server. */
        const val APP = "exomaps"

        /** Keep in step with `MainActivity.AUTHORITY` in ExoMaps. */
        private const val AUTHORITY = "com.yash.xpenc.conectr.exomaps"
        const val EXOMAPS_PACKAGE = "com.exosynk.exomaps"
        private const val PIN_PREFS = "exomaps_pin"
        private const val KEY_CERTS = "certs"
        private const val KEY_INSTALLED_AT = "installedAt"

        /**
         * SHA-256 of ExoMaps' release signing certificate(s), from
         * `apksigner verify --print-certs` on the first signed release.
         * TODO: fill in once ExoMaps has a release key; until then the
         * first-use pin applies.
         */
        private val EXOMAPS_CERTS = emptySet<String>()
    }
}
