import 'package:flutter/material.dart';

import '../apps/app_catalog.dart';

/// An app's own launcher icon, so it's recognised from the home screen. The
/// first letter of its name for one the user added.
class AppIcon extends StatelessWidget {
  const AppIcon({super.key, required this.app, this.size = 44});

  final LinkedApp app;
  final double size;

  @override
  Widget build(BuildContext context) {
    final icon = app.icon;
    final scheme = Theme.of(context).colorScheme;
    // The name is always beside it.
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.26),
        ),
        // Most of the icons are black: a line keeps their edge on a dark
        // card.
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.26),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: icon == null
            ? ColoredBox(
                color: scheme.surfaceContainerHigh,
                child: Center(
                  child: Text(
                    app.name.characters.first.toUpperCase(),
                    // It fills the icon; larger text is for reading.
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: size * 0.46,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
              )
            : Image.asset(
                icon,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
              ),
      ),
    );
  }
}
