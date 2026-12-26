package com.yash.xpenc.conectr

import android.content.Context
import android.net.Uri

/**
 * How CONECTR wakes PLANR, which is closed most of the time and never online:
 * a knock says that there is something new, and PLANR reads it from
 * [PlanrProvider] by itself. An older PLANR has no door and hears of it the
 * next time it opens.
 */
internal object PlanrDoor {
    /** Keep in step with `WakeProvider` in PLANR. */
    private const val AUTHORITY = "com.exosynk.planr.wake"

    /**
     * [what] is new: `places` ([PlaceNews]) or `ai` ([AiHandoff]). PLANR may
     * read it before this returns, so call it without holding a lock.
     */
    fun knock(context: Context, what: String) {
        val door = context.packageManager.resolveContentProvider(AUTHORITY, 0) ?: return
        if (door.packageName != PlanrProvider.PLANR_PACKAGE) return
        // PLANR may be stopped or in the middle of an update: it isn't lost, only later.
        runCatching { context.contentResolver.call(Uri.parse("content://$AUTHORITY"), "wake", what, null) }
    }
}
