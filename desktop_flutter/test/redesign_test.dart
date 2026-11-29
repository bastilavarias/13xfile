import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thirteenxfile/core/controller.dart';
import 'package:thirteenxfile/core/engine.dart';
import 'package:thirteenxfile/core/models.dart';
import 'package:thirteenxfile/core/theme.dart';
import 'package:thirteenxfile/main.dart';

class PreviewEngine extends EngineClient {
  @override
  bool get ready => true;
}

class PreviewController extends DesktopController {
  @override
  final engine = PreviewEngine();
  PreviewController({bool empty = false}) {
    state = AppState({
      'nodeOnline': true,
      'connectedPeers': 3,
      'vault': {
        'files': empty
            ? []
            : [
                {
                  'id': 'a',
                  'name': 'Project archive.zip',
                  'visibility': 'public',
                  'replicaCount': 3,
                  'size': 82402040,
                  'addedAt': '2026-11-29T12:00:00Z',
                  'local': true,
                },
                {
                  'id': 'b',
                  'name': 'Private notes.pdf',
                  'visibility': 'private',
                  'replicaCount': 1,
                  'size': 12340,
                  'addedAt': '2026-11-28T12:00:00Z',
                  'local': false,
                },
              ],
      },
      'settings': {
        'replicationTarget': 3,
        'storageMax': '20GB',
        'downloadDir': 'Downloads',
        'keepRunningOnClose': true,
      },
      'transfers': [
        {
          'id': 't',
          'name': 'Project archive.zip',
          'status': 'running',
          'progress': 50,
          'stage': 'Uploading',
        },
      ],
    });
  }
}

void main() {
  for (final dark in [true, false]) {
    for (final size in [const Size(920, 680), const Size(1280, 820)]) {
      testWidgets(
        'vault desktop layout ${dark ? 'dark' : 'light'} ${size.width}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final c = PreviewController();
          await tester.pumpWidget(
            MaterialApp(
              theme: desktopTheme(dark),
              home: VaultScreen(
                controller: c,
                logo: null,
                dark: dark,
                onTheme: () {},
                notify: (_) {},
                trayReady: true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('My vault'), findsOneWidget);
          expect(find.text('Private notes.pdf'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('nav-Public')));
          await tester.pumpAndSettle();
          expect(find.text('Public files'), findsOneWidget);
          expect(find.text('Private notes.pdf'), findsNothing);
          await tester.tap(find.byKey(const ValueKey('nav-Encrypted')));
          await tester.pumpAndSettle();
          expect(find.text('Encrypted files'), findsOneWidget);
          expect(find.text('Private notes.pdf'), findsOneWidget);

          await tester.tap(find.byKey(const ValueKey('nav-Settings')));
          await tester.pumpAndSettle();
          expect(find.text('Replication target'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.widgetWithText(TextButton, 'Desktop'));
          await tester.pumpAndSettle();
          expect(find.text('Start on login'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.widgetWithText(TextButton, 'Appearance'));
          await tester.pumpAndSettle();
          expect(find.text('Interface preview'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('nav-All files')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('1 active transfers'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('Close transfers'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byTooltip('Close transfers'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('Close transfers'), findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
          c.dispose();
        },
      );
    }
  }
  testWidgets('empty vault fits compact desktop with transfers open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(920, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = PreviewController(empty: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: desktopTheme(true),
        home: VaultScreen(
          controller: c,
          logo: null,
          dark: true,
          onTheme: () {},
          notify: (_) {},
          trayReady: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your vault is empty'), findsOneWidget);
    await tester.tap(find.text('1 active transfers'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
}
