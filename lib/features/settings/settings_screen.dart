import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/backup/auto_sync_settings.dart';
import '../../core/backup/backup_destination.dart';
import '../../core/exocloud/exocloud_crypto.dart';
import '../../core/backup/sync_rules.dart';
import '../../core/config/app_config.dart';
import '../../core/config/links.dart';
import '../../core/notifications/app_notifications.dart';
import '../../core/apps/sync_app.dart';
import '../../core/providers.dart';
import '../../core/theme/theme_mode.dart';
import '../../core/widgets/section.dart';
import '../../core/widgets/user_avatar.dart';
import '../ai/ai_connect_screen.dart';
import '../destinations/choose_destination_screen.dart';
import '../destinations/exocloud_key_screen.dart';
import 'auto_sync_labels.dart';

final _versionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return '${info.version} (${info.buildNumber})';
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final username = ref.watch(myProfileProvider).value?.username;
    final email = ref.watch(authServiceProvider).currentEmail;
    final destination = ref.watch(backupDestinationProvider).value;
    final connected = ref.watch(backupConnectedProvider).value ?? false;
    final login = ref.watch(githubLoginProvider).value;
    final driveEmail = ref.watch(driveEmailProvider).value;
    final folders = {
      for (final app in SyncApp.values)
        app: ref.watch(backupFolderUriProvider(app)).value,
    };
    final settings =
        ref.watch(autoSyncSettingsProvider).value ?? AutoSyncSettings.defaults;
    final deviceName = ref.watch(deviceNameProvider).value;
    final version = ref.watch(_versionProvider).value;
    final themeMode = ref.watch(themeModeProvider);
    final backupReady = connected && folders.values.any((f) => f != null);

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          const SliverAppBar.large(title: Text('Settings')),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            sliver: SliverList.list(
              children: [
                Section(
                  title: 'Account',
                  children: [
                    ListTile(
                      leading: UserAvatar(username: username),
                      title: Text(
                        username == null ? 'Your account' : '@$username',
                      ),
                      subtitle: email == null ? null : Text(email),
                    ),
                  ],
                ),
                Section(
                  title: 'Auto-sync',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.schedule),
                      title: const Text('Auto-backup'),
                      subtitle: Text(settings.autoBackup.label),
                      enabled: backupReady,
                      onTap: () => _pickAutoBackup(context, ref, settings),
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.downloading),
                      title: const Text('Auto-pull'),
                      subtitle: const Text(
                        'Get newer backups from your other phones',
                      ),
                      value: settings.autoPull,
                      onChanged: backupReady
                          ? (on) => _save(ref, settings.copyWith(autoPull: on))
                          : null,
                    ),
                    ListTile(
                      leading: const Icon(Icons.smartphone),
                      title: const Text('This phone'),
                      subtitle: Text(
                        deviceName == null
                            ? '…'
                            : '$deviceName — shown on your other phones',
                      ),
                      onTap: deviceName == null
                          ? null
                          : () => _rename(context, ref, deviceName),
                    ),
                  ],
                ),
                Section(
                  title: 'Backup storage',
                  children: [
                    ListTile(
                      leading: Icon(destination?.icon ?? Icons.cloud_off),
                      title: Text(destination?.label ?? 'Not chosen yet'),
                      subtitle: Text(switch (destination) {
                        null => 'Choose where your apps back up',
                        BackupDestination.github =>
                          connected
                              ? '${login == null ? '' : '@$login · '}'
                                    '${AppConfig.backupRepoName} · one private repo, a folder per app'
                              : 'Not connected on this phone',
                        BackupDestination.googleDrive =>
                          driveEmail == null
                              ? 'Not connected on this phone'
                              : '$driveEmail · ${AppConfig.backupRepoName} folder',
                        BackupDestination.exoCloud =>
                          connected
                              ? 'End-to-end encrypted · free during beta'
                              : 'Locked on this phone',
                      }),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              const ChooseDestinationScreen(changing: true),
                        ),
                      ),
                    ),
                    if (destination == BackupDestination.github &&
                        connected &&
                        login != null)
                      ListTile(
                        leading: const Icon(Icons.open_in_new),
                        title: const Text('Open the repo'),
                        onTap: () => launchUrl(
                          Uri.parse(
                            'https://github.com/$login/'
                            '${AppConfig.backupRepoName}',
                          ),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                    if (destination == BackupDestination.googleDrive &&
                        driveEmail != null)
                      ListTile(
                        leading: const Icon(Icons.open_in_new),
                        title: const Text('Open in Google Drive'),
                        onTap: () => _openDriveFolder(ref),
                      ),
                    if (destination == BackupDestination.exoCloud && connected)
                      ListTile(
                        leading: const Icon(Icons.key_outlined),
                        title: const Text('Show recovery key'),
                        subtitle: const Text(
                          'Needed to restore on a new phone',
                        ),
                        onTap: () => _showRecoveryKey(context, ref),
                      ),
                    for (final MapEntry(key: app, value: uri)
                        in folders.entries)
                      if (uri != null)
                        ListTile(
                          leading: const Icon(Icons.folder_open),
                          title: Text('${app.name} backup folder'),
                          subtitle: Text(_folderLabel(uri)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _changeFolder(ref, app),
                        ),
                  ],
                ),
                Section(
                  title: 'AI apps',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.auto_awesome_outlined),
                      title: const Text('Connect to Claude, ChatGPT & more'),
                      subtitle: const Text('MCP server address and setup'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AiConnectScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                Section(
                  title: 'Appearance',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.contrast),
                      title: const Text('Theme'),
                      subtitle: Text(themeMode.label),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _pickTheme(context, ref, themeMode),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                _AboutCard(version: version),
                Section(
                  title: 'ExoSynk Labs',
                  children: [
                    _LinkTile(
                      icon: Icons.language,
                      title: 'Website',
                      subtitle: 'exosynk.com',
                      url: Links.exosynk,
                    ),
                    _LinkTile(
                      icon: Icons.apps_outlined,
                      title: 'More from ExoSynk Labs',
                      subtitle: 'XPENC, FITNS, PLANR and more',
                      url: Links.exosynkLabs,
                    ),
                    _LinkTile(
                      icon: Icons.groups_outlined,
                      title: 'ExoSynk Labs on GitHub',
                      subtitle: 'github.com/ExoSynkLabs',
                      url: Links.exosynkLabsGithub,
                    ),
                  ],
                ),
                Section(
                  title: 'Help & feedback',
                  children: [
                    _LinkTile(
                      icon: Icons.code,
                      title: 'Source code',
                      subtitle: 'Open source on GitHub',
                      url: Links.source,
                    ),
                    _LinkTile(
                      icon: Icons.system_update_outlined,
                      title: 'Check for updates',
                      subtitle: 'Latest release on GitHub',
                      url: Links.releases,
                    ),
                    _LinkTile(
                      icon: Icons.bug_report_outlined,
                      title: 'Report a bug',
                      url: Links.reportBug,
                    ),
                    _LinkTile(
                      icon: Icons.lightbulb_outline,
                      title: 'Request a feature',
                      url: Links.requestFeature,
                    ),
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: const Text('Open-source licences'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: 'CONECTR',
                        applicationVersion: version,
                        applicationLegalese:
                            'Made by ExoSynk Labs · MIT License',
                      ),
                    ),
                  ],
                ),
                Section(
                  children: [
                    ListTile(
                      leading: Icon(
                        Icons.logout,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      title: Text(
                        'Sign out',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      onTap: () => _signOut(context, ref),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SliverToBoxAdapter(child: _Footer()),
        ],
      ),
    );
  }
}

/// `content://…/tree/primary%3ADownload%2FBACKUP%20XPENC` → `Download/BACKUP XPENC`.
String _folderLabel(String treeUri) {
  final decoded = Uri.decodeComponent(treeUri.split('/tree/').last);
  return decoded.contains(':') ? decoded.split(':').last : decoded;
}

Future<void> _save(WidgetRef ref, AutoSyncSettings settings) async {
  await ref.read(autoSyncSettingsProvider.notifier).save(settings);
  if (settings.anyOn) await AppNotifications.requestPermission();
}

Future<void> _pickAutoBackup(
  BuildContext context,
  WidgetRef ref,
  AutoSyncSettings settings,
) async {
  final picked = await showModalBottomSheet<AutoBackup>(
    context: context,
    builder: (context) => SafeArea(
      child: RadioGroup<AutoBackup>(
        groupValue: settings.autoBackup,
        onChanged: (mode) => Navigator.of(context).pop(mode),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Auto-backup',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            for (final mode in AutoBackup.values)
              RadioListTile<AutoBackup>(
                value: mode,
                title: Text(mode.label),
                subtitle: Text(mode.description),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (picked != null) await _save(ref, settings.copyWith(autoBackup: picked));
}

Future<void> _rename(
  BuildContext context,
  WidgetRef ref,
  String current,
) async {
  final controller = TextEditingController(text: current);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('This phone\'s name'),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: 40,
        decoration: const InputDecoration(
          helperText: 'Shown as "from …" on your other phones',
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  controller.dispose();
  if (name == null) return;
  await ref.read(deviceIdentityProvider).rename(name);
  ref.invalidate(deviceNameProvider);
}

Future<void> _changeFolder(WidgetRef ref, SyncApp app) async {
  final uri = await ref.read(backupFolderServiceProvider).pickBackupFolder();
  if (uri == null) return;
  final store = ref.read(secureStoreProvider);
  await store.setBackupFolderUri(uri, app: app);
  // A lost-folder problem is what choosing it again fixes; anything else
  // will simply be recorded again on the next run.
  await store.updateSyncState((s) => s.clearProblem(), app: app);
  ref.invalidate(backupFolderUriProvider(app));
}

Future<void> _signOut(BuildContext context, WidgetRef ref) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Sign out?'),
      content: const Text(
        'Stops auto-sync on this phone and forgets its backup connection and '
        'folder. Your account, username and backups stay where they are. '
        'With ExoCloud, have your recovery key ready to sign back in.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Sign out'),
        ),
      ],
    ),
  );
  if (confirmed == true) await ref.read(authServiceProvider).signOut();
}

Future<void> _pickTheme(
  BuildContext context,
  WidgetRef ref,
  ThemeMode current,
) async {
  final picked = await showModalBottomSheet<ThemeMode>(
    context: context,
    builder: (context) => SafeArea(
      child: RadioGroup<ThemeMode>(
        groupValue: current,
        onChanged: (mode) => Navigator.of(context).pop(mode),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Theme',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            for (final mode in ThemeMode.values)
              RadioListTile<ThemeMode>(value: mode, title: Text(mode.label)),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (picked != null) await ref.read(themeModeProvider.notifier).set(picked);
}

Future<void> _openUrl(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

class _LinkTile extends StatelessWidget {
  const _LinkTile({
    required this.icon,
    required this.title,
    required this.url,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String url;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: const Icon(Icons.open_in_new, size: 20),
      onTap: () => _openUrl(url),
    );
  }
}

/// The app's identity: logo, name, version, and who makes it.
class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.version});

  final String? version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
        child: Column(
          children: [
            Image.asset(
              'assets/logo.png',
              height: 40,
              color: scheme.onSurface,
              semanticLabel: 'CONECTR logo',
            ),
            const SizedBox(height: 16),
            Text(
              'CONECTR',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              version == null ? 'Version …' : 'Version $version',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'The online companion for offline-first apps. Your apps stay '
              'offline; CONECTR backs them up to your own GitHub and syncs '
              'them across your phones.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => _openUrl(Links.exosynkLabs),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.outlineVariant),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text.rich(
                  TextSpan(
                    text: 'Powered by ',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                    children: [
                      TextSpan(
                        text: 'ExoSynk Labs',
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
      child: Text(
        'CONECTR is an ExoSynk Labs project.\n'
        'Free and open source under the MIT License.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

Future<void> _openDriveFolder(WidgetRef ref) async {
  final id = await ref.read(secureStoreProvider).getDriveRootFolderId();
  await launchUrl(
    Uri.parse(
      id == null
          ? 'https://drive.google.com/drive/my-drive'
          : 'https://drive.google.com/drive/folders/$id',
    ),
    mode: LaunchMode.externalApplication,
  );
}

Future<void> _showRecoveryKey(BuildContext context, WidgetRef ref) async {
  final key = await ref.read(secureStoreProvider).getExoCloudKey();
  if (key == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) =>
        RecoveryKeyDialog(recoveryKey: ExoCloudCrypto.toRecoveryKey(key)),
  );
}
