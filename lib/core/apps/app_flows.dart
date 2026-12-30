import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../ai/ai_files.dart';

/// What ExoMaps and ORBTR pass on through Connector on this phone. Told by
/// the files the providers keep in `filesDir`: each one is there while its
/// switch in the app is on, and deleted when it's turned off (see
/// `ExomapsProvider.kt`, `PlaceNews.kt` and `AiHandoff.kt`).
class AppFlows {
  const AppFlows({
    this.tripsToFitns = false,
    this.placesToPlanr = false,
    this.exomapsToAi = false,
    this.logsToXpenc = false,
    this.logsToFitns = false,
  });

  /// ExoMaps' "Share walks and rides with FITNS".
  final bool tripsToFitns;

  /// ExoMaps' "Tell PLANR when I arrive or leave".
  final bool placesToPlanr;

  /// ExoMaps' "Share with AI apps".
  final bool exomapsToAi;

  /// XPENC and FITNS take ORBTR's tag logs the way they take an AI app's
  /// suggestions, so these are on when that is on in XPENC and FITNS.
  final bool logsToXpenc;
  final bool logsToFitns;

  static Future<AppFlows> read([Future<Directory> Function()? root]) async {
    final dir = (await (root ?? getApplicationSupportDirectory)()).path;
    final ai = AiFiles(root);

    Future<bool> shares(AiApp app) async =>
        !await ai.sharingOff(app) && await ai.snapshot(app) != null;
    Future<bool> takesSuggestions(AiApp app) async =>
        await shares(app) && _tapsAllowed((await ai.snapshot(app))?.data);

    return AppFlows(
      tripsToFitns: File('$dir/exomaps/trips.json').existsSync(),
      placesToPlanr: File('$dir/exomaps/places.json').existsSync(),
      exomapsToAi: await shares(AiApp.exomaps),
      logsToXpenc: await takesSuggestions(AiApp.xpenc),
      logsToFitns: await takesSuggestions(AiApp.fitns),
    );
  }

  /// XPENC has its own switch for tags; the others go by the AI apps' one.
  static bool _tapsAllowed(Map<String, Object?>? copy) {
    if (copy == null) return false;
    final taps = copy['taps'];
    return taps == null ? copy['canSuggest'] != false : taps != 'off';
  }
}
