import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mock_provider.dart';
import '../providers/stock_profile.dart';
import '../services/analytics_logger.dart';
import '../services/bt_bridge.dart';
import '../services/platform_provider.dart';
import '../services/recovery_service.dart';

/// A feature's state in `tech_pack_config.json`, as the MoveOS 5.0.x
/// dashboard reads `featureListV2` (`TechPackConfigManager`): ON_PURCHASED
/// and ON_FREE are enabled, ON_TRIAL a trial, anything else disabled.
enum TechPackState { enabled, trial, disabled }

/// What the scooter's tech pack says, as far as its own dashboard acts on it.
/// Fail open: a file that could not be read, or a feature it does not name,
/// counts as enabled, as stock counts an absent feature.
class TechPack {
  const TechPack({this.source = 'none', this.features = const {}, this.hides = false});

  /// Nothing read (yet, or ever): everything allowed.
  static const unread = TechPack();

  /// `file`, `diagnostics` or `none`.
  final String source;
  final Map<String, TechPackState> features;

  /// Whether this software's dashboard hides anything for a disabled
  /// feature: 5.0.x's `featureListV2` does; the 4.6.14 / 7.1.30
  /// `featureList` only draws badges.
  final bool hides;

  bool get read => source != 'none';

  /// Trial counts as enabled (`TechPackConfigParams.isFeatureEnabled`).
  bool allows(String feature) => !hides || features[feature] != TechPackState.disabled;

  /// Features this software's dashboard would hide, for the log.
  List<String> get disabled => !hides ? const [] : ([for (final e in features.entries) if (e.value == TechPackState.disabled) e.key]..sort());

  /// The file's text in the format this software's dashboard reads
  /// ([StockProfile.techPackFeatureList]). Stops at the first bad
  /// entry and keeps those before it, as 5.0.x does; null when the text is
  /// not JSON at all.
  static TechPack? parse(String text, {required String list, required String source}) {
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final entries = json[list];
    final features = <String, TechPackState>{};
    if (entries is List) {
      for (final e in entries) {
        if (e is! Map || e['feature'] is! String || e['featureStatus'] is! String) break;
        features[e['feature'] as String] = switch (e['featureStatus']) {
          'ON_PURCHASED' || 'ON_FREE' => TechPackState.enabled,
          'ON_TRIAL' => TechPackState.trial,
          _ => TechPackState.disabled,
        };
      }
    }
    return TechPack(source: source, features: features, hides: list == StockProfile.techPackListV2);
  }
}

final techPackProvider = NotifierProvider<TechPackNotifier, TechPack>(TechPackNotifier.new);

/// Reads `tech_pack_config.json` the way the stock dashboard finds it
/// (`/data/ola/config/`, else `/vendor/etc/config/`): directly when this
/// app may, else through the diagnostics server's shell, never written.
/// Read at start and again at each unlock (stock re-reads on the OTA app's
/// broadcast, which only holders of its permission get).
class TechPackNotifier extends Notifier<TechPack> {
  var _reading = false;

  @override
  TechPack build() {
    ref.listen(vehicleProvider.select((v) => v.hhmisConnected && !v.locked), (was, now) {
      if (now && was != true) refresh();
    });
    return TechPack.unread;
  }

  Future<void> refresh() async {
    final software = ref.read(vehicleProvider.notifier).software.value;
    if (software == null || _reading) return;
    _reading = true;
    final profile = StockProfile.of(software);
    try {
      await _techPack(profile);
      if (profile.tpmsToggleCommand != null) await _somConfig(profile);
    } finally {
      _reading = false;
    }
  }

  Future<String?> _text(({String? path, String? text, bool denied, bool missing}) answer) async {
    if (answer.text != null || !answer.denied || answer.path == null) return answer.text;
    return recoveryService.readTechPackConfig(answer.path!);
  }

  Future<void> _techPack(StockProfile profile) async {
    try {
      final list = profile.techPackFeatureList;
      final answer = await ref.read(platformServiceProvider).readTechPackConfig();
      final text = await _text(answer);
      final source = answer.text != null ? 'file' : 'diagnostics';
      final parsed = text == null ? null : TechPack.parse(text, list: list, source: source);
      final next = parsed ?? TechPack.unread;
      logEvent('tech_pack', 'read', {
        'path': answer.path,
        'source': parsed == null ? 'none' : source,
        'why': parsed != null ? null : answer.missing ? 'missing' : text == null ? 'unreadable' : 'not_json',
        'list': list,
        'features': parsed?.features.length,
        'disabled': next.disabled,
      });
      if (!ref.mounted) return;
      state = next;
      // 5.0.x hands HPMS what it read after every read of a file that is
      // there, an empty list when it was not JSON (`sendTechPackDetails`).
      if (list == StockProfile.techPackListV2 && text != null) await _sendToProfile(parsed ?? TechPack.unread);
    } on PlatformException catch (e) {
      logEvent('tech_pack', 'read', {'source': 'none', 'why': e.code});
    }
  }

  Future<void> _sendToProfile(TechPack pack) async {
    try {
      final count = await ref.read(btBridgeProvider).invoke('hpmsTechPack', {
        'features': [
          for (final e in pack.features.entries) [e.key, e.value != TechPackState.disabled],
        ],
      });
      logEvent('tech_pack', 'sent_to_profile', {'count': count});
    } catch (e) {
      logEvent('tech_pack', 'sent_to_profile', {'error': e is PlatformException ? e.code : e.runtimeType.toString()});
    }
  }

  Future<void> _somConfig(StockProfile profile) async {
    try {
      final answer = await ref.read(platformServiceProvider).readStockConfig(profile.somApplicationConfigPaths);
      final text = await _text(answer);
      final tpms = SomConfig.tpmsAllowed(text);
      logEvent('tech_pack', 'som_config', {
        'path': answer.path,
        'tpms': tpms,
        'why': text != null ? null : answer.missing ? 'missing' : 'unreadable',
      });
      if (!ref.mounted) return;
      ref.read(somTpmsProvider.notifier).set(tpms);
      if (tpms == false) ref.read(vehicleProvider.notifier).tpmsOffByConfig();
    } on PlatformException catch (e) {
      logEvent('tech_pack', 'som_config', {'why': e.code});
    }
  }
}

/// `som_application_config.json`'s `HMI.enable_tpms_feature`, as 5.0.x and
/// 7.1.30 apply it (`SettingsInfoManager.onCotaConfigUpdate` /
/// `handleTPMSVisibility`): null when nothing is decided (no file, not
/// JSON, or `enableAiAutoIndicatorOff` on, in which case stock never gets
/// to the tyre check), false when off or missing (a missing key reads as
/// false there).
abstract final class SomConfig {
  static bool? tpmsAllowed(String? text) {
    if (text == null) return null;
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    final hmi = json is Map ? json['HMI'] : null;
    if (hmi is! Map) return false;
    if (hmi['enableAiAutoIndicatorOff'] == true) return null;
    final on = hmi['enable_tpms_feature'];
    return on is bool ? on : false;
  }
}

final somTpmsProvider = NotifierProvider<SomTpms, bool?>(SomTpms.new);

/// Whether the scooter's config allows tyre pressure; null until read.
class SomTpms extends Notifier<bool?> {
  @override
  bool? build() => null;

  void set(bool? allowed) => state = allowed;
}
