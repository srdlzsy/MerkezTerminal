import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

void main() {
  for (final failLookup in [false, true]) {
    testWidgets(
      'pending lookup prevents prepare and submit, unlocks after lookup (failure: $failLookup)',
      (tester) async {
        final lookup = Completer<void>();
        var prepared = 0;
        var submitted = 0;
        late BuildContext formContext;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => openTerminalCreatePage<String>(
                    context: context,
                    title: 'Create',
                    onSubmit: (_) async {
                      submitted++;
                      return true;
                    },
                    builder: (context) {
                      formContext = context;
                      return Column(
                        children: [
                          TextButton(
                            onPressed: () async {
                              try {
                                await TerminalCreateSubmitScope.runLookup(
                                  context,
                                  () => lookup.future,
                                );
                              } catch (_) {
                                /* The field owns its lookup error message. */
                              }
                            },
                            child: const Text('Ara'),
                          ),
                          TerminalFormActionRow(
                            cancel: const Text('Vazgec'),
                            submit: FilledButton(
                              onPressed: () => TerminalCreateSubmitScope.submit(
                                context,
                                'request',
                                prepare: () async {
                                  prepared++;
                                },
                              ),
                              child: const Text('Kaydet'),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  child: const Text('Yeni'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Yeni'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ara'));
        await tester.pump();
        expect(TerminalCreateSubmitScope.hasPendingLookup(formContext), isTrue);
        // Direct invocation also covers hardware/custom save actions.
        expect(
          await TerminalCreateSubmitScope.submit(
            formContext,
            'request',
            prepare: () async {
              prepared++;
            },
          ),
          isFalse,
        );
        expect(prepared, 0);
        expect(submitted, 0);
        if (failLookup) {
          lookup.completeError(StateError('lookup failed'));
        } else {
          lookup.complete();
        }
        await tester.pumpAndSettle();
        expect(
          TerminalCreateSubmitScope.hasPendingLookup(formContext),
          isFalse,
        );
        await tester.tap(find.text('Kaydet'));
        await tester.pumpAndSettle();
        expect(prepared, 1);
        expect(submitted, 1);
      },
    );
  }

  for (final size in [const Size(240, 480), const Size(320, 533)]) {
    testWidgets('draft warning is readable and retry clears it on $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var retries = 0;
      late BuildContext formContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openTerminalCreatePage<String>(
                  context: context,
                  title: 'Create',
                  onSubmit: (_) async => false,
                  builder: (context) {
                    formContext = context;
                    return const Text('Form');
                  },
                ),
                child: const Text('Yeni'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Yeni'));
      await tester.pumpAndSettle();
      TerminalCreateSubmitScope.reportDraftPersistence(
        formContext,
        StateError('full'),
        retry: () async {
          retries++;
          if (retries == 1) throw StateError('still full');
        },
      );
      await tester.pump();
      expect(
        find.textContaining('Taslak cihaza kaydedilemedi'),
        findsOneWidget,
      );
      await tester.tap(find.text('Tekrar Dene'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Taslak cihaza kaydedilemedi'),
        findsOneWidget,
      );
      await tester.tap(find.text('Tekrar Dene'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Taslak cihaza kaydedilemedi'), findsNothing);
      expect(retries, 2);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'local save does not imply a server write while storage is busy',
    (tester) async {
      final saved = Completer<bool>();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  unawaited(
                    openTerminalCreatePage<String>(
                      context: context,
                      title: 'Offline Sayim',
                      localSaveOnly: true,
                      builder: (context) => FilledButton(
                        onPressed: () =>
                            TerminalCreateSubmitScope.submit(context, 'yerel'),
                        child: const Text('Cihaza Kaydet'),
                      ),
                      onSubmit: (_) => saved.future,
                    ),
                  );
                },
                child: const Text('Yeni'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Yeni'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cihaza Kaydet'));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Cihaza kaydediliyor...'), findsOneWidget);
      expect(find.textContaining('Mikro sonucu'), findsNothing);
      expect(find.text('Sunucuya gonderiliyor...'), findsNothing);
      saved.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Yeni'), findsOneWidget);
    },
  );

  testWidgets('keeps create form open until inline submit succeeds', (
    tester,
  ) async {
    final firstDecision = Completer<bool>();
    var submitCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: TextButton(
                onPressed: () {
                  unawaited(
                    openTerminalCreatePage<String>(
                      context: context,
                      title: 'Yeni Kayit',
                      builder: (context) => Center(
                        child: FilledButton(
                          onPressed: () => TerminalCreateSubmitScope.submit(
                            context,
                            'istek',
                          ),
                          child: const Text('Kaydet'),
                        ),
                      ),
                      onSubmit: (request) async {
                        submitCount += 1;
                        expect(request, 'istek');
                        if (submitCount == 1) {
                          return firstDecision.future;
                        }
                        return true;
                      },
                    ),
                  );
                },
                child: const Text('Yeni'),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('Yeni'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(submitCount, 1);
    expect(find.text('Kaydet'), findsOneWidget);
    expect(find.text('Sunucuya gonderiliyor...'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text('2 sn'), findsOneWidget);
    expect(
      find.textContaining('Sunucudan kayit sonucu bekleniyor'),
      findsOneWidget,
    );

    firstDecision.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('Kaydet'), findsOneWidget);

    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(submitCount, 2);
    expect(find.text('Kaydet'), findsNothing);
    expect(find.text('Yeni'), findsOneWidget);
  });

  testWidgets('unlocks save after an unexpected submit error', (tester) async {
    var submitCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                unawaited(
                  openTerminalCreatePage<String>(
                    context: context,
                    title: 'Yeni Kayit',
                    builder: (context) => Center(
                      child: FilledButton(
                        onPressed: () =>
                            TerminalCreateSubmitScope.submit(context, 'istek'),
                        child: const Text('Kaydet'),
                      ),
                    ),
                    onSubmit: (_) async {
                      submitCount += 1;
                      if (submitCount == 1) {
                        throw StateError('test error');
                      }
                      return true;
                    },
                  ),
                );
              },
              child: const Text('Yeni'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Yeni'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(submitCount, 1);
    expect(find.text('Kaydet'), findsOneWidget);
    expect(find.textContaining('Bilgiler ekranda korunuyor'), findsOneWidget);
    expect(find.textContaining('Sonucu kontrol etmeden'), findsOneWidget);

    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(submitCount, 2);
    expect(find.text('Yeni'), findsOneWidget);
  });

  testWidgets('locks the create page while local data is prepared', (
    tester,
  ) async {
    final preparation = Completer<void>();
    var submitCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                unawaited(
                  openTerminalCreatePage<String>(
                    context: context,
                    title: 'Yeni Kayit',
                    builder: (context) => Center(
                      child: FilledButton(
                        onPressed: () => TerminalCreateSubmitScope.submit(
                          context,
                          'istek',
                          prepare: () => preparation.future,
                        ),
                        child: const Text('Kaydet'),
                      ),
                    ),
                    onSubmit: (_) async {
                      submitCount += 1;
                      return false;
                    },
                  ),
                );
              },
              child: const Text('Yeni'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Yeni'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pump();

    expect(submitCount, 0);
    expect(find.text('Bilgiler hazirlaniyor...'), findsOneWidget);

    preparation.complete();
    await tester.pumpAndSettle();

    expect(submitCount, 1);
    expect(find.text('Kaydet'), findsOneWidget);
  });

  testWidgets('does not submit when local preparation fails and unlocks save', (
    tester,
  ) async {
    var prepareCount = 0;
    var submitCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                unawaited(
                  openTerminalCreatePage<String>(
                    context: context,
                    title: 'Yeni Kayit',
                    builder: (context) => Center(
                      child: FilledButton(
                        onPressed: () => TerminalCreateSubmitScope.submit(
                          context,
                          'istek',
                          prepare: () async {
                            prepareCount += 1;
                            if (prepareCount == 1) {
                              throw StateError('local storage unavailable');
                            }
                          },
                        ),
                        child: const Text('Kaydet'),
                      ),
                    ),
                    onSubmit: (_) async {
                      submitCount += 1;
                      return true;
                    },
                  ),
                );
              },
              child: const Text('Yeni'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Yeni'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(prepareCount, 1);
    expect(submitCount, 0);
    expect(find.text('Kaydet'), findsOneWidget);
    expect(find.textContaining('Islem sunucuya gonderilmedi'), findsOneWidget);

    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(prepareCount, 2);
    expect(submitCount, 1);
    expect(find.text('Yeni'), findsOneWidget);
  });
}
