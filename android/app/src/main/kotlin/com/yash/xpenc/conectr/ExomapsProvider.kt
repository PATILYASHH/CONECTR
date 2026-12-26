package com.yash.xpenc.conectr

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.util.JsonReader
import java.io.File
import java.io.IOException

/**
 * ExoMaps' way in (no backups yet):
 *
 * - CONECTR for AI. ExoMaps hands over its snapshot of saved places and
 *   location alarms (`exomaps-ai`, never live location) and reads, answers
 *   and confirms AI suggestions, exactly as PLANR does through
 *   [PlanrProvider]. Files live in `filesDir/exomaps/ai/` ([AiHandoff]);
 *   changed suggestions are announced on `content://…exomaps/ai`.
 * - `call("trips", null, {file})`: the walks and rides ExoMaps shares with
 *   FITNS (`exomaps-trips`: the route, with the speed along it), kept in
 *   `exomaps/trips.json` for [FitnsProvider]. They come as an open file,
 *   because a call's text can't pass 1 MB. No file means the user stopped
 *   sharing them, and CONECTR's copy goes. Never uploaded, and never part of
 *   what AI apps read.
 * - `call("places", json | null)`, `call("presence", json)` and
 *   `call("watchList")`: the names of saved places and whether the user is
 *   there, for the PLANR routines that ask ([PlaceNews]).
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
        if (method !in METHODS && method !in AiHandoff.METHODS) return null
        if (!callerIsExomaps(context)) throw SecurityException("Only ExoMaps may read this.")
        return when (method) {
            "trips" -> Bundle().apply { putBoolean("ok", storeTrips(context, openedFile(extras))) }
            "places" -> Bundle().apply { putBoolean("ok", PlaceNews.setPlaces(context, arg)) }
            "presence" -> Bundle().apply { putBoolean("ok", PlaceNews.setPresence(context, arg)) }
            "watchList" -> Bundle().apply { putString("json", PlaceNews.watchList(context)) }
            else -> AiHandoff.call(context, APP, method, arg, extras)
        }
    }

    private fun openedFile(extras: Bundle?): ParcelFileDescriptor? {
        if (extras == null) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return extras.getParcelable("file", ParcelFileDescriptor::class.java)
        }
        @Suppress("DEPRECATION")
        return extras.getParcelable("file")
    }

    /**
     * Keeps the trips in [opened], or drops CONECTR's copy when it's null.
     * Only a plausible file is kept; FITNS checks every field again.
     */
    @Synchronized
    private fun storeTrips(context: Context, opened: ParcelFileDescriptor?): Boolean {
        val file = tripsFile(context)
        if (opened == null) return !file.exists() || file.delete()
        file.parentFile?.mkdirs()
        val temp = File(file.path + ".tmp")
        val kept = copy(opened, temp) && isTrips(temp) &&
            (temp.renameTo(file) || (file.delete() && temp.renameTo(file)))
        if (!kept) temp.delete()
        return kept
    }

    /** False when it's longer than [MAX_TRIPS_BYTES], or can't be read. */
    private fun copy(from: ParcelFileDescriptor, to: File): Boolean = try {
        ParcelFileDescriptor.AutoCloseInputStream(from).use { input ->
            to.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var size = 0
                var n = input.read(buffer)
                while (n >= 0 && size <= MAX_TRIPS_BYTES) {
                    output.write(buffer, 0, n)
                    size += n
                    n = input.read(buffer)
                }
                size <= MAX_TRIPS_BYTES
            }
        }
    } catch (e: IOException) {
        false
    }

    /**
     * Whole JSON that says it's ExoMaps' trips. Read as a stream: a long
     * history, taken apart in memory all at once, could be too much for it.
     */
    private fun isTrips(file: File): Boolean = try {
        JsonReader(file.bufferedReader()).use { json ->
            var format: String? = null
            json.beginObject()
            while (json.hasNext()) {
                if (json.nextName() == "format") format = json.nextString() else json.skipValue()
            }
            json.endObject()
            format == "exomaps-trips"
        }
    } catch (e: IOException) {
        false
    } catch (e: IllegalStateException) {
        false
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
        internal const val AUTHORITY = "com.yash.xpenc.conectr.exomaps"
        const val EXOMAPS_PACKAGE = "com.exosynk.exomaps"
        private val METHODS = setOf("trips", "places", "presence", "watchList")

        /** Keep in step with `MAX_TRIPS` in FITNS's ConectrBridge. */
        private const val MAX_TRIPS_BYTES = 24 * 1024 * 1024

        /** What ExoMaps last handed over for FITNS, if it's sharing. */
        internal fun tripsFile(context: Context) = File(File(context.filesDir, APP), "trips.json")

        internal fun installed(context: Context): Boolean = try {
            context.packageManager.getPackageInfo(EXOMAPS_PACKAGE, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }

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
