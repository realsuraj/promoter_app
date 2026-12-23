// ignore_for_file: deprecated_member_use

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/core/widgets/loacker_page.dart';
import 'package:promoter_kiosk/features/navigation/promoter_navigation.dart';
import 'package:promoter_kiosk/features/profile/presentation/profile_screen.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/data/sales_orders.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_revision.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_screen.dart';
import 'package:promoter_kiosk/features/sales/presentation/sales_history_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Tokens extends TokenStore {
  _Tokens() : super(const FlutterSecureStorage());
  @override
  Future<String?> userId() async => 'page-preview';
  @override
  Future<bool> isOfflineSession() async => false;
  @override
  Future<DateTime?> punchedInAt() async => null;
  @override
  Future<DateTime?> punchedInShiftEnd() async => null;
}

class _UnavailableApi extends ApiClient {
  _UnavailableApi(super.tokens);
  @override
  Future<PromoterProfile> getPromoterProfile() async =>
      throw StateError('Offline');
  @override
  Future<AttendanceSnapshot> getAttendanceToday() async =>
      throw StateError('Offline');
}

const _capture = bool.fromEnvironment('CAPTURE_LAYOUTS');
final _boundary = GlobalKey();

Future<void> _settleStorage(WidgetTester tester) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 75)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Future<void> _capturePage(WidgetTester tester, String name) async {
  if (!_capture) return;
  await tester.pump();
  final boundary =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('build/ui-preview');
    await directory.create(recursive: true);
    await File(
      '${directory.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final scenario in [
    (size: const Size(360, 780), scale: 1.0),
    (size: const Size(320, 640), scale: 1.0),
    (size: const Size(360, 780), scale: 1.5),
  ]) {
    testWidgets('catalog, history and profile work at $scenario', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = scenario.size;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      FlutterSecureStorage.setMockInitialValues({});
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      late Directory directory;
      late OfflineSalesQueue queue;
      final today = DateTime.now();
      final yesterday = DateTime(today.year, today.month, today.day - 1, 10);
      await tester.runAsync(() async {
        if (_capture) {
          final root = Platform.environment['FLUTTER_ROOT'] ?? r'C:\flutter';
          for (final family in ['Roboto', 'Ahem']) {
            final font = FontLoader(family);
            for (final weight in ['regular', 'medium', 'bold']) {
              font.addFont(
                File(
                  '$root/bin/cache/artifacts/material_fonts/roboto-$weight.ttf',
                ).readAsBytes().then(ByteData.sublistView),
              );
            }
            await font.load();
          }
          await (FontLoader('MaterialIcons')..addFont(
            rootBundle.load('fonts/MaterialIcons-Regular.otf'),
          )).load();
        }
        directory = await Directory.systemTemp.createTemp('three-pages-');
        await databaseFactory.setDatabasesPath(directory.path);
        queue = await OfflineSalesQueue.open();
        await queue.saveProfile('page-preview', {
          'id': 'page-preview',
          'fullName': 'Amit Sharma',
          'employeeCode': 'EMP002',
          'locationName': 'Mumbai Kiosk',
          'mobile': '9000000002',
          'email': 'amit@example.com',
        });
        await queue.saveProducts('page-preview', [
          for (final product in [
            (
              id: 'creme',
              name: 'Creme Cacao (Chocolate)',
              sku: 'PM10-CC',
              stock: 7,
            ),
            (id: 'cocoa', name: 'Cocoa and Milk', sku: 'PM10-CM', stock: 0),
            (id: 'double', name: 'Double Chocolate', sku: 'PM10-DC', stock: 12),
          ])
            {
              'id': product.id,
              'name': 'Pick & Mix Mini – ${product.name} (10 g)',
              'sku': product.sku,
              'sellingPrice': 100.0,
              'availableQuantity': product.stock,
            },
        ]);
        await queue.saveServerSales('page-preview', [
          for (final sale in [
            (
              id: 'DAD97A61',
              date: DateTime(today.year, today.month, today.day, 3, 10),
              quantity: 2,
            ),
            (
              id: '971FAE09',
              date: DateTime(today.year, today.month, today.day, 2, 55),
              quantity: 3,
            ),
            (id: 'YESTER01', date: yesterday, quantity: 1),
          ])
            {
              'transactionId': sale.id,
              'createdAt': sale.date.toUtc().toIso8601String(),
              'status': 'SYNCED',
              'items': [
                {
                  'productId': 'creme',
                  'productName':
                      'Pick & Mix Mini – Creme Cacao (Chocolate) (10 g)',
                  'sku': 'PM10-CC',
                  'quantity': sale.quantity,
                  'unitPrice': 100.0,
                },
              ],
            },
        ]);
      });
      final tokens = _Tokens();
      final api = _UnavailableApi(tokens);
      final revision = ProductsRevisionCubit();
      try {
        var selected = 2;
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
              RepositoryProvider<ProductsRevisionCubit>.value(value: revision),
            ],
            child: RepaintBoundary(
              key: _boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                  useMaterial3: true,
                  fontFamily: 'Roboto',
                  colorScheme: ColorScheme.fromSeed(
                    seedColor: loackerAccent,
                    primary: loackerAccent,
                    surface: Colors.white,
                    onSurface: loackerPageInk,
                  ),
                ),
                builder:
                    (context, child) => MediaQuery(
                      data: MediaQuery.of(
                        context,
                      ).copyWith(textScaler: TextScaler.linear(scenario.scale)),
                      child: child!,
                    ),
                home: StatefulBuilder(
                  builder:
                      (context, setState) => Scaffold(
                        body: IndexedStack(
                          index: selected,
                          children: const [
                            SalesHistoryScreen(),
                            SizedBox(),
                            ProductsScreen(),
                            ProfileScreen(),
                          ],
                        ),
                        bottomNavigationBar: PromoterBottomBar(
                          selectedIndex: selected,
                          onSelected:
                              (value) => setState(() => selected = value),
                        ),
                      ),
                ),
              ),
            ),
          ),
        );
        await _settleStorage(tester);
        await tester.runAsync(
          () => precacheImage(
            const AssetImage('assets/branding/udi_employer_logo.png'),
            tester.element(find.byType(ProductsScreen)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Saved kiosk stock: 7 '), findsOneWidget);
        expect(find.textContaining('Saved kiosk stock: 0 '), findsOneWidget);
        expect(find.text('Import products'), findsNothing);
        expect(tester.takeException(), isNull);
        final suffix = '${scenario.size.width.toInt()}-${scenario.scale}';
        await _capturePage(tester, 'products-$suffix');

        expect(find.text('History'), findsNothing);
        expect(find.text('Kiosk'), findsOneWidget);
        expect(find.text('Back office'), findsOneWidget);
        await tester.tap(find.text('Sales'));
        await _settleStorage(tester);
        expect(find.text('#ORD-DAD97A61'), findsOneWidget);
        expect(find.text('#ORD-YESTER01'), findsNothing);
        expect(find.text('Synced'), findsWidgets);
        expect(tester.takeException(), isNull);
        await _capturePage(tester, 'history-$suffix');

        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        final historyScroll = find.byType(Scrollable).hitTestable().first;
        await tester.scrollUntilVisible(
          find.text('#ORD-YESTER01'),
          180,
          scrollable: historyScroll,
        );
        expect(find.text('#ORD-YESTER01'), findsOneWidget);
        tester.state<ScrollableState>(historyScroll).position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pending Sync'));
        await tester.pumpAndSettle();
        expect(find.text('No orders waiting to sync.'), findsOneWidget);
        await tester.runAsync(
          () => queue.enqueue(
            ownerId: 'page-preview',
            idempotencyKey: 'pending1',
            items: [
              {
                'productId': 'creme',
                'productName': 'Creme Cacao',
                'quantity': 1,
                'unitPrice': 100.0,
              },
            ],
          ),
        );
        await tester.runAsync(
          () =>
              tester
                  .widget<RefreshIndicator>(
                    find.byType(RefreshIndicator).hitTestable().first,
                  )
                  .onRefresh(),
        );
        await _settleStorage(tester);
        expect(find.text('#ORD-PENDING1'), findsOneWidget);
        expect(find.text('Synced'), findsNothing);

        await tester.tap(find.text('All dates'));
        await tester.pumpAndSettle();
        expect(find.byType(DatePickerDialog), findsOneWidget);
        await tester.tap(find.byIcon(Icons.edit_outlined));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          DateFormat.yMd('en_US').format(yesterday),
        );
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('#ORD-YESTER01'), findsOneWidget);
        expect(find.text('#ORD-PENDING1'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Profile'));
        await _settleStorage(tester);
        expect(find.text('Amit Sharma'), findsOneWidget);
        expect(find.byTooltip('Change profile photo'), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'Upload work photo'),
          findsOneWidget,
        );
        expect(find.text('amit@example.com'), findsOneWidget);
        expect(find.text('Not registered'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _capturePage(tester, 'profile-$suffix');
        expect(find.text('Connection Mode'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('Settings'),
          180,
          scrollable: find.byType(Scrollable).hitTestable().first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Record every minute'), findsNothing);
        expect(find.text('GPS-verified presence'), findsNothing);
        expect(find.text('Export sales'), findsOneWidget);
        expect(find.text('Export presence'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await queue.close();
          await directory.delete(recursive: true);
        });
        await revision.close();
      }
    });
  }
}
