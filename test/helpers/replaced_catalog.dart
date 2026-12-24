import 'dart:convert';
import 'dart:io';

/// The frozen catalogue with OpenAuto in it and Headunit Revived replaced
/// by it, as catalog/catalog.json says since 2026-12-24.
String replacedCatalogJson() {
  final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
  final apps = [
    for (final a in (doc['apps']! as List).cast<Map<String, Object?>>())
      if (a['id'] == 'android-auto')
        {
          ...a,
          'name': 'Headunit Revived',
          'shortName': 'Headunit',
          'appName': '',
          'hidden': true,
          'replacedBy': 'openauto',
          'description': 'Replaced by OpenAuto, made for this scooter. Get it from Apps, then remove this one',
        }
      else
        a,
  ];
  return jsonEncode({
    ...doc,
    'issued': (doc['issued']! as int) + 1,
    'apps': [
      {
        'id': 'openauto',
        'name': 'Android Auto',
        'shortName': 'Auto',
        'appName': 'OpenAuto',
        'package': openAutoPackage,
        'icon': 'android-auto',
        'description': "Your Android phone's maps, music and calls on this screen",
        'releaseUrl': 'https://github.com/abhijithvijayan/opendash-auto/releases',
        'signer': '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee',
        'license': 'AGPL-3.0',
        'asset': r'opendash-auto-.*\.apk',
        'requiresPhone': 'Needs an Android phone',
        'projection': true,
        'recommended': true,
      },
      ...apps,
    ],
  });
}

const headunitPackage = 'com.andrerinas.headunitrevived';
const openAutoPackage = 'in.abhijithvijayan.opendash.auto';
