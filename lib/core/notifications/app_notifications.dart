import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';

import '../ai/ai_actions.dart';
import '../ai/ai_files.dart';
import '../apps/sync_app.dart';
import '../backup/backup_meta.dart';
import '../shared/shared_entry.dart';

/// The two things worth interrupting someone for: a newer backup arrived
/// from another phone, or backup stopped working. Successful uploads stay
/// silent. Usable from the background job, so it initializes itself.
class AppNotifications {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static const _newBackupId = 1;
  static const _problemId = 2;

  /// Tapping a friend's entry opens XPENC, where it's answered.
  static const openXpencPayload = 'open-xpenc';

  /// Tapping an AI suggestion for PLANR opens PLANR.
  static const openPlanrPayload = 'open-planr';

  static Future<void> _init({
    void Function(NotificationResponse)? onTap,
  }) async {
    if (_ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveNotificationResponse: onTap,
      onDidReceiveBackgroundNotificationResponse: aiNotificationBackground,
    );
    _ready = true;
  }

  /// In the app's `main`: taps on [openXpencPayload] notifications run
  /// [openXpenc] — whether the tap started the app or found it running.
  static Future<void> initForApp({
    required void Function() openXpenc,
    required void Function() openPlanr,
  }) async {
    void open(String? payload) {
      if (payload == openXpencPayload) openXpenc();
      if (payload == openPlanrPayload) openPlanr();
    }

    Future<void> respond(NotificationResponse response) async {
      if (await AiActions.handle(response)) return;
      open(response.payload);
    }

    await _init(onTap: (response) => respond(response).ignore());
    final launch = await _plugin.getNotificationAppLaunchDetails();
    final response = launch?.notificationResponse;
    if ((launch?.didNotificationLaunchApp ?? false) && response != null) {
      await respond(response);
    }
  }

  /// Android 13+ asks once; after that this is a no-op.
  static Future<void> requestPermission() async {
    await _init();
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
  }

  static Future<void> newBackup(
    RemoteBackup remote, {
    SyncApp app = SyncApp.xpenc,
  }) {
    final from = remote.deviceName ?? 'another phone';
    return _show(
      _newBackupId + 10 * app.index,
      'New ${app.name} backup from $from',
      switch (app) {
        SyncApp.xpenc =>
          'Open XPENC to take it in — it does by itself, or asks first if '
              'this phone has changes of its own. Backups from this phone '
              'wait until then.',
        SyncApp.planr =>
          'Open PLANR to take it in — it does by itself, or asks first if '
              'this phone has changes of its own. Backups from this phone '
              'wait until then.',
        // Restoring replaces everything in FITNS, so it never does by itself.
        SyncApp.fitns =>
          'Open FITNS to look at it and restore it. Backups from this phone '
              'wait until then.',
      },
    );
  }

  static Future<void> backupPaused(
    String reason, {
    SyncApp app = SyncApp.xpenc,
  }) {
    return _show(
      _problemId + 10 * app.index,
      '${app.name} backup paused',
      reason,
    );
  }

  /// A friend shared an entry, or changed one, and it waits for an answer.
  static Future<void> sharedEntry(SharedEntry entry, String? fromUsername) {
    final who = fromUsername == null ? 'A friend' : '@$fromUsername';
    final amount = _money(entry.amountMinor, entry.currency);
    // From the friend's side: owed_to is the friend when *I* owe.
    final iOwe = entry.owedTo == entry.createdBy;
    final what = entry.isOpening
        ? 'Opening balance: ${iOwe ? 'you owe' : 'they owe you'} $amount'
        : iOwe
        ? 'You owe $amount'
        : 'They owe you $amount';
    final note = entry.note?.trim();
    return _show(
      // One notification per entry; a later edit replaces it.
      1000 + entry.id.hashCode.abs() % 100000,
      '$who shared an entry',
      '$what${note == null || note.isEmpty ? '' : ' · $note'}. Open XPENC to '
          'accept or reject it.',
      channel: 'friends',
      channelName: 'Friends',
      channelDescription: 'Entries your friends share with you',
      payload: openXpencPayload,
    );
  }

  /// An AI app suggested a change. Accept opens [app] on it, which applies
  /// it; Reject answers it from here. Nothing changes until one is tapped.
  static Future<void> aiSuggestion(AiApp app, String id, String summary) =>
      _show(
        _suggestionId(id),
        'AI suggestion for ${app.label}',
        summary,
        channel: 'ai',
        channelName: 'AI suggestions',
        channelDescription:
            'Changes an AI app like Claude suggests for your apps',
        payload: AiActions.payload(app, id),
        actions: [
          AndroidNotificationAction(
            AiActions.acceptAction,
            'Accept',
            showsUserInterface: true,
          ),
          AndroidNotificationAction(AiActions.rejectAction, 'Reject'),
        ],
      );

  /// It waits no more: answered in the app, or taken back by the AI app.
  static Future<void> aiSuggestionGone(String id) async {
    await _init();
    await _plugin.cancel(id: _suggestionId(id));
  }

  /// One notification per suggestion.
  static int _suggestionId(String id) => 200000 + id.hashCode.abs() % 100000;

  static String _money(int minor, String currency) {
    try {
      return NumberFormat.simpleCurrency(name: currency).format(minor / 100);
    } catch (_) {
      return '$currency ${(minor / 100).toStringAsFixed(2)}';
    }
  }

  static Future<void> _show(
    int id,
    String title,
    String body, {
    String channel = 'backups',
    String channelName = 'Backups',
    String channelDescription =
        'New backups from your other phones, and backup problems',
    String? payload,
    List<AndroidNotificationAction>? actions,
  }) async {
    await _init();
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel,
          channelName,
          channelDescription: channelDescription,
          styleInformation: BigTextStyleInformation(body),
          actions: actions,
        ),
      ),
    );
  }
}
