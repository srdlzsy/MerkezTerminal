import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/shared/widgets/section_card.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

void main() {
  testWidgets(
    'critical dock status remains visible on small PDA with keyboard',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: Size(320, 533),
                viewInsets: EdgeInsets.only(bottom: 220),
              ),
              child: TerminalCreateInputDock(
                compactChild: Text('Barcode input'),
                status: Text('Result uncertain: do not resend'),
                children: [Text('Collapsible document header')],
              ),
            ),
          ),
        ),
      );
      expect(find.text('Collapsible document header'), findsNothing);
      expect(find.text('Barcode input').hitTestable(), findsOneWidget);
      expect(
        find.text('Result uncertain: do not resend').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('compact info grid keeps two columns on a narrow PDA card', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 240,
              child: TerminalPdaInfoGrid(
                compact: true,
                items: <TerminalPdaInfo>[
                  TerminalPdaInfo(label: 'Belge', value: 'F56.100'),
                  TerminalPdaInfo(label: 'Miktar', value: '24'),
                  TerminalPdaInfo(label: 'Tarih', value: '03.11.2026'),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final firstTop = tester.getTopLeft(find.text('Belge')).dy;
    final secondTop = tester.getTopLeft(find.text('Miktar')).dy;
    final thirdTop = tester.getTopLeft(find.text('Tarih')).dy;

    expect(secondTop, firstTop);
    expect(thirdTop, greaterThan(firstTop));
    expect(
      tester.getSize(find.byType(TerminalPdaInfoGrid)).height,
      lessThan(100),
    );
  });

  testWidgets('list page padding uses eight pixels on 320 width', (
    tester,
  ) async {
    const contentKey = Key('content');

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(320, 568)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Padding(
                padding: terminalPdaListPagePadding(context),
                child: const SizedBox(key: contentKey, width: 20, height: 20),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.getTopLeft(find.byKey(contentKey)), const Offset(8, 8));
  });

  testWidgets('short keyboard viewport keeps header identity visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 480),
            viewInsets: EdgeInsets.only(bottom: 180),
          ),
          child: const Scaffold(
            resizeToAvoidBottomInset: false,
            body: TerminalSheetHeader(
              title: 'Yeni Depo Sevki',
              subtitle: 'Uzun aciklama dar modda gizlenir',
            ),
          ),
        ),
      ),
    );

    expect(find.text('Yeni Depo Sevki'), findsOneWidget);
    expect(find.text('Uzun aciklama dar modda gizlenir'), findsNothing);
    expect(find.byTooltip('Kapat').hitTestable(), findsOneWidget);
  });

  testWidgets('short keyboard viewport keeps primary form action', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 480),
            viewInsets: EdgeInsets.only(bottom: 180),
          ),
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            body: TerminalFormActionRow(
              cancel: OutlinedButton(
                onPressed: null,
                child: const Text('Vazgec'),
              ),
              submit: FilledButton(
                onPressed: null,
                child: const Text('Kaydet'),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Vazgec'), findsNothing);
    expect(find.text('Kaydet'), findsOneWidget);
    expect(
      tester.getSize(find.widgetWithText(FilledButton, 'Kaydet')).height,
      48,
    );
  });

  testWidgets('dense frameless section uses less vertical space', (
    tester,
  ) async {
    const childKey = Key('section-child');

    Future<double> pumpSection({
      required bool dense,
      required bool framed,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                child: SectionCard(
                  title: 'Evraklar',
                  subtitle: '3 kayit bulundu.',
                  dense: dense,
                  framed: framed,
                  child: const SizedBox(key: childKey, height: 40),
                ),
              ),
            ),
          ),
        ),
      );
      return tester.getTopLeft(find.byKey(childKey)).dy;
    }

    final regularChildTop = await pumpSection(dense: false, framed: true);
    final compactChildTop = await pumpSection(dense: true, framed: false);

    expect(compactChildTop, lessThan(regularChildTop));
  });

  testWidgets('long create line list can be searched by product text', (
    tester,
  ) async {
    final items = List<String>.generate(
      8,
      (index) => index == 6 ? '016129 MNV DOMATES 2700126' : 'STK-$index URUN',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: <Widget>[
              TerminalSearchableLineSliver<String>(
                items: items,
                searchText: (item) => item,
                itemBuilder: (context, item) => Text(item),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Kalemlerde ara'), findsOneWidget);
    expect(find.text('8/8'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'domates');
    await tester.pump();

    expect(find.text('1/8'), findsOneWidget);
    expect(find.text('016129 MNV DOMATES 2700126'), findsOneWidget);
    expect(find.text('STK-0 URUN'), findsNothing);
  });
}
