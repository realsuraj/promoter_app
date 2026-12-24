import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/core/widgets/loacker_brand.dart';
import 'package:promoter_kiosk/core/widgets/loacker_dashboard.dart';
import 'package:promoter_kiosk/core/widgets/loacker_page.dart';
import 'package:promoter_kiosk/features/authentication/domain/repositories/auth_repository.dart';
import 'package:promoter_kiosk/features/authentication/presentation/bloc/auth_cubit.dart';
import 'package:promoter_kiosk/features/authentication/presentation/login_screen.dart';
import 'package:promoter_kiosk/features/authentication/presentation/offline_access_dialog.dart';
import 'package:promoter_kiosk/features/navigation/promoter_navigation.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/data/sales_orders.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_revision.dart';
import 'package:promoter_kiosk/features/sales/presentation/sales_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _AuthRepository implements AuthRepository {
  @override
  bool get requiresPasswordChange => false;
  @override
  Future<bool> restoreSession() async => false;
  @override
  Future<void> signIn(String login, String password, {String? role}) async {}
  @override
  Future<void> signInWithAccessFile(List<int> bytes, String password) async {}
  @override
  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {}
  @override
  Future<void> signOut() async {}
}

const _capture = bool.fromEnvironment('CAPTURE_LAYOUTS');
const _sizes = [
  Size(320, 568),
  Size(360, 780),
  Size(430, 932),
  Size(800, 1100),
  Size(780, 360),
];
final _boundary = GlobalKey();

Widget _app(Widget screen) => RepaintBoundary(
  key: _boundary,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      fontFamily: 'Roboto',
      colorScheme: ColorScheme.fromSeed(
        seedColor: loackerRed,
        primary: loackerRed,
        surface: Colors.white,
        onSurface: loackerInk,
      ),
      scaffoldBackgroundColor: loackerPaper,
      appBarTheme: const AppBarTheme(
        foregroundColor: Colors.white,
        backgroundColor: loackerRed,
        elevation: 0,
      ),
      cardTheme: const CardThemeData(margin: EdgeInsets.zero, elevation: 0),
    ),
    home: screen,
  ),
);

Future<void> _prepare(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.resetViewInsets();
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.view.resetPadding);
  await tester.runAsync(() async {
    var root = Platform.environment['FLUTTER_ROOT'];
    var directory = File(Platform.resolvedExecutable).parent;
    for (var depth = 0; root == null && depth < 9; depth++) {
      if (File(
        directory.path +
            '/bin/cache/artifacts/material_fonts/roboto-regular.ttf',
      ).existsSync()) {
        root = directory.path;
      }
      directory = directory.parent;
    }
    if (root == null)
      throw StateError('Flutter material fonts were not found.');
    final fonts = FontLoader('Roboto');
    for (final weight in ['regular', 'medium', 'bold']) {
      final font = File(
        '$root/bin/cache/artifacts/material_fonts/roboto-$weight.ttf',
      );
      if (await font.exists()) {
        fonts.addFont(
          font.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      }
    }
    await fonts.load();
    final iconFont = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await iconFont.load();
    // Some Material defaults in widget tests use the test font explicitly.
    // Use the same regular face there so previews remain readable.
    final fallback = FontLoader('Ahem')..addFont(
      File(
        '$root/bin/cache/artifacts/material_fonts/roboto-regular.ttf',
      ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
    );
    await fallback.load();
  });
}

Future<void> _captureScreen(WidgetTester tester, String name) async {
  if (!_capture) return;
  await tester.runAsync(() async {
    await precacheImage(
      const AssetImage('assets/branding/udi_employer_logo.png'),
      _boundary.currentContext!,
    );
    for (final image in ['mountains', 'wafers']) {
      await precacheImage(
        AssetImage('assets/loacker/$image.png'),
        _boundary.currentContext!,
      );
    }
  });
  await tester.pump();
  final render =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final output = Directory('build/ui-preview');
    await output.create(recursive: true);
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'offline_session': 'true',
      'offline_user_id': 'layout-preview',
      'session_backend_disabled': 'true',
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in [
      'receive_sharing_intent/messages',
      'receive_sharing_intent/events-media',
      'dev.fluttercommunity.plus/connectivity_status',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(channel),
        (_) async => null,
      );
    }
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['none'],
    );
  });

  for (final size in _sizes) {
    testWidgets('splash adapts to $size', (tester) async {
      await _prepare(tester, size);
      await tester.pumpWidget(_app(const LoackerSplash()));
      await tester.runAsync(() async {
        final context = tester.element(find.byType(LoackerSplash));
        await precacheImage(LoackerSplash.artwork, context);
        await precacheImage(
          const AssetImage('assets/branding/udi_kiosk_wordmark.png'),
          context,
        );
      });
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(Card), findsNothing);
      expect(tester.getSize(find.byType(LoackerSplash)), size);
      final image = find.byWidgetPredicate(
        (widget) => widget is Image && widget.image == LoackerSplash.artwork,
      );
      expect(image, findsOneWidget);
      expect(tester.getSize(image).height, size.height);
      final indicator = find.byType(LinearProgressIndicator);
      expect(indicator, findsOneWidget);
      final progress = tester.widget<LinearProgressIndicator>(indicator);
      expect(progress.value, isNull);
      expect(progress.semanticsLabel, 'Workspace loading');
      final loading = tester.getRect(indicator);
      expect(find.byType(UdiEmployerLogo), findsNothing);
      final logo = tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == 'UDI',
        ),
      );
      final title = tester.getRect(find.text('Workspace loading'));
      expect(find.text('Checking your session…'), findsNothing);
      expect(logo.bottom, lessThanOrEqualTo(title.top));
      expect(title.bottom, lessThan(loading.top));
      expect(logo.center.dx, closeTo(loading.center.dx, 1));
      expect(loading.bottom, lessThanOrEqualTo(size.height));
      expect(tester.takeException(), isNull);
      await _captureScreen(
        tester,
        'splash-' +
            size.width.toInt().toString() +
            'x' +
            size.height.toInt().toString(),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final size in _sizes) {
    testWidgets('login keeps offline access reachable at $size', (
      tester,
    ) async {
      await _prepare(tester, size);
      final auth = AuthCubit(_AuthRepository());
      addTearDown(auth.close);
      await tester.pumpWidget(
        RepositoryProvider<TokenStore>.value(
          value: TokenStore(const FlutterSecureStorage()),
          child: BlocProvider.value(
            value: auth,
            child: _app(const LoginScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Forgot Password?'), findsNothing);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      final loginScroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(loginScroll.position.maxScrollExtent, 0);
      await _captureScreen(
        tester,
        'login-' +
            size.width.toInt().toString() +
            'x' +
            size.height.toInt().toString(),
      );

      await tester.tap(find.byType(TextField).last);
      tester.view.viewInsets = FakeViewPadding(
        bottom: size.height < 500 ? 160 : 280,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Offline Access'));
      await tester.tap(find.text('Offline Access'));
      await tester.pumpAndSettle();
      expect(find.byType(OfflineAccessDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  for (final scenario in [
    for (final size in _sizes) (size: size, active: false),
    (size: const Size(320, 568), active: true),
    (size: const Size(780, 360), active: true),
  ]) {
    final size = scenario.size;
    testWidgets(
      'dashboard adapts at $size active=' + scenario.active.toString(),
      (tester) async {
        await _prepare(tester, size);
        late Directory directory;
        late OfflineSalesQueue queue;
        await tester.runAsync(() async {
          directory = await Directory.systemTemp.createTemp('loacker-layout-');
          await databaseFactory.setDatabasesPath(directory.path);
          queue = await OfflineSalesQueue.open();
          await queue.saveProfile('layout-preview', {
            'id': 'layout-preview',
            'fullName': 'Amit Sharma',
            'employeeCode': 'EMP002',
            'locationId': 'mumbai',
            'locationName': 'Mumbai Kiosk',
            'locationCity': 'Mumbai',
            'shiftId': 'day',
            'shiftStartsAt': '09:00:00',
            'shiftEndsAt': '17:00:00',
            'trackingAuthorized': false,
          });
          await queue.saveServerSales('layout-preview', [
            {
              'transactionId': 'recent-preview-order',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
              'status': 'CONFIRMED',
              'items': [
                {
                  'productId': 'sample-bag',
                  'productName': 'Small Bag',
                  'sku': 'SAMPLE',
                  'quantity': 1,
                  'unitPrice': 199,
                  'totalAmount': 199,
                },
              ],
            },
          ]);
        });
        final tokens = TokenStore(const FlutterSecureStorage());
        final api = ApiClient(tokens);
        if (scenario.active) {
          await tokens.savePunchIn(
            DateTime.now().toUtc().subtract(const Duration(minutes: 2)),
            DateTime.now().toUtc().add(const Duration(hours: 4)),
          );
        }
        final revision = ProductsRevisionCubit();
        final auth = AuthCubit(_AuthRepository());
        try {
          await tester.pumpWidget(
            MultiRepositoryProvider(
              providers: [
                RepositoryProvider<TokenStore>.value(value: tokens),
                RepositoryProvider<ApiClient>.value(value: api),
                RepositoryProvider<SalesOrders>.value(
                  value: SalesOrders(
                    queue: Future.value(queue),
                    api: api,
                    tokens: tokens,
                  ),
                ),
                RepositoryProvider<ProductsRevisionCubit>.value(
                  value: revision,
                ),
              ],
              child: BlocProvider.value(
                value: auth,
                child: _app(
                  Scaffold(
                    body: const SalesScreen(),
                    bottomNavigationBar: PromoterBottomBar(
                      selectedIndex: 0,
                      onSelected: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 250)),
          );
          await tester.pumpAndSettle();
          expect(find.text('Hello, Amit Sharma'), findsOneWidget);
          expect(find.text('Mumbai'), findsOneWidget);
          expect(find.text('Mumbai Kiosk'), findsNothing);
          expect(find.text('09:00 AM \u2013 05:00 PM'), findsOneWidget);
          expect(find.text('Working Location'), findsNothing);
          expect(find.text('Shift'), findsNothing);
          expect(find.text('00:00'), findsNWidgets(2));
          expect(
            tester.getTopLeft(find.text('Kiosk in')).dy,
            greaterThanOrEqualTo(
              tester
                  .getBottomLeft(find.byKey(const ValueKey('home-shortcuts')))
                  .dy,
            ),
          );
          await _captureScreen(
            tester,
            (scenario.active ? 'dashboard-active-' : 'dashboard-') +
                size.width.toInt().toString() +
                'x' +
                size.height.toInt().toString(),
          );
          expect(find.text('Record Sales'), findsOneWidget);
          expect(
            tester.getSize(find.byKey(const ValueKey('loacker-header'))).height,
            loackerHeaderHeight,
          );
          final surface = tester.widget<ClipRRect>(
            find.byKey(const ValueKey('loacker-content')),
          );
          expect(
            surface.borderRadius,
            const BorderRadius.vertical(
              top: Radius.circular(loackerContentRadius),
            ),
          );
          if (size.width < 600) {
            final header = tester.getRect(
              find.byKey(const ValueKey('home-location-section')),
            );
            final punch = tester.getRect(find.byType(LoackerPunchTile).first);
            final punchOut = tester.getRect(find.byType(LoackerPunchTile).last);
            expect(punchOut.top, closeTo(punch.top, 0.1));
            expect(punchOut.bottom, closeTo(punch.bottom, 0.1));
            final summary = tester.getRect(
              find.byKey(const ValueKey('home-summary-section')),
            );
            final action = tester.getRect(
              find.byKey(const ValueKey('home-action-section')),
            );
            final recent = tester.getRect(
              find.byKey(const ValueKey('home-recent-sales')),
            );
            expect(recent.top, greaterThan(action.bottom));
            final shortcuts = tester.getRect(
              find.byKey(const ValueKey('home-shortcuts')),
            );
            expect(shortcuts.top, greaterThan(header.top));
            expect(shortcuts.bottom, lessThanOrEqualTo(header.bottom));
            expect(shortcuts.left, greaterThanOrEqualTo(header.left));
            expect(shortcuts.right, lessThanOrEqualTo(header.right));
            for (final gap in [
              punch.top - header.bottom,
              summary.top - punch.bottom,
              action.top - summary.bottom,
            ]) {
              expect(gap, greaterThanOrEqualTo(5.9));
            }
            expect(action.left, closeTo(header.left, 0.1));
            expect(action.right, closeTo(header.right, 0.1));
          }
          expect(tester.takeException(), isNull);
          final homeScroll = tester.state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(LoackerHomeLayout),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.ensureVisible(find.text('Show More'));
          await tester.pumpAndSettle();
          expect(find.text('Show More').hitTestable(), findsOneWidget);
          await tester.ensureVisible(find.text('Small Bag'));
          await tester.pumpAndSettle();
          expect(find.text('Small Bag').hitTestable(), findsOneWidget);
          homeScroll.position.jumpTo(0);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('More options'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Saved sales & recent sales'));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 250)),
          );
          await tester.pumpAndSettle();
          expect(find.text('Recent sales').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            await queue.close();
            await directory.delete(recursive: true);
          });
          await auth.close();
          await revision.close();
        }
      },
    );
  }
}
