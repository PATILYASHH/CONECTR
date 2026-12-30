import 'dart:convert';

import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/backup_destination.dart';
import 'package:conectr/core/backup/backup_folder_service.dart';
import 'package:conectr/core/backup/backup_stores.dart';
import 'package:conectr/core/storage/secure_store.dart';
import 'package:conectr/core/xpenc/xpenc_inbox.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saf_util/saf_util_platform_interface.dart' show SafDocumentFile;

/// Apps the user adds themselves: any app that writes backup files into a
/// folder.
void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  SafDocumentFile file(
    String name,
    int modified, {
    int length = 10,
    bool isDir = false,
  }) => SafDocumentFile(
    uri: name,
    name: name,
    isDir: isDir,
    length: length,
    lastModified: modified,
  );

  group('an added app', () {
    test('is the same app on every phone it is added on by that name', () {
      final here = SyncApp.added('Aegis');
      final there = SyncApp.added('  aegis ');
      expect(there, here);
      expect(there.hashCode, here.hashCode);
      expect(there.id, here.id);
      expect(there.repoPath, here.repoPath);
      expect(here.repoPath, 'AEGIS BACKUP/backup');
      expect(SyncApp.added('Loop Habits'), isNot(here));
    });

    test('keeps its name as typed, without stray spaces', () {
      expect(SyncApp.added('  Loop   Habits ').name, 'Loop Habits');
    });

    test('has an id that is safe in a file name and a Drive tag, whatever '
        'the script', () {
      for (final name in ['Aegis', 'पैसे', 'K-9 Mail', "Bob's (beta)"]) {
        expect(SyncApp.added(name).id, matches(RegExp(r'^app-[0-9a-f]{12}$')));
      }
      expect(SyncApp.added('My App').id, isNot(SyncApp.added('My-App').id));
    });

    test('never shares a notification with another app', () {
      final slots = {
        for (final app in SyncApp.values) app.notificationSlot,
        SyncApp.added('Aegis').notificationSlot,
        SyncApp.added('Signal').notificationSlot,
      };
      expect(slots, hasLength(5));
      expect([for (final a in SyncApp.values) a.notificationSlot], [0, 1, 2]);
    });
  });

  test('the apps in words are the apps there are', () {
    for (final app in SyncApp.values) {
      expect(SyncApp.valuesInWords, contains(app.name));
    }
    expect(SyncApp.valuesInWords.split(RegExp(', | and ')), hasLength(3));
  });

  group('a name', () {
    test('that works', () {
      for (final name in ['Aegis', 'K-9 Mail', 'पैसे', 'Notes+', '2FAS']) {
        expect(SyncApp.nameError(name, const []), isNull, reason: name);
      }
    });

    test('that is missing, too long or not a folder name is refused', () {
      expect(SyncApp.nameError('  ', const []), isNotNull);
      expect(SyncApp.nameError('a' * 30, const []), isNull);
      expect(SyncApp.nameError('a' * 31, const []), contains('30'));
      for (final name in ['a/b', r'a\b', '../x', '.hidden', 'a:b', 'a\nb/']) {
        expect(SyncApp.nameError(name, const []), isNotNull, reason: name);
      }
    });

    test('Connector already has is refused', () {
      expect(SyncApp.nameError('xpenc', const []), contains('XPENC'));
      final aegis = SyncApp.added('Aegis');
      expect(SyncApp.nameError('AEGIS', [aegis]), contains('Aegis'));
    });
  });

  group('the newest backup in the folder', () {
    final aegis = SyncApp.added('Aegis');

    test('is the newest file, whatever it is called', () {
      final newest = BackupFolderService.newestBackup([
        file('aegis-export-1.json', 100),
        file('vault.aes', 300),
        file('aegis-export-2.json', 200),
      ], aegis);
      expect(newest?.name, 'vault.aes');
    });

    test('is never a folder, a hidden, empty or half-written file', () {
      final newest = BackupFolderService.newestBackup([
        file('old', 900, isDir: true),
        file('.nomedia', 800),
        file('.pending-1767-vault.aes', 790),
        file('vault.aes.tmp', 700),
        file('vault.aes.part', 690),
        file('vault.aes.crdownload', 680),
        file('empty.zip', 600, length: 0),
        file('vault.aes', 100),
      ], aegis);
      expect(newest?.name, 'vault.aes');
    });

    test('is never the one Connector brought from another phone', () {
      final pulled = aegis.pulledFileFor('aegis-export-2.json');
      expect(pulled, 'CONNECTOR Aegis.json');
      final newest = BackupFolderService.newestBackup([
        file(pulled, 900),
        // Android's name for a second one.
        file('CONNECTOR Aegis (1).json', 800),
        file('aegis-export-1.json', 100),
      ], aegis);
      expect(newest?.name, 'aegis-export-1.json');
      expect(
        BackupFolderService.newestBackup([file(pulled, 900)], aegis),
        isNull,
      );
    });

    test("of Connector's own apps still goes by their names only", () {
      final newest = BackupFolderService.newestBackup([
        file('xpenc_backup.json', 900),
        file('holiday.json', 800),
        file('241026XPENCEBACKUP (1).json', 200),
        file('231026XPENCEBACKUP.json', 100),
      ], SyncApp.xpenc);
      expect(newest?.name, '241026XPENCEBACKUP (1).json');
    });
  });

  test('a pulled file keeps the kind of file it was', () {
    final app = SyncApp.added('Aegis');
    expect(app.pulledFileFor('vault.aes'), 'CONNECTOR Aegis.aes');
    expect(app.pulledFileFor('all.tar.gz'), 'CONNECTOR Aegis.tar.gz');
    expect(app.pulledFileFor('2026.12.01.zip'), 'CONNECTOR Aegis.zip');
    expect(app.pulledFileFor('backup'), 'CONNECTOR Aegis');
    expect(app.pulledFileFor(null), 'CONNECTOR Aegis');
    // The name comes from the cloud: it can't lead anywhere else.
    expect(app.pulledFileFor('x.js/../../y'), 'CONNECTOR Aegis');
    expect(
      SyncApp.xpenc.pulledFileFor('241026XPENCEBACKUP.json'),
      'xpenc_backup.json',
    );
  });

  group('the phone remembers', () {
    final aegis = SyncApp.added('Aegis');
    final signal = SyncApp.added('Signal');

    test('added apps, after its own', () async {
      final store = SecureStore();
      expect(await store.getApps(), SyncApp.values);
      await store.addApp(aegis);
      await store.addApp(signal);
      await store.addApp(aegis);
      expect(await store.getAddedApps(), [aegis, signal]);
      expect(await store.getApps(), [...SyncApp.values, aegis, signal]);
    });

    test('nothing of an app that was removed', () async {
      final store = SecureStore();
      await store.addApp(aegis);
      await store.addApp(signal);
      await store.setBackupFolderUri('tree', app: aegis);
      await store.setDriveAppFolderId(aegis, 'folder');
      await store.updateSyncState((s) => s.baseVersionId = 'v1', app: aegis);
      await store.setBackupFolderUri('signal-tree', app: signal);

      await store.removeApp(aegis);

      expect(await store.getAddedApps(), [signal]);
      expect(await store.getBackupFolderUri(app: aegis), isNull);
      expect(await store.getDriveAppFolderId(aegis), isNull);
      expect((await store.getSyncState(app: aegis)).baseVersionId, isNull);
      expect(await store.getBackupFolderUri(app: signal), 'signal-tree');
    });

    test('the apps, but not where they were synced, on a switch of '
        'destination', () async {
      final store = SecureStore();
      await store.addApp(aegis);
      await store.setBackupFolderUri('tree', app: aegis);
      await store.setDriveAppFolderId(aegis, 'folder');
      await store.updateSyncState((s) => s.baseVersionId = 'v1', app: aegis);

      await store.forgetDestination();

      expect(await store.getAddedApps(), [aegis]);
      expect(await store.getBackupFolderUri(app: aegis), 'tree');
      expect(await store.getDriveAppFolderId(aegis), isNull);
      expect((await store.getSyncState(app: aegis)).baseVersionId, isNull);
    });

    test('none after signing out', () async {
      final store = SecureStore();
      await store.addApp(aegis);
      await store.clearAll();
      expect(await store.getApps(), SyncApp.values);
    });

    test('its own apps even when the list is unreadable', () async {
      for (final broken in ['{', '{"a":1}', '[1,{"x":2},{"name":"a/b"}]']) {
        FlutterSecureStorage.setMockInitialValues({'added_apps': broken});
        expect(await SecureStore().getApps(), SyncApp.values, reason: broken);
      }
      FlutterSecureStorage.setMockInitialValues({
        'added_apps': jsonEncode([
          {'name': 'Aegis', 'from': 'a later version'},
        ]),
      });
      expect(await SecureStore().getAddedApps(), [aegis]);
    });
  });

  test(
    'ExoCloud takes no added apps, and auto-sync leaves them alone',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'exocloud_key': base64Encode(List.filled(32, 1)),
      });
      final store = SecureStore();
      final aegis = SyncApp.added('Aegis');
      final backups = backupStoreFor(
        BackupDestination.exoCloud,
        store,
        app: aegis,
      );
      expect(await backups.isConnected(), isFalse);
      await expectLater(
        backups.latest(),
        throwsA(predicate((e) => '$e'.contains('Google Drive or GitHub'))),
      );
      expect(aegis.worksWith(BackupDestination.exoCloud), isFalse);
      expect(aegis.worksWith(BackupDestination.googleDrive), isTrue);
      expect(aegis.worksWith(BackupDestination.github), isTrue);
      expect(SyncApp.xpenc.worksWith(BackupDestination.exoCloud), isTrue);
    },
  );

  test('nothing is left in the inbox for an app that never reads it', () {
    expect(inboxFor(SyncApp.added('Aegis')), isNull);
    expect(inboxFor(SyncApp.xpenc), isNotNull);
  });
}
