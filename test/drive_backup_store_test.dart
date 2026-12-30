import 'dart:convert';
import 'dart:typed_data';

import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/backup_meta.dart';
import 'package:conectr/core/backup/backup_store.dart';
import 'package:conectr/core/backup/git_blob_sha.dart';
import 'package:conectr/core/google/drive_api.dart';
import 'package:conectr/core/google/drive_backup_store.dart';
import 'package:conectr/core/storage/secure_store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late _FakeDrive drive;
  late SecureStore store;
  late DriveBackupStore backups;

  BackupMeta meta(String device) => BackupMeta(
    deviceId: device,
    deviceName: device,
    backupModifiedAt: DateTime.utc(2026, 11, 27, 9),
    sourceFileName: '271126XPENCEBACKUP.json',
  );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'google_drive_email': 'me@gmail.com',
    });
    store = SecureStore();
    drive = _FakeDrive();
    backups = DriveBackupStore(
      drive,
      store,
      token: (email) async => email == 'me@gmail.com' ? 'token' : null,
      forgetToken: (_) async {},
    );
  });

  test('uploads into one tagged folder, and latest finds it', () async {
    await backups.ensureReady();
    final up = await backups.upload(
      utf8.encode('data'),
      meta('me'),
      replacing: null,
    );
    // EXOBACKUPS, and XPENC BACKUP inside it.
    expect(drive.folders, hasLength(2));
    expect(drive.parentOf(drive.appFolder), drive.folders.first);

    final latest = (await backups.latest())!;
    expect(latest.versionId, up.versionId);
    expect(latest.deviceId, 'me');
    expect(await backups.contentShaOf(latest), gitBlobSha(utf8.encode('data')));
    expect(utf8.decode((await backups.download(latest))!), 'data');
  });

  test('latest goes by tag across a duplicate folder', () async {
    await backups.ensureReady();
    await backups.upload([1], meta('me'), replacing: null);
    // Another phone raced to make its own folder and uploaded there.
    final other = drive.addFolder();
    drive.addBackup(other, meta('pixel'), [2]);
    expect((await backups.latest())!.deviceId, 'pixel');
  });

  test('a stale replace takes itself back out', () async {
    await backups.ensureReady();
    final first = await backups.upload([1], meta('me'), replacing: null);
    drive.addBackup(drive.appFolder, meta('pixel'), [2]);

    await expectLater(
      backups.upload([3], meta('me'), replacing: first),
      throwsA(isA<BackupConflictException>()),
    );
    expect(drive.backups, hasLength(2));
    expect((await backups.latest())!.deviceId, 'pixel');
  });

  test('two phones uploading at once both back off', () async {
    await backups.ensureReady();
    // The other phone's file lands between our upload and our check.
    drive.afterUpload = () =>
        drive.addBackup(drive.appFolder, meta('pixel'), [9]);
    await expectLater(
      backups.upload([1], meta('me'), replacing: null),
      throwsA(isA<BackupConflictException>()),
    );
    expect(drive.backups.single.appProperties['deviceId'], 'pixel');
  });

  test(
    'retention keeps the newest 30, the new upload always among them',
    () async {
      await backups.ensureReady();
      RemoteBackup? last;
      for (var i = 0; i < 33; i++) {
        last = await backups.upload([i], meta('me'), replacing: last);
      }
      expect(drive.backups, hasLength(DriveBackupStore.keep));
      expect(drive.backups.map((f) => f.id), contains(last!.versionId));
    },
  );

  test('a file without tags is a backup without metadata', () async {
    await backups.ensureReady();
    drive.addBackup(drive.appFolder, null, [1]);
    final latest = (await backups.latest())!;
    expect(latest.meta, isNull);
  });

  test('a trashed folder is replaced on the next upload', () async {
    await backups.ensureReady();
    drive.trashed.add(drive.appFolder);
    await backups.ensureReady();
    expect(drive.folders, hasLength(3));
    expect(await store.getDriveAppFolderId(SyncApp.xpenc), drive.folders.last);
  });

  test("XPENC's old XPENC Backup folder is carried over once", () async {
    final old = drive.addFolder('backupFolder');
    drive.addBackup(old, meta('pixel'), [7], tag: 'backup');
    final latest = (await backups.latest())!;
    expect(latest.deviceId, 'pixel');
    expect(await backups.contentShaOf(latest), gitBlobSha([7]));
    expect(drive.parentOf(latest.versionId), drive.appFolder);
    // The old file stays; asking again finds the copy, no second one.
    expect(drive.backups, hasLength(2));
    expect((await backups.latest())!.versionId, latest.versionId);
    expect(drive.backups, hasLength(2));
  });

  test('each app keeps to its own folder and backups', () async {
    final planr = DriveBackupStore(
      drive,
      store,
      app: SyncApp.planr,
      token: (email) async => 'token',
      forgetToken: (_) async {},
    );
    await backups.upload([1], meta('me'), replacing: null);
    expect(await planr.latest(), isNull);
    final up = await planr.upload([2], meta('me'), replacing: null);
    expect((await planr.latest())!.versionId, up.versionId);
    expect(
      drive.parentOf(up.versionId),
      drive.folderTagged('exobackups-planr'),
    );
    // One EXOBACKUPS for both.
    expect(
      drive.folders.where((f) => drive.tagOf(f) == 'exobackups'),
      hasLength(1),
    );
    // A PLANR backup isn't old XPENC data to carry over.
    final old = drive.addFolder('backupFolder');
    drive.addBackup(old, meta('x'), [3], tag: 'backup');
    expect(await planr.latest(), isNotNull);
    expect((await planr.latest())!.versionId, up.versionId);
  });

  group('an app the user added', () {
    final aegis = SyncApp.added('Aegis');
    BackupMeta of(String file) => BackupMeta(
      deviceId: 'me',
      deviceName: 'Pixel 9',
      backupModifiedAt: DateTime(2026, 11, 27, 9),
      sourceFileName: file,
    );

    test('keeps its kind of file in Drive', () async {
      final added = DriveBackupStore(
        drive,
        store,
        app: aegis,
        token: (email) async => 'token',
        forgetToken: (_) async {},
      );
      final up = await added.upload([1], of('vault.aes'), replacing: null);
      expect(drive.names[up.versionId], 'Aegis 2026-11-27 09.00 — Pixel 9.aes');
      expect(drive.mimes[up.versionId], 'application/octet-stream');
      expect((await added.latest())!.meta!.sourceFileName, 'vault.aes');

      final own = await backups.upload([2], meta('me'), replacing: null);
      expect(drive.names[own.versionId], endsWith('.json'));
      expect(drive.mimes[own.versionId], 'application/json');
    });

    test('with a long file name stays within what Drive allows, ending '
        'included', () {
      for (final name in ['${'x' * 200}.aes', '${'पैसे ' * 40}.aes']) {
        final sent = DriveBackupStore.appPropertiesOf(
          of(name),
          'sha',
          app: aegis,
        );
        for (final MapEntry(:key, :value) in sent.entries) {
          expect(
            utf8.encode(key).length + utf8.encode(value).length,
            lessThanOrEqualTo(124),
            reason: key,
          );
        }
        expect(sent['sourceFile'], endsWith('.aes'));
        expect(name, startsWith(sent['sourceFile']!.replaceAll('.aes', '')));
      }
    });
  });

  test('the kind of file is what Drive is told', () async {
    final types = <String?>[];
    final api = DriveApi(
      client: MockClient((request) async {
        types.add(
          request.headers['x-upload-content-type'] ??
              request.headers['content-type'],
        );
        if (request.method == 'POST') {
          types.add((jsonDecode(request.body) as Map)['mimeType'] as String);
          return http.Response(
            '',
            200,
            headers: {'location': 'https://upload.example/session'},
          );
        }
        return http.Response('{"id":"f1"}', 200);
      }),
    );
    await api.upload(
      'token',
      name: 'Aegis.aes',
      parentId: 'folder',
      appProperties: const {},
      bytes: [1, 2],
      mimeType: 'application/octet-stream',
    );
    expect(types, List.filled(3, 'application/octet-stream'));
  });

  test('without Drive access it asks to reconnect', () async {
    await store.setDriveEmail('someone@else.com');
    await expectLater(
      backups.latest(),
      throwsA(isA<DriveNotAuthorizedException>()),
    );
    expect(await backups.accessWorks(), isFalse);
  });
}

class _FakeDrive implements DriveApi {
  final folders = <String>[];
  final _folderTags = <String, String>{};
  final trashed = <String>{};
  final backups = <DriveFile>[];
  final _content = <String, List<int>>{};
  final _parents = <String, String>{};
  final names = <String, String>{};
  final mimes = <String, String>{};
  var _clock = DateTime.utc(2026, 11, 27);
  var _ids = 0;
  void Function()? afterUpload;

  String? parentOf(String id) => _parents[id];
  String? tagOf(String folder) => _folderTags[folder];
  String folderTagged(String tag) =>
      folders.lastWhere((f) => _folderTags[f] == tag);

  /// XPENC's folder inside EXOBACKUPS.
  String get appFolder => folderTagged('exobackups-xpenc');

  DriveFile _file(Map<String, String>? props) {
    _clock = _clock.add(const Duration(seconds: 1));
    return DriveFile.fromJson({
      'id': 'f${_ids++}',
      'createdTime': _clock.toIso8601String(),
      'appProperties': ?props,
    });
  }

  String addFolder([String tag = 'exobackups-xpenc', String? parent]) {
    final id = 'folder${_ids++}';
    folders.add(id);
    _folderTags[id] = tag;
    if (parent != null) _parents[id] = parent;
    return id;
  }

  void addBackup(
    String folder,
    BackupMeta? meta,
    List<int> bytes, {
    String tag = 'exobackup-xpenc',
  }) {
    final props = meta == null
        ? {'connector': tag}
        : {
            ...DriveBackupStore.appPropertiesOf(meta, gitBlobSha(bytes)),
            'connector': tag,
          };
    final file = _file(props);
    backups.add(file);
    _content[file.id] = bytes;
    _parents[file.id] = folder;
  }

  @override
  Future<String?> findFolder(String token, String tag) async => folders
      .where((f) => !trashed.contains(f) && _folderTags[f] == tag)
      .firstOrNull;

  @override
  Future<String> createFolder(
    String token,
    String name,
    String tag, {
    String? parentId,
  }) async => addFolder(tag, parentId);

  @override
  Future<DriveFile?> getFile(String token, String id) async {
    if (folders.contains(id)) {
      return DriveFile.fromJson({'id': id, 'trashed': trashed.contains(id)});
    }
    return backups.where((f) => f.id == id).firstOrNull;
  }

  @override
  Future<List<DriveFile>> listTagged(
    String token,
    String tag, {
    DateTime? createdAfter,
    int pageSize = 100,
    bool firstPageOnly = false,
  }) async {
    final newestFirst = backups.reversed
        .where((f) => f.appProperties['connector'] == tag)
        .where(
          (f) => createdAfter == null || f.createdTime!.isAfter(createdAfter),
        )
        .toList();
    return firstPageOnly ? newestFirst.take(pageSize).toList() : newestFirst;
  }

  @override
  Future<DriveFile> upload(
    String token, {
    required String name,
    required String parentId,
    required Map<String, String> appProperties,
    required List<int> bytes,
    String mimeType = 'application/json',
  }) async {
    final file = _file(appProperties);
    names[file.id] = name;
    mimes[file.id] = mimeType;
    backups.add(file);
    _content[file.id] = bytes;
    _parents[file.id] = parentId;
    final hook = afterUpload;
    afterUpload = null;
    hook?.call();
    return file;
  }

  @override
  Future<Uint8List?> download(String token, String id) async {
    final bytes = _content[id];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> delete(String token, String id) async {
    backups.removeWhere((f) => f.id == id);
    _content.remove(id);
  }
}
