import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/backup_folder_service.dart';
import 'package:conectr/core/backup/backup_meta.dart';
import 'package:conectr/core/backup/backup_sync_service.dart';
import 'package:conectr/core/backup/sync_failure.dart';
import 'package:conectr/core/backup/git_blob_sha.dart';
import 'package:conectr/core/config/app_config.dart';
import 'package:conectr/core/device/device_identity.dart';
import 'package:conectr/core/github/github_api.dart';
import 'package:conectr/core/github/github_backup_store.dart';
import 'package:conectr/core/github/github_token_refresher.dart';
import 'package:conectr/core/storage/secure_store.dart';
import 'package:conectr/core/xpenc/xpenc_inbox.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saf_util/saf_util_platform_interface.dart' show SafDocumentFile;

/// The whole stale-phone story from the sync review, through the real
/// service: GitHub and the folder are fakes, the rules and state are not.
void main() {
  late _FakeGithub github;
  late _FakeFolder folder;
  late BackupSyncService service;
  late SecureStore store;

  final now = DateTime.now().toUtc();
  DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'github_provider_token': 'token',
      'github_login': 'yash',
      'backup_folder_uri': 'tree',
    });
    github = _FakeGithub();
    folder = _FakeFolder();
    store = SecureStore();
    service = BackupSyncService(
      backups: GithubBackupStore(github, store),
      folder: folder,
      store: store,
      device: _FakeDevice('me'),
    );
  });

  test('a stale phone never replaces the other phone\'s backup — before or '
      'after importing it', () async {
    github.pushFrom('pixel', ago(120), 'pixel data');
    // XPENC's auto-backup, as the user opens it to import: a fresh file of
    // this phone's old data, newer by time than the Pixel's.
    folder.xpencBackup(ago(60), 'old data');

    expect(await service.upload(), isA<RemoteNotImported>());
    expect(await service.upload(manual: true), isA<RemoteNotImported>());
    expect(github.head, 'pixel data');

    final pulled = await service.pull();
    expect(pulled, isA<Pulled>());
    expect(folder.content(AppConfig.backupFileName), 'pixel data');
    final pending = (await service.state()).pendingImport!;

    await service.confirmImported(pending.versionId);
    expect((await service.state()).pendingImport, isNull);
    // Still the file written before the import.
    expect(await service.upload(manual: true), isA<UploadNotNeeded>());
    expect(github.head, 'pixel data');

    // XPENC's next backup holds the imported data plus whatever's new.
    folder.xpencBackup(
      DateTime.now().toUtc().add(const Duration(minutes: 1)),
      'pixel data + new',
    );
    expect(await service.upload(), isA<Uploaded>());
    expect(github.head, 'pixel data + new');
    expect(github.commits, hasLength(2));
  });

  group('XPENC\'s "Tell Connector" link', () {
    // What XPENC sends: the git blob sha of the file it imported, which is
    // the file Connector saved — byte for byte — when the import is real.
    String fingerprint(String content) => gitBlobSha(utf8.encode(content));

    test('confirms the import when XPENC imported the pulled file', () async {
      github.pushFrom('pixel', ago(120), 'pixel data');
      folder.xpencBackup(ago(60), 'old data');
      await service.pull();
      final pending = (await service.state()).pendingImport!;

      expect(
        await service.confirmImportedFile(fingerprint('pixel data')),
        ImportHandoff.confirmed,
      );
      final state = await service.state();
      expect(state.pendingImport, isNull);
      expect(state.pendingImportSha, isNull);
      expect(state.baseVersionId, pending.versionId);
      // Exactly like the button: the pre-import file never goes up.
      expect(await service.upload(manual: true), isA<UploadNotNeeded>());
    });

    test('refuses a different file, and changes nothing', () async {
      github.pushFrom('pixel', ago(120), 'pixel data');
      folder.xpencBackup(ago(60), 'old data');
      await service.pull();

      expect(
        await service.confirmImportedFile(fingerprint('some other backup')),
        ImportHandoff.differentFile,
      );
      expect((await service.state()).pendingImport, isNotNull);
      expect(await service.upload(manual: true), isA<RemoteNotImported>());
    });

    test('with nothing pulled, there is nothing to confirm', () async {
      expect(
        await service.confirmImportedFile(fingerprint('pixel data')),
        ImportHandoff.nothingPending,
      );
    });
  });

  test('"Keep this phone\'s instead" replaces it, and clears the pulled '
      'file', () async {
    github.pushFrom('pixel', ago(120), 'pixel data');
    folder.xpencBackup(ago(60), 'this phone\'s data');
    await service.pull();

    expect(
      await service.upload(manual: true, overwriteNewer: true),
      isA<Uploaded>(),
    );
    expect(github.head, 'this phone\'s data');
    final state = await service.state();
    expect(state.pendingImport, isNull);
    expect(state.baseVersionId, github.commits.last.sha);
    // And it's this phone's to replace from then on.
    folder.xpencBackup(ago(1), 'later');
    expect(await service.upload(), isA<Uploaded>());
  });

  test('a push from another phone between the check and the write is '
      'refused, not overwritten', () async {
    folder.xpencBackup(ago(60), 'mine');
    expect(await service.upload(), isA<Uploaded>());

    folder.xpencBackup(ago(30), 'mine, newer');
    github.beforePut = () => github.pushFrom('pixel', ago(1), 'pixel data');
    await expectLater(
      service.upload(),
      throwsA(isA<GithubConflictException>()),
    );
    expect(github.head, 'pixel data');

    // The next run sees the Pixel's backup and waits for an import.
    github.beforePut = null;
    expect(await service.upload(manual: true), isA<RemoteNotImported>());
  });

  group('XPENC takes the pulled backup in by itself', () {
    late Directory root;
    late FileXpencInbox inbox;

    String sha(String content) => gitBlobSha(utf8.encode(content));
    Map<String, dynamic> inboxJson() =>
        jsonDecode(
              File(
                '${root.path}/xpenc/${FileXpencInbox.inboxFile}',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    File pendingFile() =>
        File('${root.path}/xpenc/${FileXpencInbox.pendingFile}');

    /// What `XpencProvider.confirmImport` writes.
    void xpencReports(String fileSha, DateTime at) {
      final dir = Directory('${root.path}/xpenc')..createSync(recursive: true);
      File('${dir.path}/${FileXpencInbox.importFile}').writeAsStringSync(
        jsonEncode({'sha': fileSha, 'at': at.millisecondsSinceEpoch}),
      );
    }

    setUp(() {
      root = Directory.systemTemp.createTempSync('conectr_inbox_');
      addTearDown(() => root.deleteSync(recursive: true));
      inbox = FileXpencInbox(() async => root);
      service = BackupSyncService(
        backups: GithubBackupStore(github, store),
        folder: folder,
        store: store,
        device: _FakeDevice('me'),
        inbox: inbox,
      );
    });

    test('an upload names the file this phone is built on', () async {
      folder.xpencBackup(ago(30), 'mine');
      await service.upload();
      expect(inboxJson()['baseFileSha'], sha('mine'));
      expect(inboxJson()['pending'], isNull);
    });

    test('a pull leaves the backup, and what it is, for XPENC', () async {
      github.pushFrom('pixel', ago(120), 'pixel data');
      await service.pull();

      final pending = inboxJson()['pending'] as Map<String, dynamic>;
      expect(pending['sha'], sha('pixel data'));
      expect(pending['deviceName'], 'pixel');
      expect(pendingFile().readAsStringSync(), 'pixel data');
    });

    test("XPENC's report confirms the import as of when it happened", () async {
      folder.xpencBackup(ago(90), 'mine');
      await service.upload();
      github.pushFrom('pixel', ago(60), 'pixel data');
      await service.pull();

      // XPENC took it in 20 minutes ago, then wrote a backup with new
      // entries — which must still go up.
      xpencReports(sha('pixel data'), ago(20));
      folder.xpencBackup(ago(10), 'pixel data + new');

      expect(await service.upload(), isA<Uploaded>());
      expect(github.head, 'pixel data + new');
      expect((await service.state()).pendingImport, isNull);
      expect(inboxJson()['baseFileSha'], sha('pixel data + new'));
      expect(pendingFile().existsSync(), isFalse);
    });

    test('the confirmed import is the base until the next upload', () async {
      github.pushFrom('pixel', ago(60), 'pixel data');
      await service.pull();
      xpencReports(sha('pixel data'), ago(5));

      await service.applyXpencImport();
      expect(inboxJson()['baseFileSha'], sha('pixel data'));
      expect(inboxJson()['pending'], isNull);
    });

    test('a report for some other file changes nothing', () async {
      github.pushFrom('pixel', ago(60), 'pixel data');
      await service.pull();
      xpencReports(sha('something else'), ago(5));

      await service.applyXpencImport();
      expect((await service.state()).pendingImport, isNotNull);
      expect(inboxJson()['pending'], isNotNull);
    });

    test('the import report is read once', () async {
      xpencReports('abc', ago(1));
      expect((await inbox.takeImport())?.sha, 'abc');
      expect(await inbox.takeImport(), isNull);
    });
  });

  test('one phone on its own just keeps uploading', () async {
    folder.xpencBackup(ago(60), 'monday');
    expect(await service.upload(), isA<Uploaded>());
    expect(await service.upload(), isA<UploadNotNeeded>());
    expect(await service.pull(), isA<PullNotNeeded>());

    folder.xpencBackup(ago(10), 'tuesday');
    expect(await service.upload(), isA<Uploaded>());
    expect(github.head, 'tuesday');
  });

  group('a 401 only means "Reconnect GitHub" once GitHub confirms it', () {
    test(
      'a one-off refusal of a good token is a glitch, not a revoke',
      () async {
        github.pushFrom('pixel', ago(120), 'pixel data');
        github.refuseNext = 1;
        await expectLater(
          service.pull(),
          throwsA(isA<GithubAuthGlitchException>()),
        );
        // Next run, all fine.
        expect(await service.pull(), isA<Pulled>());
      },
    );

    test('a token replaced mid-run is retried with the new one', () async {
      github.pushFrom('pixel', ago(120), 'pixel data');
      github.revoked.add('token');
      // Connected again in the app while this run was in flight.
      github.beforeRefusal = () => store.setGithubToken('fresh');
      expect(await service.pull(), isA<Pulled>());
    });

    test('a revoked token still says so', () async {
      github.pushFrom('pixel', ago(120), 'pixel data');
      github.revoked.add('token');
      await expectLater(
        service.pull(),
        throwsA(
          isA<GithubApiException>().having((e) => e.statusCode, 'status', 401),
        ),
      );
    });

    test('opening the app clears a "reconnect" that no longer holds', () async {
      await store.updateSyncState((s) {
        s.problem = 'GitHub access was revoked or has expired.';
        s.problemNeedsReconnect = true;
      });
      await service.recheckAccess();
      expect((await service.state()).problem, isNull);

      github.revoked.add('token');
      await store.updateSyncState((s) {
        s.problem = 'GitHub access was revoked or has expired.';
        s.problemNeedsReconnect = true;
      });
      await service.recheckAccess();
      expect((await service.state()).problemNeedsReconnect, isTrue);
    });
  });

  group('an expired GitHub sign-in is renewed, not "Reconnect GitHub"', () {
    late _FakeRefresher refresher;

    setUp(() {
      refresher = _FakeRefresher();
      service = BackupSyncService(
        backups: GithubBackupStore(github, store, refresher: refresher),
        folder: folder,
        store: store,
        device: _FakeDevice('me'),
      );
    });

    test('the sync goes on with the renewed token', () async {
      await store.setGithubRefreshToken('ghr_old');
      github.pushFrom('pixel', ago(120), 'pixel data');
      github.revoked.add('token');
      refresher.next = const GithubTokens(
        accessToken: 'renewed',
        refreshToken: 'ghr_new',
      );

      expect(await service.pull(), isA<Pulled>());
      expect(refresher.used, ['ghr_old']);
      expect(await store.getGithubToken(), 'renewed');
      expect(await store.getGithubRefreshToken(), 'ghr_new');
    });

    test('opening the app renews it and clears the red card', () async {
      await store.setGithubRefreshToken('ghr_old');
      github.revoked.add('token');
      refresher.next = const GithubTokens(accessToken: 'renewed');
      await store.updateSyncState((s) {
        s.problem = 'GitHub access was revoked or has expired.';
        s.problemNeedsReconnect = true;
      });

      await service.recheckAccess();
      expect((await service.state()).problem, isNull);
      expect(await store.getGithubToken(), 'renewed');
      // GitHub gave no new refresh token: the spent one isn't kept.
      expect(await store.getGithubRefreshToken(), isNull);
    });

    test('a sign-in that never expires is not renewed', () async {
      github.pushFrom('pixel', ago(120), 'pixel data');
      github.revoked.add('token');
      await expectLater(
        service.pull(),
        throwsA(
          isA<GithubApiException>().having((e) => e.statusCode, 'status', 401),
        ),
      );
      expect(refresher.used, isEmpty);
    });

    test('a refresh token GitHub refuses still says reconnect, and why',
        () async {
      await store.setGithubRefreshToken('ghr_spent');
      github.pushFrom('pixel', ago(120), 'pixel data');
      github.revoked.add('token');
      refresher.failure = GithubRenewFailure.refused;
      await expectLater(
        service.pull(),
        throwsA(
          isA<GithubRenewException>().having(
            (e) => e.reason,
            'reason',
            GithubRenewFailure.refused,
          ),
        ),
      );
      expect(await store.getGithubToken(), 'token');
    });

    test('a renewal service that isn\'t deployed is named on the card',
        () async {
      await store.setGithubRefreshToken('ghr_old');
      github.pushFrom('pixel', ago(120), 'pixel data');
      github.revoked.add('token');
      refresher.failure = GithubRenewFailure.notDeployed;
      Object? error;
      try {
        await service.pull();
      } catch (e) {
        error = e;
      }
      final failure = SyncFailure.from(error!);
      expect(failure.needsReconnect, isTrue);
      expect(failure.message, contains("isn't deployed"));
    });

    test('opening the app keeps the card red when renewal fails', () async {
      await store.setGithubRefreshToken('ghr_old');
      github.revoked.add('token');
      refresher.failure = GithubRenewFailure.notSetUp;
      await store.updateSyncState((s) {
        s.problem = 'GitHub access was revoked or has expired.';
        s.problemNeedsReconnect = true;
      });
      await service.recheckAccess();
      expect((await service.state()).problemNeedsReconnect, isTrue);
      expect(await store.getGithubRefreshToken(), 'ghr_old');
    });
  });
  group('EXOBACKUPS', () {
    test("XPENC's latest in the old XPENC-BACKUP repo is carried over, and a "
        'phone that was in step stays in step', () async {
      // Before 1.6: this phone uploaded "mine" to XPENC-BACKUP.
      github.pushFrom('me', ago(60), 'mine', key: _FakeGithub.legacyKey);
      final legacy = github.history(_FakeGithub.legacyKey).single;
      await store.updateSyncState((s) {
        s.baseVersionId = legacy.sha;
        s.baseFileSha = gitBlobSha(utf8.encode('mine'));
        s.lastHandledLocalModified = ago(60);
      });
      folder.xpencBackup(ago(60), 'mine');

      expect(await service.pull(), isA<PullNotNeeded>());
      expect(github.head, 'mine');
      // The copy is this phone's base now: a new backup goes straight up.
      folder.xpencBackup(ago(5), 'newer');
      expect(await service.upload(), isA<Uploaded>());
      expect(github.head, 'newer');
      // The old repo is left as it was.
      expect(github.history(_FakeGithub.legacyKey), hasLength(1));
    });

    test(
      'another phone carried over first: same content, still in step',
      () async {
        github.pushFrom('me', ago(60), 'mine', key: _FakeGithub.legacyKey);
        final legacy = github.history(_FakeGithub.legacyKey).single;
        // The other phone's copy, made before this phone looked.
        github.pushFrom('me', ago(60), 'mine');
        await store.updateSyncState((s) {
          s.baseVersionId = legacy.sha;
          s.baseFileSha = gitBlobSha(utf8.encode('mine'));
        });
        expect(await service.pull(), isA<PullNotNeeded>());
        expect((await service.state()).baseVersionId, github.commits.last.sha);
      },
    );

    test('PLANR syncs on its own: its folder, its files, its state', () async {
      await store.setBackupFolderUri('planr-tree', app: SyncApp.planr);
      final planr = BackupSyncService(
        backups: GithubBackupStore(github, store, app: SyncApp.planr),
        folder: folder,
        store: store,
        device: _FakeDevice('me'),
        app: SyncApp.planr,
      );
      expect(await planr.isSetUp(), isTrue);
      folder.xpencBackup(ago(30), 'xpenc data');
      expect(await planr.upload(), isA<NoLocalBackup>());

      folder.planrBackup(ago(20), 'planr data');
      expect(await planr.upload(), isA<Uploaded>());
      expect(
        utf8.decode(github.history(_FakeGithub.planrKey).single.bytes),
        'planr data',
      );
      expect(github.commits, isEmpty);
      expect((await planr.state()).lastUploadAt, isNotNull);
      expect((await service.state()).lastUploadAt, isNull);

      github.pushFrom(
        'pixel',
        ago(5),
        'planr from pixel',
        key: _FakeGithub.planrKey,
      );
      expect(await planr.pull(), isA<Pulled>());
      // PLANR takes it from Connector's inbox, not from its folder.
      expect(folder.content(SyncApp.planr.pulledFile), isNull);
      expect(
        (await planr.state()).pendingImportSha,
        gitBlobSha(utf8.encode('planr from pixel')),
      );
      // Waits for PLANR's import before this phone's uploads go on.
      folder.planrBackup(ago(1), 'stale planr');
      expect(await planr.upload(), isA<RemoteNotImported>());
    });

    test('FITNS syncs on its own too, and waits for its yes', () async {
      final root = Directory.systemTemp.createTempSync('conectr_fitns_');
      addTearDown(() => root.deleteSync(recursive: true));
      await store.setBackupFolderUri('fitns-tree', app: SyncApp.fitns);
      final fitns = BackupSyncService(
        backups: GithubBackupStore(github, store, app: SyncApp.fitns),
        folder: folder,
        store: store,
        device: _FakeDevice('me'),
        inbox: inboxFor(SyncApp.fitns, root: () async => root),
        app: SyncApp.fitns,
      );
      folder.xpencBackup(ago(90), 'xpenc data');
      expect(await fitns.upload(), isA<NoLocalBackup>());
      folder.fitnsBackup(ago(80), 'fitns data');
      expect(await fitns.upload(), isA<Uploaded>());
      expect(
        utf8.decode(github.history(_FakeGithub.fitnsKey).single.bytes),
        'fitns data',
      );
      expect(github.commits, isEmpty);

      github.pushFrom('pixel', ago(60), 'pixel', key: _FakeGithub.fitnsKey);
      expect(await fitns.pull(), isA<Pulled>());
      // FITNS reads it through `FitnsProvider`, not from its own folder.
      expect(folder.content(SyncApp.fitns.pulledFile), isNull);
      final waiting = File('${root.path}/fitns/${FileXpencInbox.pendingFile}');
      expect(waiting.readAsStringSync(), 'pixel');
      folder.fitnsBackup(ago(50), 'not restored yet');
      expect(await fitns.upload(), isA<RemoteNotImported>());

      // What `FitnsProvider.confirmImport` writes once it was restored.
      File(
        '${root.path}/fitns/${FileXpencInbox.importFile}',
      ).writeAsStringSync(
        jsonEncode({
          'sha': gitBlobSha(utf8.encode('pixel')),
          'at': ago(10).millisecondsSinceEpoch,
        }),
      );
      folder.fitnsBackup(ago(5), 'after restoring');
      expect(await fitns.upload(), isA<Uploaded>());
      expect(waiting.existsSync(), isFalse);
    });

    test(
      "PLANR's report of taking the pulled backup in lets uploads go on",
      () async {
        final root = Directory.systemTemp.createTempSync('conectr_planr_');
        addTearDown(() => root.deleteSync(recursive: true));
        await store.setBackupFolderUri('planr-tree', app: SyncApp.planr);
        final planr = BackupSyncService(
          backups: GithubBackupStore(github, store, app: SyncApp.planr),
          folder: folder,
          store: store,
          device: _FakeDevice('me'),
          inbox: inboxFor(SyncApp.planr, root: () async => root),
          app: SyncApp.planr,
        );
        github.pushFrom('pixel', ago(60), 'pixel', key: _FakeGithub.planrKey);
        expect(await planr.pull(), isA<Pulled>());
        // What PLANR reads through `PlanrProvider`: XPENC's shape, in
        // PLANR's own folder.
        final dir = Directory('${root.path}/planr');
        final inbox =
            jsonDecode(
                  File(
                    '${dir.path}/${FileXpencInbox.inboxFile}',
                  ).readAsStringSync(),
                )
                as Map<String, dynamic>;
        expect(
          (inbox['pending'] as Map<String, dynamic>)['sha'],
          gitBlobSha(utf8.encode('pixel')),
        );
        expect(
          File('${dir.path}/${FileXpencInbox.pendingFile}').readAsStringSync(),
          'pixel',
        );
        // What `PlanrProvider.confirmImport` writes.
        File('${dir.path}/${FileXpencInbox.importFile}').writeAsStringSync(
          jsonEncode({
            'sha': gitBlobSha(utf8.encode('pixel')),
            'at': ago(10).millisecondsSinceEpoch,
          }),
        );
        folder.planrBackup(ago(5), 'after import');
        expect(await planr.upload(), isA<Uploaded>());
        // Taken in: nothing waits any more.
        expect(
          File('${dir.path}/${FileXpencInbox.pendingFile}').existsSync(),
          isFalse,
        );
      },
    );
  });

  group('an app the user added', () {
    final app = SyncApp.added('Aegis');
    const key = 'EXOBACKUPS/AEGIS BACKUP/backup';
    late BackupSyncService aegis;

    setUp(() async {
      await store.setBackupFolderUri('aegis-tree', app: app);
      aegis = BackupSyncService(
        backups: GithubBackupStore(github, store, app: app),
        folder: folder,
        store: store,
        device: _FakeDevice('me'),
        inbox: inboxFor(app),
        app: app,
      );
    });

    test('has its newest file uploaded, whatever kind it is', () async {
      expect(await aegis.upload(), isA<NoLocalBackup>());
      folder.write('export-1.json', ago(90), 'one');
      folder.write('vault.aes', ago(30), 'two');
      expect(await aegis.upload(), isA<Uploaded>());

      final commit = github.history(key).single;
      expect(utf8.decode(commit.bytes), 'two');
      expect(BackupMeta.parse(commit.message)!.sourceFileName, 'vault.aes');
      // XPENC's sync is none the wiser.
      expect(github.commits, isEmpty);
      expect((await service.state()).lastUploadAt, isNull);

      expect(await aegis.upload(), isA<UploadNotNeeded>());
    });

    test('gets the other phone\'s backup into its folder, and waits for it '
        'to be restored', () async {
      folder.write('vault.aes', ago(90), 'mine');
      github.pushFrom('pixel', ago(60), 'pixel', key: key, file: 'their.zip');

      expect(await aegis.pull(), isA<Pulled>());
      expect(folder.content('CONNECTOR Aegis.zip'), 'pixel');
      // Android would add ".json" to a file said to be JSON.
      expect(
        folder.mimeOf('CONNECTOR Aegis.zip'),
        'application/octet-stream',
      );
      // Newer than anything of this phone's, but not this phone's backup.
      expect((await aegis.newestLocalBackup())?.name, 'vault.aes');
      folder.write('vault-2.aes', ago(5), 'still without pixel');
      expect(await aegis.upload(), isA<RemoteNotImported>());
      expect(utf8.decode(github.history(key).last.bytes), 'pixel');

      final pending = (await aegis.state()).pendingImport!;
      await aegis.confirmImported(pending.versionId);
      expect(await aegis.upload(manual: true), isA<UploadNotNeeded>());
      folder.write(
        'vault-3.aes',
        DateTime.now().toUtc().add(const Duration(minutes: 1)),
        'with pixel',
      );
      expect(await aegis.upload(), isA<Uploaded>());
      expect(utf8.decode(github.history(key).last.bytes), 'with pixel');
    });

    test('is told when a backup is too big, before it is read', () async {
      folder.write(
        'photos.zip',
        ago(5),
        'x',
        length: SyncApp.maxAddedBackupBytes + 1,
      );
      await expectLater(
        aegis.upload(),
        throwsA(
          predicate(
            (e) =>
                e is SyncSetupException &&
                e.message.contains('"photos.zip" is 26 MB') &&
                e.message.contains('up to 25 MB'),
          ),
        ),
      );
      expect(folder.reads, 0);
      expect(github.history(key), isEmpty);
      // One that fits goes up as if nothing happened.
      folder.write('small.zip', ago(1), 'ok');
      expect(await aegis.upload(), isA<Uploaded>());
    });
  });
}

class _Commit {
  _Commit(this.sha, this.message, this.date, this.bytes);

  final String sha;
  final String message;
  final DateTime date;
  final List<int> bytes;
}

class _FakeGithub implements GithubApi {
  /// Each file's history, by `repo/path`.
  final _histories = <String, List<_Commit>>{};
  var _shas = 0;

  static const xpencKey = 'EXOBACKUPS/XPENC BACKUP/xpenc_backup.json';
  static const planrKey = 'EXOBACKUPS/PLANR BACKUP/planr_backup.json';
  static const fitnsKey = 'EXOBACKUPS/FITNS BACKUP/fitns_backup.json';
  static const legacyKey = 'XPENC-BACKUP/xpenc_backup.json';

  List<_Commit> history(String key) => _histories.putIfAbsent(key, () => []);

  /// XPENC's file in EXOBACKUPS — what most tests are about.
  List<_Commit> get commits => history(xpencKey);

  /// Runs just before a write lands — to slip another phone's push in.
  void Function()? beforePut;

  String? get head => commits.isEmpty ? null : utf8.decode(commits.last.bytes);

  void pushFrom(
    String deviceId,
    DateTime modified,
    String content, {
    String key = xpencKey,
    String file = '241026XPENCEBACKUP.json',
  }) {
    final meta = BackupMeta(
      deviceId: deviceId,
      deviceName: deviceId,
      backupModifiedAt: modified,
      sourceFileName: file,
    );
    _commit(key, meta.toCommitMessage(), utf8.encode(content));
  }

  String _commit(String key, String message, List<int> bytes) {
    final sha = 'commit${_shas++}';
    history(key).add(_Commit(sha, message, DateTime.now().toUtc(), bytes));
    return sha;
  }

  _Commit? _latest(String key) {
    final h = history(key);
    return h.isEmpty ? null : h.last;
  }

  _Commit? _at(String? ref) =>
      _histories.values.expand((h) => h).where((c) => c.sha == ref).firstOrNull;

  /// Tokens GitHub refuses outright, and requests it refuses once (401)
  /// although the token is fine.
  final revoked = <String>{};
  int refuseNext = 0;

  /// Runs as a refusal is about to happen — to swap the token meanwhile.
  Future<void> Function()? beforeRefusal;

  Future<void> _authCheck(String token) async {
    if (revoked.contains(token)) {
      final hook = beforeRefusal;
      beforeRefusal = null;
      await hook?.call();
      throw GithubApiException(401, 'Bad credentials');
    }
    if (refuseNext > 0) {
      refuseNext--;
      throw GithubApiException(401, 'Bad credentials');
    }
  }

  @override
  Future<bool> tokenWorks(String token) async => !revoked.contains(token);

  @override
  Future<String> getAuthenticatedLogin(String token) async => 'yash';

  @override
  Future<bool> repoExists(String token, String owner, String repo) async =>
      true;

  @override
  Future<void> createPrivateRepo(
    String token,
    String repoName, {
    String description = '',
  }) async {}

  @override
  Future<GithubCommit?> getLatestCommit(
    String token,
    String owner,
    String repo,
    String path,
  ) async {
    await _authCheck(token);
    final c = _latest('$repo/$path');
    return c == null
        ? null
        : GithubCommit(sha: c.sha, message: c.message, date: c.date);
  }

  @override
  Future<GithubFile?> getFile(
    String token,
    String owner,
    String repo,
    String path, {
    String? ref,
  }) async {
    final c = ref == null ? _latest('$repo/$path') : _at(ref);
    return c == null
        ? null
        : GithubFile(
            sha: gitBlobSha(c.bytes),
            contentBytes: Uint8List.fromList(c.bytes),
          );
  }

  @override
  Future<String?> getFileSha(
    String token,
    String owner,
    String repo,
    String path, {
    required String ref,
  }) async {
    final c = _at(ref);
    return c == null ? null : gitBlobSha(c.bytes);
  }

  @override
  Future<GithubCommit> putFile(
    String token,
    String owner,
    String repo,
    String path, {
    required List<int> contentBytes,
    required String commitMessage,
    String? existingSha,
  }) async {
    beforePut?.call();
    final key = '$repo/$path';
    final current = _latest(key);
    if (existingSha != (current == null ? null : gitBlobSha(current.bytes))) {
      throw GithubConflictException(409, 'does not match');
    }
    final sha = _commit(key, commitMessage, contentBytes);
    final c = _at(sha)!;
    return GithubCommit(sha: c.sha, message: c.message, date: c.date);
  }
}

class _FakeFolder implements BackupFolderService {
  final _files = <String, (DateTime, List<int>)>{};

  /// XPENC writing its backup; same-day backups share a name.
  void xpencBackup(DateTime modified, String content) =>
      _files['241026XPENCEBACKUP.json'] = (modified, utf8.encode(content));

  /// PLANR writing its backup.
  void planrBackup(DateTime modified, String content) =>
      _files['301126PLANRBACKUP.json'] = (modified, utf8.encode(content));

  /// FITNS writing its backup.
  void fitnsBackup(DateTime modified, String content) =>
      _files['241226FITNSBACKUP.json'] = (modified, utf8.encode(content));

  /// Any app writing any file.
  void write(String name, DateTime modified, String content, {int? length}) {
    _files[name] = (modified, utf8.encode(content));
    if (length != null) _lengths[name] = length;
  }

  final _lengths = <String, int>{};
  final _mimes = <String, String>{};
  var reads = 0;

  String? mimeOf(String name) => _mimes[name];

  String? content(String name) {
    final file = _files[name];
    return file == null ? null : utf8.decode(file.$2);
  }

  @override
  Future<String?> pickBackupFolder() async => 'tree';

  @override
  Future<bool> hasAccess(String treeUri) async => true;

  @override
  Future<SafDocumentFile?> findLatestBackupFile(
    String treeUri, {
    SyncApp app = SyncApp.xpenc,
  }) async => BackupFolderService.newestBackup([
    for (final MapEntry(key: name, value: (modified, bytes)) in _files.entries)
      SafDocumentFile(
        uri: name,
        name: name,
        isDir: false,
        length: _lengths[name] ?? bytes.length,
        lastModified: modified.millisecondsSinceEpoch,
      ),
  ], app);

  @override
  Future<Uint8List> readFile(String fileUri) async {
    reads++;
    return Uint8List.fromList(_files[fileUri]!.$2);
  }

  @override
  Future<void> writeRestoredBackup(
    String treeUri,
    String fileName,
    Uint8List bytes, {
    String mimeType = 'application/json',
  }) async {
    _files[fileName] = (DateTime.now().toUtc(), bytes);
    _mimes[fileName] = mimeType;
  }
}

class _FakeDevice implements DeviceIdentity {
  _FakeDevice(this._id);

  final String _id;

  @override
  Future<String> id() async => _id;

  @override
  Future<String> name() async => 'Galaxy S23';

  @override
  Future<String> defaultName() async => 'Galaxy S23';

  @override
  Future<void> rename(String name) async {}
}

class _FakeRefresher implements GithubTokenRefresher {
  GithubTokens? next;
  GithubRenewFailure failure = GithubRenewFailure.refused;
  final used = <String>[];

  @override
  Future<GithubTokens> refresh(String refreshToken) async {
    used.add(refreshToken);
    final tokens = next;
    if (tokens == null) throw GithubRenewException(failure);
    return tokens;
  }
}
