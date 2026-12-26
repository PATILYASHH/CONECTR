import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../notifications/app_notifications.dart';
import 'ai_files.dart';
import 'ai_sync.dart';

/// Accept and Reject on an AI suggestion's notification.
///
/// * Accept opens the app on that suggestion with a one-time token
///   (MainActivity, `AiHandoff.issueAcceptToken`). The app applies it with
///   its own checks after confirming the token with CONECTR's provider.
///   CONECTR can't write into their data itself.
/// * Reject is answered here, without opening anything, even when CONECTR
///   isn't running ([aiNotificationBackground]).
abstract final class AiActions {
  static const _channel = MethodChannel('conectr/ai');

  static const acceptAction = 'ai-accept';
  static const rejectAction = 'ai-reject';

  /// What the notification carries: which app, which suggestion.
  static String payload(AiApp app, String id) => 'ai|${app.name}|$id';

  static ({AiApp app, String id})? parse(String? payload) {
    final parts = payload?.split('|');
    if (parts == null || parts.length != 3 || parts[0] != 'ai') return null;
    final app = AiApp.values.asNameMap()[parts[1]];
    if (app == null || parts[2].isEmpty) return null;
    return (app: app, id: parts[2]);
  }

  /// A tap on the notification or one of its buttons. True when it was an
  /// AI suggestion's.
  static Future<bool> handle(NotificationResponse response) async {
    final s = parse(response.payload);
    if (s == null) return false;
    switch (response.actionId) {
      case acceptAction:
        await _launch('accept', s.app, s.id);
      case rejectAction:
        await reject(s.app, s.id);
      default:
        await _launch('open', s.app, s.id);
    }
    return true;
  }

  /// Queues "rejected" and sends it now if CONECTR can.
  static Future<void> reject(AiApp app, String id) async {
    await AiFiles().queueAnswer(app, id, 'rejected');
    await AiSync(
      announce: AppNotifications.aiSuggestion,
      withdraw: AppNotifications.aiSuggestionGone,
    ).run(wait: const Duration(seconds: 10));
  }

  static Future<void> _launch(String method, AiApp app, String id) async {
    try {
      await _channel.invokeMethod<bool>(method, {'app': app.name, 'id': id});
    } on PlatformException {
      // App not installed: nothing to open.
    } on MissingPluginException {
      // Not in the app's isolate.
    }
  }
}

/// Reject tapped while CONECTR wasn't running.
@pragma('vm:entry-point')
Future<void> aiNotificationBackground(NotificationResponse response) async {
  DartPluginRegistrant.ensureInitialized();
  if (response.actionId == AiActions.rejectAction) {
    await AiActions.handle(response);
  }
}
