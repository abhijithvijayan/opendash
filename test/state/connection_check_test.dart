import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/services/mock_platform_service.dart';
import 'package:opendash/state/connection_check.dart';

void main() {
  test('the check says how each lookup and GitHub by address fared', () {
    final lines = ConnectionCheck.describe(MockPlatformService().networks);
    expect(lines, contains('  Name lookups: cloudflare answers 95ms · google no answer 4001ms'));
    expect(lines, contains('  api.github.com (by address): reached (HTTP 200) · answer 280ms'));
  });

  test('GitHub by address that does not answer, and a network without the new rows', () {
    final lines = ConnectionCheck.describe([
      {
        'transport': 'mobile',
        'direct': {'host': 'api.github.com', 'stage': 'https', 'failed_ms': 8001, 'error': 'SocketTimeoutException: timeout'},
      },
      {'transport': 'wifi'},
    ]);
    expect(lines, contains('  api.github.com (by address): no answer over HTTPS 8001ms · SocketTimeoutException: timeout'));
    expect(lines.where((l) => l.contains('Name lookups')), isEmpty);
  });

  test('rows as Android sends them (maps of Object? keys) are read too', () {
    final lines = ConnectionCheck.describe([
      {
        'transport': 'mobile',
        'resolvers': <Object?>[<Object?, Object?>{'name': 'quad9', 'ok': true, 'took_ms': 2529}],
        'direct': <Object?, Object?>{'host': 'api.github.com', 'stage': 'done', 'status': 200, 'https_ms': 383},
      },
    ]);
    expect(lines, contains('  Name lookups: quad9 answers 2529ms'));
    expect(lines, contains('  api.github.com (by address): reached (HTTP 200) · answer 383ms'));
  });

  test('the update mirror is named on screen, not by its address', () {
    final lines = ConnectionCheck.describe(MockPlatformService().networks);
    expect(lines.where((l) => l.contains('workers.dev')), isEmpty);
    expect(lines.where((l) => l.startsWith('  update mirror:')), hasLength(1));
  });

  test('how much of a large answer arrived, by each way of asking', () {
    final lines = ConnectionCheck.describe([
      {
        'transport': 'mobile',
        'volume': <Object?>[
          <Object?, Object?>{'what': 'github_by_address', 'status': 200, 'headers_ms': 410, 'bytes': 6144, 'done': false, 'ms': 8420, 'error': 'SocketTimeoutException: timeout'},
          <Object?, Object?>{'what': 'mirror', 'status': 200, 'headers_ms': 300, 'bytes': 48211, 'done': true, 'ms': 900},
          <Object?, Object?>{'what': 'github_by_address_ola_name', 'error': 'SocketTimeoutException: timeout', 'ms': 8001},
        ],
      },
    ]);
    expect(lines, contains('  A large answer, GitHub by address: stopped after 6 KB 8420ms · SocketTimeoutException: timeout'));
    expect(lines, contains('  A large answer, update mirror: all 47 KB 900ms'));
    expect(lines.where((l) => l.contains('ola')), isEmpty, reason: 'a row this build does not know is not shown');
  });
}
