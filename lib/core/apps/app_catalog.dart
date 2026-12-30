import 'sync_app.dart';

/// An app Connector works with. Listed on the Connections tab and, once
/// it's on this phone or connected, on the Dashboard.
class LinkedApp {
  const LinkedApp({
    required this.id,
    required this.name,
    required this.tagline,
    required this.packageName,
    this.syncApp,
    this.download,
  });

  final String id;
  final String name;
  final String tagline;

  /// Null for an app the user added: Connector knows only its name.
  final String? packageName;

  /// What Connector backs up for it. Null for an app that only passes
  /// things to the others through Connector (see `AppFlows`).
  final SyncApp? syncApp;

  /// Where to get it; null while it isn't released.
  final String? download;

  /// Its own launcher icon; null for an app the user added.
  String? get icon => syncApp?.isAdded ?? false ? null : 'assets/apps/$id.png';
}

/// Every app that has Connector's side built in. An app belongs here once
/// it talks to Connector, not before: its row must lead somewhere.
class AppCatalog {
  static final xpenc = LinkedApp(
    id: 'xpenc',
    name: 'XPENC',
    tagline: 'Offline money manager',
    packageName: SyncApp.xpenc.packageName,
    syncApp: SyncApp.xpenc,
    download: 'https://github.com/PATILYASHH/XPENC/releases/latest',
  );

  static final planr = LinkedApp(
    id: 'planr',
    name: 'PLANR',
    tagline: 'Offline day planner',
    packageName: SyncApp.planr.packageName,
    syncApp: SyncApp.planr,
    download: 'https://github.com/PATILYASHH/PLANR/releases/latest',
  );

  static final fitns = LinkedApp(
    id: 'fitns',
    name: 'FITNS',
    tagline: 'Offline workouts, food and steps',
    packageName: SyncApp.fitns.packageName,
    syncApp: SyncApp.fitns,
    download: 'https://github.com/Parthmagdum/FITNS/releases/latest',
  );

  static const exomaps = LinkedApp(
    id: 'exomaps',
    name: 'ExoMaps',
    tagline: 'Offline maps, places and trips',
    packageName: 'com.exosynk.exomaps',
  );

  /// Called NFCC until 1.8, and still under that name everywhere the two
  /// apps meet: its package, `NfccProvider`, `filesDir/nfcc/`.
  static const orbtr = LinkedApp(
    id: 'orbtr',
    name: 'ORBTR',
    tagline: 'NFC tags that log for you',
    packageName: 'com.nfccontrol.nfcc_mobile',
    download: 'https://github.com/PATILYASHH/ORBTR/releases/latest',
  );

  static final all = [xpenc, planr, fitns, exomaps, orbtr];

  /// [app] as it's listed: one of [all], or the user's own.
  static LinkedApp of(SyncApp app) => app.isAdded
      ? LinkedApp(
          id: app.id,
          name: app.name,
          tagline: 'Added by you',
          packageName: null,
          syncApp: app,
        )
      : all.firstWhere((a) => a.syncApp == app);

  /// These pass things to the other apps through Connector.
  static final passingOn = [
    for (final a in all)
      if (a.syncApp == null) a,
  ];
}
