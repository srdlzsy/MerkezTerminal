import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = Platform.environment['FURPA_API_ROOT'];
  final api = File('${root ?? "../FurpaMerkezApı"}/docs/API_SOZLESMESI.json');
  final contract = File('API_SOZLESMESI.json').readAsStringSync();
  final spec = jsonDecode(contract) as Map<String, dynamic>;
  final paths = spec['paths'] as Map<String, dynamic>;

  if (root != null || api.existsSync()) {
    test('Terminal OpenAPI copy is in sync with the API repository', () {
      expect(
        contract.replaceAll('\r\n', '\n') ==
            api.readAsStringSync().replaceAll('\r\n', '\n'),
        isTrue,
        reason: 'API_SOZLESMESI.json dosyasını API deposundan güncelleyin.',
      );
    });
  }

  test('Save request schemas support optional retry and similarity fields', () {
    void check(String path, String field, String type) {
      final post = paths[path]['post'];
      final schema =
          post['requestBody']['content']['application/json']['schema'];
      final name = (schema[r'$ref'] as String).split('/').last;
      final body = spec['components']['schemas'][name];
      final property = body['properties'][field];
      expect(property['format'] ?? property['type'], type);
      expect(body['required'] ?? [], isNot(contains(field)));
      expect(post['responses'], contains('409'));
    }

    check('/api/kasa-islemleri/etiket-belgeleri', 'clientRequestId', 'uuid');
    check(
      '/api/mal-kabul-islemleri/firma-mal-kabulleri',
      'checkSimilarReceipt',
      'boolean',
    );
  });

  test('Literal API calls use existing HTTP methods and paths', () {
    final calls = RegExp(
      r"\.(get|post|put|patch|delete)(?:JsonMap|JsonList|Bytes|CreateJsonMap)\(\s*((?:'[^']+'\s*)+)",
    );
    final parameter = RegExp(r'\$\{[^}]+\}|\$\w+|\{[^}]+\}');
    String normalize(String path) =>
        path.replaceAll(parameter, '{}').toLowerCase();
    final operations = {
      for (final path in paths.keys)
        for (final method in (paths[path] as Map).keys)
          '$method ${normalize(path)}',
    };
    final missing = <String>{};
    var checked = 0;
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      for (final match in calls.allMatches(file.readAsStringSync())) {
        final literal = match[2]!.trim().replaceAll(RegExp(r"'\s*'"), '');
        if (!literal.startsWith("'/api/")) continue;
        final path = literal.substring(1, literal.length - 1);
        final variants = path.contains(r'${kind.pathSegment}')
            ? ['zayiat-fisleri', 'masraf-fisleri']
            : path.contains(r'${direction.pathSegment}')
            ? ['gelen', 'giden']
            : [''];
        for (final variant in variants) {
          final expanded = path
              .replaceAll(r'${kind.pathSegment}', variant)
              .replaceAll(r'${direction.pathSegment}', variant);
          final key = '${match[1]} ${normalize(expanded)}';
          if (!operations.contains(key)) missing.add('${file.path} $key');
          checked++;
        }
      }
    }
    expect(checked, greaterThan(0));
    expect(missing, isEmpty);
  });
}
