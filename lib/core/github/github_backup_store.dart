import 'dart:typed_data';

import '../apps/sync_app.dart';
import '../backup/backup_destination.dart';
import '../backup/backup_meta.dart';
import '../backup/backup_store.dart';
import '../backup/sync_errors.dart';
import '../backup/sync_lock.dart';
import '../config/app_config.dart';
import '../storage/secure_store.dart';
import 'github_api.dart';
import 'github_token_refresher.dart';

/// Backups as commits of one file per app in the user's private
/// `EXOBACKUPS` repo — `XPENC BACKUP/xpenc_backup.json`,
/// `PLANR BACKUP/planr_backup.json` — so every app shares one repo. A
/// version is a commit; the commit message carries [BackupMeta].
class GithubBackupStore implements BackupStore {
  GithubBackupStore(
    this._github,
    this._store, {
    this.app = SyncApp.xpenc,
    GithubTokenRefresher? refresher,
  }) : _refresher = refresher;

  final GithubApi _github;
  final SecureStore _store;
  final SyncApp app;

  /// Renews sign-ins that expire; null: they're never renewed.
  final GithubTokenRefresher? _refresher;

  static const _repo = AppConfig.backupRepoName;
  String get _path => app.repoPath;

  /// The old repo was looked at this run; see [_carryOverLegacy].
  bool _legacyChecked = false;

  /// Blob shas already looked up this run — `contentShaOf` and `upload`
  /// ask about the same commit.
  final _shaAt = <String, String?>{};

  @override
  BackupDestination get destination => BackupDestination.github;

  @override
  Future<bool> isConnected() async => await _store.getGithubToken() != null;

  /// GitHub answered 401. Before that becomes "Reconnect GitHub" — a red
  /// card, a notification, auto-sync paused — make sure it's true:
  ///
  /// * the token may have been replaced since this run read it (connected
  ///   again in the app while the background job ran): try once more with
  ///   the new one;
  /// * GitHub may refuse one request yet, asked straight after, accept the
  ///   token (`GET /user`): nothing to reconnect, try again next run;
  /// * the token may simply have expired (a GitHub App's last 8 hours):
  ///   renew it with the refresh token and try again.
  ///
  /// Only a token GitHub itself calls bad, and that can't be renewed, gets
  /// through as the 401.
  @override
  Future<T> guard<T>(Future<T> Function() attempt) async {
    final used = await _store.getGithubToken();
    try {
      return await attempt();
    } on GithubApiException catch (e) {
      if (e.statusCode != 401 || used == null) rethrow;
      final current = await _store.getGithubToken();
      if (current != null && current != used) return attempt();
      if (await _github.tokenWorks(used)) throw GithubAuthGlitchException();
      final renewal = await _renew(used);
      if (renewal is _Renewed) return attempt();
      if (renewal is _RenewFailed) throw GithubRenewException(renewal.reason);
      // Nothing to renew with: a sign-in that never expires (OAuth App), or
      // one made before Connector kept refresh tokens. Plain "Reconnect".
      rethrow;
    }
  }

  @override
  Future<bool?> accessWorks() async {
    final token = await _store.getGithubToken();
    if (token == null) return false;
    if (await _github.tokenWorks(token)) return true;
    return await _renew(token) is _Renewed;
  }

  /// Swaps [dead] for a renewed token, if this sign-in can be renewed.
  /// One renewal at a time across both engines: a refresh token works once.
  Future<_Renewal> _renew(String dead) async {
    final refresher = _refresher;
    if (refresher == null) return const _NothingToRenew();
    return SyncLock.run<_Renewal>(
      () async {
        // Renewed (or reconnected) by someone else while this waited.
        final current = await _store.getGithubToken();
        if (current != null && current != dead) return const _Renewed();
        final refreshToken = await _store.getGithubRefreshToken();
        if (refreshToken == null) return const _NothingToRenew();
        final GithubTokens fresh;
        try {
          fresh = await refresher.refresh(refreshToken);
        } on GithubRenewException catch (e) {
          return _RenewFailed(e.reason);
        }
        await _store.setGithubToken(fresh.accessToken);
        await _store.setGithubRefreshToken(fresh.refreshToken);
        return const _Renewed();
      },
      lock: SyncLock.githubTokenName,
      wait: const Duration(seconds: 30),
    );
  }

  @override
  Future<void> ensureReady() async {
    final ctx = await _context();
    if (!await _github.repoExists(ctx.token, ctx.owner, _repo)) {
      await _github.createPrivateRepo(ctx.token, _repo);
    }
  }

  @override
  Future<RemoteBackup?> latest() async {
    final ctx = await _context();
    final commit =
        await _github.getLatestCommit(ctx.token, ctx.owner, _repo, _path) ??
        await _carryOverLegacy(ctx);
    return commit == null ? null : _toRemote(commit);
  }

  /// XPENC's backups lived in their own `XPENC-BACKUP` repo before
  /// `EXOBACKUPS`. The first time `EXOBACKUPS` has no XPENC backup, the old
  /// repo's latest is copied in — the same bytes and the same Connector
  /// trailers — so nothing is lost, and phones that were in step stay in
  /// step (same content; see `BackupSyncService`). The old repo is left
  /// exactly as it was.
  Future<GithubCommit?> _carryOverLegacy(
    ({String token, String owner}) ctx,
  ) async {
    if (app != SyncApp.xpenc || _legacyChecked) return null;
    _legacyChecked = true;
    const legacyRepo = AppConfig.legacyBackupRepoName;
    const legacyPath = AppConfig.backupFileName;
    final legacy = await _github.getLatestCommit(
      ctx.token,
      ctx.owner,
      legacyRepo,
      legacyPath,
    );
    if (legacy == null) return null;
    final file = await _github.getFile(
      ctx.token,
      ctx.owner,
      legacyRepo,
      legacyPath,
      ref: legacy.sha,
    );
    if (file == null) return null;
    if (!await _github.repoExists(ctx.token, ctx.owner, _repo)) {
      await _github.createPrivateRepo(ctx.token, _repo);
    }
    try {
      return await _github.putFile(
        ctx.token,
        ctx.owner,
        _repo,
        _path,
        contentBytes: file.contentBytes,
        commitMessage: legacy.message,
      );
    } on GithubConflictException {
      // Another phone carried it over first: that copy is the one.
      return _github.getLatestCommit(ctx.token, ctx.owner, _repo, _path);
    }
  }

  @override
  Future<String?> contentShaOf(RemoteBackup backup) async {
    if (_shaAt.containsKey(backup.versionId)) return _shaAt[backup.versionId];
    final ctx = await _context();
    final sha = await _github.getFileSha(
      ctx.token,
      ctx.owner,
      _repo,
      _path,
      ref: backup.versionId,
    );
    return _shaAt[backup.versionId] = sha;
  }

  @override
  Future<Uint8List?> download(RemoteBackup backup) async {
    final ctx = await _context();
    final file = await _github.getFile(
      ctx.token,
      ctx.owner,
      _repo,
      _path,
      ref: backup.versionId,
    );
    return file?.contentBytes;
  }

  /// The file as of [replacing], not as of now: if another phone pushed
  /// since, GitHub refuses the write instead of letting it replace a backup
  /// that nobody looked at.
  @override
  Future<RemoteBackup> upload(
    List<int> bytes,
    BackupMeta meta, {
    required RemoteBackup? replacing,
  }) async {
    final ctx = await _context();
    final existingSha = replacing == null
        ? null
        : await contentShaOf(replacing);
    final commit = await _github.putFile(
      ctx.token,
      ctx.owner,
      _repo,
      _path,
      contentBytes: bytes,
      commitMessage: meta.toCommitMessage(),
      existingSha: existingSha,
    );
    return RemoteBackup(
      versionId: commit.sha,
      committedAt: commit.date.toUtc(),
      meta: meta,
    );
  }

  RemoteBackup _toRemote(GithubCommit commit) => RemoteBackup(
    versionId: commit.sha,
    committedAt: commit.date.toUtc(),
    meta: BackupMeta.parse(commit.message),
  );

  Future<({String token, String owner})> _context() async {
    final token = await _store.getGithubToken();
    if (token == null) {
      throw SyncSetupException("GitHub isn't connected yet.");
    }
    var owner = await _store.getGithubLogin();
    if (owner == null) {
      owner = await _github.getAuthenticatedLogin(token);
      await _store.setGithubLogin(owner);
    }
    return (token: token, owner: owner);
  }
}

/// How [GithubBackupStore._renew] went.
sealed class _Renewal {
  const _Renewal();
}

class _Renewed extends _Renewal {
  const _Renewed();
}

class _NothingToRenew extends _Renewal {
  const _NothingToRenew();
}

class _RenewFailed extends _Renewal {
  const _RenewFailed(this.reason);
  final GithubRenewFailure reason;
}
