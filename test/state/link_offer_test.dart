import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/state/link_offer.dart';

String _payload({required bool enabled, Map<String, Object?>? config}) => jsonEncode({
      'v': 1,
      'from': 'companion',
      'enabled': enabled,
      if (config != null) 'config': config,
    });

const _config = {
  'v': 1,
  'rotationId': 'cfg-7',
  'ttlSec': 3600,
  'transport': 'masque',
  'endpoints': ['a.example', 'b.example'],
  'params': {'mtu': 1280},
};

void main() {
  group('companionLinkOffer', () {
    test('reads an enabled offer with config', () {
      final offer = companionLinkOffer(_payload(enabled: true, config: _config));
      expect(offer, isNotNull);
      expect(offer!.enabled, isTrue);
      expect(offer.config, isNotNull);
      expect(offer.config!.rotationId, 'cfg-7');
      expect(offer.config!.endpoints, ['a.example', 'b.example']);
      expect(offer.config!.params['mtu'], 1280);
      expect(offer.config!.usable, isTrue);
    });

    test('a disabled offer carries no config, even if one is present', () {
      final offer = companionLinkOffer(_payload(enabled: false, config: _config));
      expect(offer!.enabled, isFalse);
      expect(offer.config, isNull);
    });

    test('an empty endpoint list parses but is not usable (kill switch)', () {
      final offer = companionLinkOffer(_payload(enabled: true, config: {..._config, 'endpoints': <String>[]}));
      expect(offer!.config, isNotNull);
      expect(offer.config!.usable, isFalse);
    });

    test('enabled with missing/garbled config yields no config, offer still on', () {
      final offer = companionLinkOffer(_payload(enabled: true));
      expect(offer!.enabled, isTrue);
      expect(offer.config, isNull);
    });

    test('returns null on a missing enabled flag', () {
      expect(companionLinkOffer(jsonEncode({'v': 1, 'from': 'companion'})), isNull);
    });

    test('returns null on the wrong version', () {
      expect(companionLinkOffer(jsonEncode({'v': 2, 'enabled': true})), isNull);
    });

    test('returns null on malformed JSON', () {
      expect(companionLinkOffer('not json'), isNull);
    });
  });
}
