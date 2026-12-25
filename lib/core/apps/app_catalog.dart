import 'package:flutter/material.dart';

import 'sync_app.dart';

/// An offline-first app Connector can be the online half of.
class LinkedApp {
  const LinkedApp({
    required this.id,
    required this.name,
    required this.tagline,
    required this.icon,
    required this.available,
    this.syncApp,
  });

  /// What Connector backs up for it; null while it's on the way.
  final SyncApp? syncApp;

  final String id;
  final String name;
  final String tagline;
  final IconData icon;

  /// False while the app is still on the way — shown as "Coming soon".
  final bool available;
}

class AppCatalog {
  static const xpenc = LinkedApp(
    id: 'xpenc',
    name: 'XPENC',
    tagline: 'Offline money manager',
    icon: Icons.account_balance_wallet_outlined,
    available: true,
    syncApp: SyncApp.xpenc,
  );

  static const fitns = LinkedApp(
    id: 'fitns',
    name: 'FITNS',
    tagline: 'Workouts and food · gets walks and rides from ExoMaps',
    icon: Icons.fitness_center,
    available: true,
    syncApp: SyncApp.fitns,
  );

  static const planr = LinkedApp(
    id: 'planr',
    name: 'PLANR',
    tagline: 'Planner · gets XPENC dues as reminders',
    icon: Icons.event_note_outlined,
    available: true,
    syncApp: SyncApp.planr,
  );

  static const all = [xpenc, planr, fitns];
  static final available = [
    for (final a in all)
      if (a.available) a,
  ];
  static final comingSoon = [
    for (final a in all)
      if (!a.available) a,
  ];
}
