import 'package:flutter/material.dart';

import '../apps/app_catalog.dart';

/// An app's own launcher icon, so it's recognised from the home screen.
class AppIcon extends StatelessWidget {
  const AppIcon({super.key, required this.app, this.size = 44});

  final LinkedApp app;
  final double size;

  @override
  Widget build(BuildContext context) {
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
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: Image.asset(
          app.icon,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}
