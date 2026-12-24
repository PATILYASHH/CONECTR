package com.yash.xpenc.conectr

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Opens XPENC after a pull (see xpenc_launcher.dart). Only packages
        // listed under <queries> in the manifest are visible here.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "conectr/apps")
            .setMethodCallHandler { call, result ->
                val launch = (call.arguments as? String)
                    ?.let { packageManager.getLaunchIntentForPackage(it) }
                when (call.method) {
                    "isInstalled" -> result.success(launch != null)
                    "launch" -> {
                        if (launch != null) startActivity(launch)
                        result.success(launch != null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Accept and Reject on an AI suggestion's notification (see
        // ai_actions.dart): Accept opens XPENC, PLANR, ExoMaps or FITNS on that
        // suggestion with a one-time token. Reject never opens anything (Dart
        // answers it).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "conectr/ai")
            .setMethodCallHandler { call, result ->
                val app = call.argument<String>("app")
                val pkg = when (app) {
                    "xpenc" -> "com.yash.xpenc"
                    "planr" -> "com.exosynk.planr"
                    "exomaps" -> ExomapsProvider.EXOMAPS_PACKAGE
                    "fitns" -> FitnsProvider.FITNS_PACKAGE
                    else -> null
                }
                val id = call.argument<String>("id")
                val launch = pkg?.let { packageManager.getLaunchIntentForPackage(it) }
                when (call.method) {
                    "open", "accept" -> {
                        if (launch == null || app == null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        if (call.method == "accept" && id != null) {
                            val token = AiHandoff.issueAcceptToken(applicationContext, app, id)
                            if (token == null) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            launch.putExtra(AiHandoff.EXTRA_ACCEPT, id).putExtra(AiHandoff.EXTRA_TOKEN, token)
                        } else {
                            launch.putExtra(AiHandoff.EXTRA_OPEN, true)
                        }
                        launch.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(launch)
                        // Back to where the user was, not CONECTR.
                        moveTaskToBack(true)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // The friends list XPENC may read (see friends_cache.dart and
        // XpencProvider).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "conectr/friends_cache")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "publish" -> {
                        XpencProvider.publish(applicationContext, call.arguments as String)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
