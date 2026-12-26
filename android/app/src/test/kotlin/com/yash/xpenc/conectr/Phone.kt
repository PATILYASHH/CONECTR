package com.yash.xpenc.conectr

import android.app.Application
import android.content.ComponentName
import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.ProviderInfo
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import java.util.concurrent.CopyOnWriteArrayList
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

/** A phone with CONECTR on it, and the apps a test installs. */
class Phone {
    val app: Application = RuntimeEnvironment.getApplication()

    init {
        // The certificates of the other apps are looked at in released builds only.
        app.applicationInfo.flags = app.applicationInfo.flags or ApplicationInfo.FLAG_DEBUGGABLE
    }

    fun has(app: String) {
        shadowOf(this.app.packageManager).installPackage(PackageInfo().apply { packageName = app })
    }

    fun lost(app: String) {
        shadowOf(this.app.packageManager).removePackage(app)
    }

    /** What CONECTR's provider answers when [caller] calls it. */
    inline fun <reified P : ContentProvider> ask(authority: String, caller: String, method: String, arg: String?): Bundle? {
        val provider = Robolectric.buildContentProvider(P::class.java).create(authority).get()
        shadowOf(provider).setCallingPackage(caller)
        return provider.call(method, arg, null)
    }

    /** PLANR's door for news, and what it is woken for. [open] is what PLANR does then. */
    fun planrsDoor(of: String = "com.exosynk.planr", open: () -> Unit = {}): MutableList<String?> {
        noDoor()
        shadowOf(app.packageManager).addOrUpdateProvider(
            ProviderInfo().apply {
                packageName = of
                name = Door::class.java.name
                authority = AUTHORITY
                exported = true
            },
        )
        val door = Robolectric.buildContentProvider(Door::class.java).create(AUTHORITY).get()
        door.open = open
        return door.woken
    }

    /** A PLANR from before it could be woken, or none. */
    fun noDoor() {
        app.packageManager.resolveContentProvider(AUTHORITY, 0)?.let {
            shadowOf(app.packageManager).removeProvider(ComponentName(it.packageName, it.name))
        }
    }

    class Door : ContentProvider() {
        val woken = CopyOnWriteArrayList<String?>()
        var open: () -> Unit = {}

        override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
            if (method != "wake") return null
            woken += arg
            open()
            return Bundle().apply { putBoolean("ok", true) }
        }

        override fun onCreate() = true
        override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
        override fun getType(uri: Uri): String? = null
        override fun insert(uri: Uri, values: ContentValues?): Uri? = null
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
        override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
    }

    private companion object {
        const val AUTHORITY = "com.exosynk.planr.wake"
    }
}
