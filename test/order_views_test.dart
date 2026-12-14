// ignore_for_file: deprecated_member_use

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/core/widgets/loacker_page.dart';
import 'package:promoter_kiosk/features/attendance/data/attendance_tracking_service.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/data/sales_orders.dart';
import 'package:promoter_kiosk/features/sales/domain/models.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';
import 'package:promoter_kiosk/features/sales/presentation/order_card.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_revision.dart';
import 'package:promoter_kiosk/features/sales/presentation/sales_history_screen.dart';
import 'package:promoter_kiosk/features/sales/presentation/sales_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SalesApi extends ApiClient {
  _SalesApi(super.tokens);

  final submittedKeys = <String>[];
  int productLoads = 0;
  final profile = PromoterProfile.fromJson({
    'id': 'promoter',
    'employeeCode': 'EMP002',
    'fullName': 'Promoter',
  });
  final product = const Product(
    id: 'bag',
    name: 'Bag',
    sku: 'BAG',
    price: 10,
    availableQuantity: 3,
  );

  @override
  Future<List<Product>> getProducts() async {
    productLoads++;
    return [product];
  }

  @override
  Future<PromoterProfile> getPromoterProfile() async => profile;

  @override
  Future<List<SaleHistory>> getSalesHistory() async => [];

  @override
  Future<String> recordSaleItems({
    required List<Map<String, Object>> items,
    required String idempotencyKey,
  }) async {
    submittedKeys.add(idempotencyKey);
    return 'server-transaction';
  }
}

Future<void> _settleOrders(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 150)),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  testWidgets(
    'network recovery uploads saved sales and refreshes the catalog',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final tokens = TokenStore(const FlutterSecureStorage());
      final subject = base64Url.encode(utf8.encode('{"sub":"promoter"}'));
      FlutterSecureStorage.setMockInitialValues({
        'access_token': 'header.$subject.signature',
        'session_backend_disabled': 'true',
      });
      const connectivityStatus =
          'dev.fluttercommunity.plus/connectivity_status';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel(connectivityStatus),
        (_) async => null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (_) async => ['none'],
      );
      final api = _SalesApi(tokens);
      final queue =
          (await tester.runAsync(() async {
            final storage = await OfflineSalesQueue.open(
              databaseFile: inMemoryDatabasePath,
            );
            await storage.saveProfile('promoter', api.profile.toJson());
            await storage.saveProducts('promoter', [
              api.product.toCatalogJson(),
            ]);
            await storage.enqueue(
              ownerId: 'promoter',
              idempotencyKey: 'saved-order',
              items: [
                {'productId': 'bag', 'quantity': 1, 'unitPrice': 10},
              ],
            );
            return storage;
          }))!;
      final revision = ProductsRevisionCubit();
      final orders = SalesOrders(
        queue: Future.value(queue),
        api: api,
        tokens: tokens,
      );
      final attendance = AttendanceTrackingService(
        api: api,
        tokens: tokens,
        queue: orders.queue,
      );
      try {
        await tester.pumpWidget(
          MultiRepositoryProvider(
            providers: [
              RepositoryProvider<TokenStore>.value(value: tokens),
              RepositoryProvider<ApiClient>.value(value: api),
              RepositoryProvider<ProductsRevisionCubit>.value(value: revision),
              RepositoryProvider<SalesOrders>.value(value: orders),
              RepositoryProvider<AttendanceTrackingService>.value(
                value: attendance,
              ),
            ],
            child: MaterialApp(
              theme: ThemeData(
                cardTheme: const CardThemeData(margin: EdgeInsets.zero),
              ),
              home: const SalesScreen(),
            ),
          ),
        );
        await _settleOrders(tester);
        await tokens.setBackendDisabled(false);
        await _settleOrders(tester);
        expect(api.submittedKeys, isEmpty);

        await messenger.handlePlatformMessage(
          connectivityStatus,
          const StandardMethodCodec().encodeSuccessEnvelope(['wifi']),
          (_) {},
        );
        for (var attempt = 0; attempt < 10 && revision.state == 0; attempt++) {
          await _settleOrders(tester);
        }
        expect(api.submittedKeys, ['saved-order']);
        expect(api.productLoads, 1);
        expect(revision.state, 1);
        final pending = await tester.runAsync(() => queue.pending('promoter'));
        expect(pending, isEmpty);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await revision.close();
        await tokens.dispose();
        await tester.runAsync(queue.close);
      }
    },
  );

  testWidgets('Home and History update the same order while switching tabs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const owner = 'order-view-owner';
    final tokens = TokenStore(const FlutterSecureStorage());
    FlutterSecureStorage.setMockInitialValues({
      'offline_session': 'true',
      'offline_user_id': owner,
    });
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['none'],
    );

    final today = DateTime.now();
    final yesterday = DateTime(today.year, today.month, today.day - 1, 12);
    const items = <Map<String, Object>>[
      {
        'productId': 'bag',
        'productName': 'Large Bag',
        'quantity': 1,
        'unitPrice': 419.0,
        'children': [
          {'productId': 'cocoa', 'productName': 'Cocoa & Milk', 'quantity': 21},
        ],
      },
    ];
    late OfflineSalesQueue queue;
    await tester.runAsync(() async {
      queue = await OfflineSalesQueue.open(databaseFile: inMemoryDatabasePath);
      await queue.saveProfile(owner, {
        'id': owner,
        'fullName': 'Amit Sharma',
        'employeeCode': 'EMP002',
        'locationName': 'Mumbai Kiosk',
      });
      await queue.saveProducts(owner, [
        {
          'id': 'bag',
          'name': 'Large Bag',
          'sku': 'BAG',
          'sellingPrice': 419.0,
          'availableQuantity': 3,
          'totalQuantity': 21,
        },
        {
          'id': 'cocoa',
          'name': 'Cocoa & Milk',
          'sku': 'COCOA',
          'sellingPrice': 0.0,
          'availableQuantity': 63,
          'role': 'CHILD',
          'parentIds': ['bag'],
        },
      ]);
      await queue.saveServerSales(owner, [
        {
          'transactionId': 'YESTER01',
          'createdAt': yesterday.toUtc().toIso8601String(),
          'status': 'CONFIRMED',
          'items': items,
        },
      ]);
    });
    final revision = ProductsRevisionCubit();
    final api = ApiClient(tokens);
    final selected = ValueNotifier(1);

    try {
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<TokenStore>.value(value: tokens),
            RepositoryProvider<ApiClient>.value(value: api),
            RepositoryProvider<ProductsRevisionCubit>.value(value: revision),
            RepositoryProvider<SalesOrders>.value(
              value: SalesOrders(
                queue: Future.value(queue),
                api: api,
                tokens: tokens,
              ),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(
              cardTheme: const CardThemeData(margin: EdgeInsets.zero),
            ),
            home: ValueListenableBuilder<int>(
              valueListenable: selected,
              builder:
                  (context, index, child) => IndexedStack(
                    index: index,
                    children: const [SalesScreen(), SalesHistoryScreen()],
                  ),
            ),
          ),
        ),
      );
      await _settleOrders(tester);
      expect(find.text('#ORD-YESTER01'), findsNothing);
      await tester.tap(find.text('Pending Sync'));
      await tester.pumpAndSettle();
      expect(find.text('No orders waiting to sync.'), findsOneWidget);

      selected.value = 0;
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => queue.enqueue(
          ownerId: owner,
          idempotencyKey: 'pending1',
          items: items,
        ),
      );
      await _settleOrders(tester);
      final pendingCard = find.ancestor(
        of: find.text('#ORD-PENDING1'),
        matching: find.byType(OrderCard),
      );
      expect(pendingCard, findsOneWidget);
      expect(
        find.descendant(
          of: pendingCard,
          matching: find.byType(LoackerProductImage),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pendingCard, matching: find.text('Pending Sync')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: pendingCard,
          matching: find.text('• Cocoa & Milk × 21'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pendingCard, matching: find.text('₹419.00')),
        findsOneWidget,
      );

      selected.value = 1;
      await tester.pumpAndSettle();
      expect(pendingCard, findsOneWidget);
      expect(find.text('#ORD-YESTER01'), findsNothing);

      await tester.runAsync(() async {
        await queue.saveServerSales(owner, [
          {
            'transactionId': 'SYNCED01',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
            'status': 'CONFIRMED',
            'items': items,
          },
        ]);
        await queue.markSynced('pending1', serverTransactionId: 'SYNCED01');
        expect(await queue.pending(owner), isEmpty);
        expect(
          (await queue.recent(
            owner,
          )).where((sale) => sale.serverTransactionId == 'SYNCED01'),
          hasLength(1),
        );
      });
      await _settleOrders(tester);
      expect(pendingCard, findsNothing);
      expect(find.text('No orders waiting to sync.'), findsOneWidget);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('#ORD-SYNCED01'), findsOneWidget);

      await tester.tap(find.text('All dates'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        DateFormat.yMd('en_US').format(yesterday),
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('#ORD-YESTER01'), findsOneWidget);
      expect(find.text('#ORD-SYNCED01'), findsNothing);

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(DateFormat('dd MMM').format(yesterday)));
      await tester.pumpAndSettle();
      expect(find.text('#ORD-YESTER01'), findsOneWidget);
      expect(find.text('#ORD-SYNCED01'), findsNothing);

      selected.value = 0;
      await tester.pumpAndSettle();
      expect(find.text('#ORD-SYNCED01'), findsOneWidget);
      expect(find.text('Pending Sync'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      selected.dispose();
      await revision.close();
      await tester.runAsync(queue.close);
    }
  });
}
