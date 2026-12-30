import 'package:flutter/material.dart';

import '../../core/widgets/app_page.dart';
import '../../core/widgets/link_mark.dart';
import '../../core/widgets/sync_icon_button.dart';
import 'activity.dart';

/// Everything that's going on, in one slim bar. Plain while all is well;
/// inverted when something waits on the user, red when backups stopped.
class ActivityBar extends StatelessWidget {
  const ActivityBar({
    super.key,
    required this.activity,
    required this.syncing,
    required this.onTap,
    required this.onSync,
  });

  final Activity activity;
  final bool syncing;
  final VoidCallback? onTap;

  /// Null while there's nothing to sync.
  final VoidCallback? onSync;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (background, foreground) = switch (activity.kind) {
      ActivityKind.problem => (scheme.errorContainer, scheme.onErrorContainer),
      ActivityKind.waiting => (scheme.primary, scheme.onPrimary),
      _ => (scheme.surfaceContainerLow, scheme.onSurface),
    };
    final when = activity.when;

    return Material(
      color: background,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
            child: Row(
              children: [
                LinkMark(
                  linked: activity.kind != ActivityKind.empty,
                  color: foreground,
                  height: 13,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: activity.text,
                      children: [
                        if (when != null)
                          TextSpan(
                            text: '  $when',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    maxLines: hasLargeText(context) ? 4 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: foreground,
                    ),
                  ),
                ),
                if (activity.more > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      '+${activity.more}',
                      semanticsLabel: 'and ${activity.more} more',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: foreground,
                      ),
                    ),
                  ),
                if (onSync != null)
                  SyncIconButton(
                    spinning: syncing,
                    color: foreground,
                    onPressed: onSync!,
                  )
                else
                  SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.chevron_right, color: foreground),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
