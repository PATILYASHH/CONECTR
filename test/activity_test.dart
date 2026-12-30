import 'package:conectr/core/apps/app_catalog.dart';
import 'package:conectr/features/connections/xpenc_status.dart';
import 'package:conectr/features/dashboard/activity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 27, 12);
  AppAndStatus app(
    LinkedApp app,
    StatusTone tone, [
    String title = 'Up to date',
    Duration ago = const Duration(minutes: 5),
  ]) => (
    app: app,
    status: XpencStatus(
      tone: tone,
      icon: Icons.sync,
      title: title,
      detail: '',
      lastBackup: tone == StatusTone.off ? null : now.subtract(ago),
    ),
  );
  final xpenc = AppCatalog.xpenc;
  final planr = AppCatalog.planr;
  final fitns = AppCatalog.fitns;

  test('all well says so, with the newest backup', () {
    final a = Activity.of(
      [
        app(xpenc, StatusTone.ok, 'Up to date', const Duration(hours: 3)),
        app(planr, StatusTone.ok),
        app(fitns, StatusTone.off, 'Not connected'),
      ],
      requests: 0,
      now: now,
    );
    expect(a.kind, ActivityKind.quiet);
    expect(a.text, 'All backed up');
    expect(a.when, '5 min ago');
    expect(a.app, isNull);
  });

  test('trouble comes before people, people before apps', () {
    final apps = [
      app(xpenc, StatusTone.attention, 'Ready to import'),
      app(planr, StatusTone.problem, 'Backup paused'),
      app(fitns, StatusTone.busy, 'Syncing…'),
    ];
    final all = Activity.of(apps, requests: 2);
    expect(all.kind, ActivityKind.problem);
    expect(all.text, 'PLANR: backup paused');
    expect(all.app, planr);
    expect(all.more, 2);

    final people = Activity.of([apps[0], apps[2]], requests: 2);
    expect(people.text, '2 friend requests');
    expect(people.app, isNull);
    expect(people.more, 1);

    final waiting = Activity.of([apps[0], apps[2]], requests: 0);
    expect(waiting.kind, ActivityKind.waiting);
    expect(waiting.text, 'XPENC: ready to import');
    expect(waiting.app, xpenc);
    expect(waiting.more, 0);
  });

  test('never claims all is backed up while it is still working', () {
    final a = Activity.of([
      app(xpenc, StatusTone.ok),
      app(planr, StatusTone.busy, 'Syncing…'),
    ], requests: 0);
    expect(a.text, 'Syncing…');
  });

  test('nothing connected', () {
    final a = Activity.of([
      app(xpenc, StatusTone.off, 'Not connected'),
    ], requests: 0);
    expect(a.kind, ActivityKind.empty);
  });
}
