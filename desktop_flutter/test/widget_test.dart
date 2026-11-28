import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thirteenxfile/core/controller.dart';
import 'package:thirteenxfile/main.dart';

void main() {
  testWidgets('desktop shell offers recovery when engine is disconnected', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = DesktopController();
    await tester.pumpWidget(
      MaterialApp(
        home: VaultScreen(
          controller: controller,
          logo: null,
          dark: true,
          onTheme: () {},
          notify: (_) {},
          trayReady: false,
        ),
      ),
    );
    expect(find.text('Vault'), findsOneWidget);
    expect(find.text('Engine is not connected'), findsOneWidget);
    expect(find.text('Start engine'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
