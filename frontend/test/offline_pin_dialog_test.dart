import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/modules/auth/offline_pin_dialog.dart';

void main() {
  group('OfflinePinDialog Widget Tests', () {
    testWidgets('renders keypad and allows digit entry and validation', (tester) async {
      String submittedPin = '';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflinePinDialog(
              onValidatePin: (pin) async {
                submittedPin = pin;
                return pin == '1234';
              },
            ),
          ),
        ),
      );

      // Verify title & subtitle
      expect(find.text('Cashier Quick Unlock'), findsOneWidget);
      expect(find.text('Enter 4-digit PIN to unlock register offline'), findsOneWidget);

      // Tap digits: 1, 2, 3, 4
      await tester.tap(find.text('1'));
      await tester.pump();
      await tester.tap(find.text('2'));
      await tester.pump();
      await tester.tap(find.text('3'));
      await tester.pump();
      await tester.tap(find.text('4'));
      await tester.pumpAndSettle();

      expect(submittedPin, equals('1234'));
    });

    testWidgets('shows error message on incorrect PIN', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflinePinDialog(
              onValidatePin: (pin) async => pin == '9999',
            ),
          ),
        ),
      );

      // Enter 1, 2, 3, 4 (incorrect)
      await tester.tap(find.text('1'));
      await tester.pump();
      await tester.tap(find.text('2'));
      await tester.pump();
      await tester.tap(find.text('3'));
      await tester.pump();
      await tester.tap(find.text('4'));
      await tester.pumpAndSettle();

      expect(find.text('Invalid PIN. Please try again.'), findsOneWidget);
    });
  });
}
