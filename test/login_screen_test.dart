// ignore_for_file: deprecated_member_use

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/authentication/domain/repositories/auth_repository.dart';
import 'package:promoter_kiosk/features/authentication/presentation/bloc/auth_cubit.dart';
import 'package:promoter_kiosk/features/authentication/presentation/login_screen.dart';

class _TokenStore extends TokenStore {
  _TokenStore() : super(const FlutterSecureStorage());
}

class _AuthRepository implements AuthRepository {
  String? submittedLogin;
  String? submittedPassword;
  String? submittedRole;

  @override
  bool get requiresPasswordChange => false;

  @override
  Future<void> signIn(String login, String password, {String? role}) async {
    submittedLogin = login;
    submittedPassword = password;
    submittedRole = role;
  }

  @override
  Future<bool> restoreSession() async => false;

  @override
  Future<void> signOut() async {}

  @override
  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {}

  @override
  Future<void> signInWithAccessFile(List<int> bytes, String password) async {}
}

Future<_AuthRepository> _openLogin(
  WidgetTester tester,
  Size size, {
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final repository = _AuthRepository();
  final cubit = AuthCubit(repository);
  addTearDown(cubit.close);
  await tester.pumpWidget(
    RepositoryProvider<TokenStore>.value(
      value: _TokenStore(),
      child: BlocProvider.value(
        value: cubit,
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: const EdgeInsets.only(top: 24, bottom: 24),
                  textScaler: TextScaler.linear(textScale),
                ),
                child: child!,
              ),
          home: const LoginScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Use the app's font metrics for viewport-fit checks instead of Ahem.
    final configFile = File('.dart_tool/package_config.json').absolute;
    final config =
        jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
    final flutter = (config['packages'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((package) => package['name'] == 'flutter');
    final fontRoot = configFile.uri
        .resolve('${flutter['rootUri']}/')
        .resolve('../../bin/cache/artifacts/material_fonts/');
    final loader = FontLoader('Roboto');
    for (final weight in ['regular', 'medium', 'bold']) {
      loader.addFont(
        File.fromUri(
          fontRoot.resolve('roboto-$weight.ttf'),
        ).readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  });

  for (final size in [
    const Size(320, 568),
    const Size(360, 640),
    const Size(375, 667),
    const Size(360, 740),
    const Size(390, 844),
    const Size(430, 932),
  ]) {
    testWidgets('login fits $size without scrolling', (tester) async {
      await _openLogin(tester, size);
      expect(tester.takeException(), isNull);
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(scroll.position.maxScrollExtent, lessThanOrEqualTo(1));
      final signIn = tester.getRect(
        find.widgetWithText(FilledButton, 'Sign In'),
      );
      expect(signIn.bottom, lessThan(size.height - 24));
      expect(signIn.left, greaterThanOrEqualTo(24));
    });
  }

  testWidgets('keyboard keeps the password and sign-in action reachable', (
    tester,
  ) async {
    await _openLogin(tester, const Size(390, 844));
    await tester.tap(find.byType(TextField).last);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();
    final button = tester.getRect(find.widgetWithText(FilledButton, 'Sign In'));
    expect(button.bottom, lessThanOrEqualTo(844 - 320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text and landscape retain access to the form', (
    tester,
  ) async {
    await _openLogin(tester, const Size(640, 360), textScale: 1.5);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FilledButton, 'Sign In').hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('employee login uses a single employee account category', (
    tester,
  ) async {
    final repository = await _openLogin(tester, const Size(390, 844));
    final kioskLogo = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image ==
              const AssetImage('assets/branding/udi_kiosk_logo.png'),
    );
    expect(kioskLogo, findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('ASM'), findsNothing);
    expect(find.text('Brand Manager'), findsNothing);
    await tester.tap(find.text('Employee').last);
    await tester.pumpAndSettle();
    expect(find.text('Employee Login'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image ==
                const AssetImage('assets/branding/udi_employer_logo.png'),
      ),
      findsOneWidget,
    );
    expect(kioskLogo, findsNothing);
    expect(find.text('Offline Access'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'store-user');
    await tester.enterText(find.byType(TextField).last, 'secret-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pumpAndSettle();
    expect(repository.submittedRole, 'EMPLOYEE');
  });

  testWidgets('password visibility and sign-in still work', (tester) async {
    final repository = await _openLogin(tester, const Size(390, 844));
    await tester.enterText(find.byType(TextField).first, ' EMP-01 ');
    await tester.enterText(find.byType(TextField).last, 'secret-password');
    expect(
      tester.widget<TextField>(find.byType(TextField).last).obscureText,
      isTrue,
    );
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).last).obscureText,
      isFalse,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await tester.pumpAndSettle();
    expect(repository.submittedLogin, 'EMP-01');
    expect(repository.submittedPassword, 'secret-password');
    expect(repository.submittedRole, 'PROMOTER');
  });

  testWidgets(
    'offline access asks only for a candidate file and its password',
    (tester) async {
      await _openLogin(tester, const Size(390, 844));
      await tester.tap(find.text('Offline Access'));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('Import candidate file'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Name')),
        findsNothing,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Location')),
        findsNothing,
      );
      await tester.tap(find.text('Continue offline'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Import your administrator’s candidate file and enter its password.',
        ),
        findsOneWidget,
      );
    },
  );
}
