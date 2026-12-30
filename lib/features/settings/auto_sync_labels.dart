import '../../core/backup/sync_rules.dart';

extension AutoBackupLabels on AutoBackup {
  String get label => switch (this) {
    AutoBackup.off => 'Off',
    AutoBackup.afterXpencBackup => 'After every new backup',
    AutoBackup.daily => 'Once a day',
    AutoBackup.weekly => 'Once a week',
  };

  String get description => switch (this) {
    AutoBackup.off => 'Only when you tap Upload now',
    AutoBackup.afterXpencBackup =>
      'Within about 15 minutes of an app making one',
    AutoBackup.daily => 'The newest one of each app, once a day',
    AutoBackup.weekly => 'The newest one of each app, once a week',
  };
}
