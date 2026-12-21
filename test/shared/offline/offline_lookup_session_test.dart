import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_lookup_session.dart';

void main() {
  test('explicit offline lookup never starts a remote request', () async {
    final session = OfflineLookupSession(localOnly: true);
    var remoteCalls = 0;
    final result = await session.search(
      remote: () async {
        remoteCalls += 1;
        return ['server'];
      },
      local: () async => ['cached'],
    );
    expect(result, ['cached']);
    expect(remoteCalls, 0);
  });

  test('online lookup preserves server operation decisions', () async {
    final session = OfflineLookupSession();
    var localCalls = 0;
    expect(
      await session.search(
        remote: () async => ['zero acceptance required'],
        local: () async {
          localCalls += 1;
          return ['cached'];
        },
      ),
      ['zero acceptance required'],
    );
    expect(localCalls, 0);
  });

  test('connection loss is tried only once per form', () async {
    final session = OfflineLookupSession();
    var remoteCalls = 0;
    Future<List<String>> remote() async {
      remoteCalls += 1;
      throw const ApiException(statusCode: 0, title: 'Baglanti Hatasi');
    }

    for (var index = 0; index < 3; index += 1) {
      expect(
        await session.search(remote: remote, local: () async => ['cached']),
        ['cached'],
      );
    }
    expect(remoteCalls, 1);
    expect(session.isLocalOnly, isTrue);
  });

  test(
    'slow lookup falls back and late reply cannot replace local result',
    () async {
      final session = OfflineLookupSession(
        remoteTimeout: const Duration(milliseconds: 5),
      );
      final reply = Completer<List<String>>();
      expect(
        await session.search(
          remote: () => reply.future,
          local: () async => ['cached'],
        ),
        ['cached'],
      );
      reply.complete(['late server reply']);
      expect(
        await session.search(
          remote: () async => fail('remote must not be repeated'),
          local: () async => ['next cached'],
        ),
        ['next cached'],
      );
    },
  );

  for (final code in [400, 401, 403]) {
    test(
      'HTTP $code does not bypass server refusal through the catalog',
      () async {
        final session = OfflineLookupSession();
        var localCalls = 0;
        await expectLater(
          session.search<String>(
            remote: () async =>
                throw ApiException(statusCode: code, title: 'Islem reddedildi'),
            local: () async {
              localCalls += 1;
              return [];
            },
          ),
          throwsA(isA<ApiException>()),
        );
        expect(localCalls, 0);
        expect(session.isLocalOnly, isFalse);
      },
    );
  }
}
