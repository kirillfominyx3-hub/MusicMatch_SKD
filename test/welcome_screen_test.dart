import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicmatch/features/welcome/presentation/welcome_screen.dart';

void main() {
  testWidgets('WelcomeScreen renders desktop layout, cards and policy dialogs without overflow', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: WelcomeScreen()),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('MusicMatch'), findsOneWidget);
    expect(find.text('Твоя музыка.\nБез лишнего.'), findsOneWidget);
    expect(find.text('Начать бесплатно'), findsOneWidget);
    expect(find.text('Политика конфиденциальности'), findsOneWidget);

    // Scroll down to trigger slide-in cards and policy footer
    await tester.scrollUntilVisible(
      find.text('Политика конфиденциальности'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 800));

    // Open Privacy Policy modal
    await tester.tap(find.text('Политика конфиденциальности'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1. Общие положения'), findsOneWidget);
    expect(find.text('8. Возрастные ограничения и связь'), findsOneWidget);

    await tester.tap(find.text('Понятно'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1. Общие положения'), findsNothing);
  });

  testWidgets('WelcomeScreen renders mobile layout cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: WelcomeScreen()),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Твоя музыка.\nБез лишнего.'), findsOneWidget);
    expect(find.text('Начать бесплатно'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Условия использования'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 800));

    await tester.tap(find.text('Условия использования'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1. Назначение и статус сервиса'), findsOneWidget);
  });
}
