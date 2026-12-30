import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Text is big enough (Android's font size setting) that things side by
/// side no longer fit, and should go under each other.
bool hasLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) >= 14;

/// Every page with a title and a list under it. One place for what makes a
/// page fully visible on any phone: it always scrolls, ends above Android's
/// navigation bar, keeps clear of a camera cutout when sideways, and doesn't
/// stretch across a tablet.
class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    required this.title,
    this.actions,
    this.onRefresh,
    required this.children,
  });

  final Widget title;
  final List<Widget>? actions;

  /// Pull down to refresh, when given.
  final Future<void> Function()? onRefresh;

  /// Each as wide as the page.
  final List<Widget> children;

  static const _maxWidth = 640.0;
  static const _side = 16.0;

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width - insets.horizontal;
    final side = math.max(_side, (width - _maxWidth) / 2);

    Widget list = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverAppBar(
          pinned: true,
          toolbarHeight: 64,
          // In line with the section titles below.
          titleSpacing: Navigator.canPop(context) ? 0 : side + 4,
          title: title,
          actions: actions == null
              ? null
              : [...actions!, SizedBox(width: math.max(4, side - 12))],
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            side + insets.left,
            4,
            side + insets.right,
            24 + insets.bottom,
          ),
          sliver: SliverList.list(children: children),
        ),
      ],
    );
    if (onRefresh != null) {
      list = RefreshIndicator(
        onRefresh: onRefresh!,
        // Below the title bar, which stays put.
        edgeOffset: 64 + insets.top,
        child: list,
      );
    }
    return Scaffold(body: list);
  }
}

/// One step of signing in or setting up: a picture, what it's about, and
/// what to tap. In the middle when it fits, scrolling when it doesn't.
class StepPage extends StatelessWidget {
  const StepPage({
    super.key,
    this.title,
    this.actions,
    required this.picture,
    required this.heading,
    required this.text,
    this.error,
    required this.children,
  });

  /// In the title bar; no bar without one.
  final String? title;
  final List<Widget>? actions;
  final Widget picture;
  final String heading;
  final String text;

  /// What went wrong, under the buttons.
  final String? error;

  /// The buttons, each as wide as the page.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: title == null
          ? null
          : AppBar(
              toolbarHeight: 64,
              titleSpacing: Navigator.canPop(context) ? 0 : null,
              title: BarTitle(title!),
              actions: actions,
            ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: math.max(0, box.maxHeight - 48),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(child: picture),
                      const SizedBox(height: 20),
                      Text(
                        heading,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        text,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 28),
                      ...children,
                      if (error != null) ...[
                        const SizedBox(height: 16),
                        ErrorText(error!),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A title that shrinks when it's too long for its bar: the name of an app
/// the user added can be.
class BarTitle extends StatelessWidget {
  const BarTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text(text),
  );
}

/// Muted words under a page's title, saying what the page is for.
class PageIntro extends StatelessWidget {
  const PageIntro(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class ErrorText extends StatelessWidget {
  const ErrorText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  );
}

/// Two buttons side by side, or under each other when their text wouldn't
/// fit on one line: a narrow phone, or large text.
class ButtonPair extends StatelessWidget {
  const ButtonPair({super.key, required this.first, this.second});

  final Widget first;
  final Widget? second;

  @override
  Widget build(BuildContext context) {
    final second = this.second;
    return LayoutBuilder(
      builder: (context, box) {
        if (second == null || box.maxWidth < 320 || hasLargeText(context)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              if (second != null) ...[const SizedBox(height: 8), second],
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: first),
            const SizedBox(width: 8),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}
