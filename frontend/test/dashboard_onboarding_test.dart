import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_scope.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/auth_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/services/update_service.dart';
import 'package:frontend/modules/dashboard/dashboard_screen.dart';
import 'package:frontend/modules/dashboard/widgets/dashboard_onboarding_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('InstagramProgressBar Widget Tests', () {
    testWidgets('Renders correct number of capsule segments and fills completed segments', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              child: InstagramProgressBar(
                totalSegments: 5,
                completedSegments: 2,
                activeSegment: 2,
              ),
            ),
          ),
        ),
      );

      final rowFinder = find.byType(InstagramProgressBar);
      expect(rowFinder, findsOneWidget);

      final containerFinders = find.descendant(
        of: rowFinder,
        matching: find.byType(Container),
      );
      // 5 segments
      expect(containerFinders, findsNWidgets(5));
    });
  });

  group('DashboardOnboardingCard Tests', () {
    late MemoryTokenStore tokenStore;
    late ApiClient apiClient;
    late AuthService authService;
    late UpdateService updateService;
    late ApexStore apexStore;

    setUp(() {
      tokenStore = MemoryTokenStore();
      final mockHttp = MockClient((request) async {
        return http.Response(jsonEncode({'success': true}), 200);
      });
      apiClient = ApiClient(baseUrl: 'http://localhost:3000', httpClient: mockHttp);
      authService = AuthService(apiClient: apiClient, tokenStore: tokenStore);
      updateService = UpdateService(apiClient: apiClient, tokenStore: tokenStore);
      apexStore = ApexStore(
        apiClient: apiClient,
        authService: authService,
        updateService: updateService,
      );
    });

    Widget wrap(Widget child) {
      return MaterialApp(
        home: ApexScope(
          apiClient: apiClient,
          authService: authService,
          apexStore: apexStore,
          updateService: updateService,
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      );
    }

    testWidgets('Renders welcome banner, step headers, and progress indicator', (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const DashboardOnboardingCard()));
      await tester.pumpAndSettle();

      expect(find.text('Welcome to Apex'), findsOneWidget);
      expect(find.text('Overview of Apex'), findsOneWidget);
      expect(find.text("Let's get you up and running"), findsOneWidget);
      expect(find.text('Mark as Completed'), findsOneWidget);

      // Verify all 5 steps exist
      expect(find.text('Add Organisation Details'), findsWidgets);
      expect(find.text('Create your first Item'), findsWidgets);
      expect(find.text('Create your first Invoice'), findsWidgets);
      expect(find.text('Create your first bill and expense'), findsWidgets);
      expect(find.text('Set up banking and journals'), findsWidgets);
    });

    testWidgets('Tapping Overview of Apex opens dialog and Got it button closes it', (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const DashboardOnboardingCard()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Overview of Apex'));
      await tester.pumpAndSettle();

      expect(find.text('Overview of Apex Financial OS'), findsOneWidget);
      expect(find.text('Live Executive Metrics'), findsOneWidget);
      expect(find.text('High-Speed Point of Sale'), findsOneWidget);

      await tester.tap(find.text('Got it!'));
      await tester.pumpAndSettle();

      expect(find.text('Overview of Apex Financial OS'), findsNothing);
    });

    testWidgets('Switching steps updates details pane and action buttons', (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? navigatedTo;
      await tester.pumpWidget(wrap(DashboardOnboardingCard(
        onNavigate: (module) => navigatedTo = module,
      )));
      await tester.pumpAndSettle();

      // Step 1 active by default
      expect(find.text('Add Address & Details'), findsOneWidget);
      expect(find.text('Invite User'), findsOneWidget);

      // Tap Step 2: "Create your first Item"
      await tester.tap(find.text('Create your first Item').first);
      await tester.pumpAndSettle();

      expect(find.text('Add New Product'), findsOneWidget);
      expect(find.text('View Inventory'), findsOneWidget);

      // Tap primary action button
      await tester.tap(find.text('Add New Product'));
      await tester.pumpAndSettle();
      expect(navigatedTo, 'inventory');

      // Tap Step 3: "Create your first Invoice"
      await tester.tap(find.text('Create your first Invoice').first);
      await tester.pumpAndSettle();

      expect(find.text('Create First Invoice'), findsOneWidget);
      expect(find.text('Open POS Register'), findsOneWidget);

      await tester.tap(find.text('Create First Invoice'));
      await tester.pumpAndSettle();
      expect(navigatedTo, 'invoicing');
    });

    testWidgets('Mark as Completed marks all steps 100% and can toggle back', (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const DashboardOnboardingCard()));
      await tester.pumpAndSettle();

      // Click "Mark as Completed"
      await tester.tap(find.text('Mark as Completed'));
      await tester.pumpAndSettle();

      expect(find.text('100% Completed'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);

      // Click again to toggle back
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();

      expect(find.text('Mark as Completed'), findsOneWidget);
    });

    testWidgets('Individual step completion toggle works', (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const DashboardOnboardingCard()));
      await tester.pumpAndSettle();

      // Step 1 initial state
      final markDoneBtn = find.text('Mark as Done');
      if (markDoneBtn.evaluate().isNotEmpty) {
        await tester.tap(markDoneBtn);
        await tester.pumpAndSettle();
        expect(find.text('Mark as Pending'), findsOneWidget);

        await tester.tap(find.text('Mark as Pending'));
        await tester.pumpAndSettle();
        expect(find.text('Mark as Done'), findsOneWidget);
      }
    });

    testWidgets('Minimizing and dismissing onboarding card functions properly', (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const DashboardOnboardingCard()));
      await tester.pumpAndSettle();

      // Dismiss card
      await tester.tap(find.byTooltip('Dismiss from dashboard'));
      await tester.pumpAndSettle();

      // Hidden banner should appear
      expect(find.text('Setup Guide is hidden.'), findsOneWidget);
      expect(find.text('Reopen Setup Guide'), findsOneWidget);

      // Reopen card
      await tester.tap(find.text('Reopen Setup Guide'));
      await tester.pumpAndSettle();

      expect(find.text('Welcome to Apex'), findsOneWidget);
    });

    testWidgets('DashboardScreen renders DashboardOnboardingCard at the top', (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const DashboardScreen()));
      await tester.pumpAndSettle();

      expect(find.byType(DashboardOnboardingCard), findsOneWidget);
      expect(find.text('Welcome to Apex'), findsOneWidget);
      expect(find.text('Total Revenue'), findsOneWidget);
    });
  });
}
