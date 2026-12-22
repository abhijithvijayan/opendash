import 'dart:convert';

/// The over-the-air update link config the companion hands over in
/// `link-pending.json` (the companion's `lib/scooter/link_handoff.dart` and
/// control plane build the same shape). OpenDash reads it, keeps it, and brings
/// the link up on the scooter's own data when it is not on Wi-Fi. [params] are
/// opaque here and pass straight to the transport.
class LinkConfig {
  const LinkConfig({
    required this.rotationId,
    required this.ttlSec,
    required this.transport,
    required this.endpoints,
    this.params = const {},
  });

  final String rotationId;
  final int ttlSec;
  final String transport;
  final List<String> endpoints;
  final Map<String, Object?> params;

  /// False is the kill switch: config given, but no endpoints to use.
  bool get usable => endpoints.isNotEmpty;

  /// The `config` shape again, for caching it and for handing it to the engine
  /// (`linkStart`). Round-trips through [fromJson].
  Map<String, Object?> toJson() => {
        'v': 1,
        'rotationId': rotationId,
        'ttlSec': ttlSec,
        'transport': transport,
        'endpoints': endpoints,
        if (params.isNotEmpty) 'params': params,
      };

  static LinkConfig? fromJson(Object? v) {
    if (v is! Map) return null;
    final rotationId = v['rotationId'];
    final ttlSec = v['ttlSec'];
    final transport = v['transport'];
    final endpoints = v['endpoints'];
    if (rotationId is! String) return null;
    if (ttlSec is! int || ttlSec <= 0) return null;
    if (transport is! String || transport.isEmpty) return null;
    if (endpoints is! List || endpoints.any((e) => e is! String)) return null;
    final params = v['params'];
    return LinkConfig(
      rotationId: rotationId,
      ttlSec: ttlSec,
      transport: transport,
      endpoints: [for (final e in endpoints) e as String],
      params: params is Map ? params.cast<String, Object?>() : const {},
    );
  }
}

/// What the companion's `link-pending.json` says: whether the rider wants the
/// update link on, and the config to use (null when off, or when none was
/// given yet).
class LinkOffer {
  const LinkOffer({required this.enabled, this.config});
  final bool enabled;
  final LinkConfig? config;
}

/// Parses the companion's link handoff. Null on anything malformed, so a bad or
/// truncated file never turns the link on or off by accident.
LinkOffer? companionLinkOffer(String raw) {
  Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (json is! Map || json['v'] != 1) return null;
  final enabled = json['enabled'];
  if (enabled is! bool) return null;
  // Config is read only when the link is on; a disabled offer carries none.
  final config = enabled ? LinkConfig.fromJson(json['config']) : null;
  return LinkOffer(enabled: enabled, config: config);
}
