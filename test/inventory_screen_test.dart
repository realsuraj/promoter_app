import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/inventory/data/inventory_counts.dart';
import 'package:promoter_kiosk/features/inventory/data/inventory_sync.dart';
import 'package:promoter_kiosk/features/inventory/domain/inventory.dart';
import 'package:promoter_kiosk/features/inventory/presentation/inventory_screen.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/data/sales_orders.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_revision.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_screen.dart';

class _Tokens extends TokenStore {
  _Tokens() : super(const FlutterSecureStorage());

  @override
  Future<bool> isOfflineSession() async => false;

  @override
  Future<String?> userId() async => 'promoter';
}

class _InventoryApi extends ApiClient {
  _InventoryApi(super.tokens, {required this.canUpdate});

  final bool canUpdate;
  int looseUnits = 20;
  int saves = 0;

  @override
  Future<InventorySnapshot> getInventory({String? ownerId}) async =>
      InventorySnapshot.fromJson({
        'locationId': 'powai',
        'locationName': 'Powai Freshpik Mumbai',
        'schedule': {
          'frequency': canUpdate ? 'DAILY' : 'WEEKLY',
          'weekday':
              DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 29, minutes: 30))
                  .weekday,
          'monthDay': 1,
        },
        'products': [
          {
            'id': 'pack',
            'name': 'Assorted pack',
            'sku': 'PACK',
            'role': 'PARENT',
            'kioskStock': 3,
            'boxes': 0,
            'looseUnits': 0,
          },
          {
            'id': 'mini',
            'name': 'Cocoa & Milk',
            'sku': 'MINI',
            'role': 'CHILD',
            'unitsPerBox': 430,
            'kioskStock': 8,
            'boxes': 2,
            'looseUnits': looseUnits,
          },
          {
            'id': 'other',
            'name': 'Cremkakao',
            'sku': 'OTHER',
            'role': 'CHILD',
            'unitsPerBox': 430,
            'kioskStock': 2,
            'boxes': 1,
            'looseUnits': 3,
          },
        ],
      });

  @override
  Future<void> saveInventoryCount({
    String? ownerId,
    required String submissionId,
    required String locationId,
    required InventoryProduct product,
    required InventoryBalance balance,
    required int count,
  }) async {
    expect(locationId, 'powai');
    expect(product.looseUnits, 20);
    expect(balance, InventoryBalance.loose);
    looseUnits = count;
    saves++;
  }
}

class _CatalogQueue extends Fake implements OfflineSalesQueue {
  Object? snapshot;

  @override
  final inventoryCounts = _Counts();

  @override
  Future<void> saveSnapshot(
    String ownerId,
    String dataKey,
    Object value,
  ) async {
    snapshot = value;
  }

  @override
  Future<Object?> readSnapshot(String ownerId, String dataKey) async =>
      snapshot;

  @override
  Future<List<Map<String, Object?>>> products(String ownerId) async => [
    {
      'product_id': 'pack',
      'name': 'Assorted pack',
      'sku': 'PACK',
      'price': 419,
      'available_quantity': 3,
    },
    {
      'product_id': 'mini',
      'name': 'Cocoa & Milk',
      'sku': 'MINI',
      'price': 0,
      'available_quantity': 5,
      'metadata_json': '{"role":"CHILD"}',
    },
  ];
}

class _Counts extends Fake implements InventoryCounts {
  final stored = <InventoryCount>[];

  @override
  Future<List<InventoryCount>> entries(String owner) async => stored.toList();

  @override
  Future<void> add(String owner, InventoryCount entry) async =>
      stored.add(entry);

  @override
  Future<void> remove(
    String owner,
    String id, {
    bool reviewOnly = false,
  }) async {
    stored.removeWhere((entry) => entry.id == id);
  }
}

Future<_InventoryApi> _openInventory(
  WidgetTester tester,
  bool enabled, {
  String? productId,
  bool backOffice = false,
}) async {
  final tokens = _Tokens();
  final api = _InventoryApi(tokens, canUpdate: enabled);
  final revision = ProductsRevisionCubit();
  final queue = Future<OfflineSalesQueue>.value(_CatalogQueue());
  final sync = InventorySync(
    queue: queue,
    api: api,
    tokens: tokens,
    onKioskStockChanged: revision.increment,
  );
  addTearDown(revision.close);
  addTearDown(sync.close);
  await tester.pumpWidget(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<TokenStore>.value(value: tokens),
        RepositoryProvider<ApiClient>.value(value: api),
        RepositoryProvider<InventorySync>.value(value: sync),
        RepositoryProvider<ProductsRevisionCubit>.value(value: revision),
        RepositoryProvider<SalesOrders>.value(
          value: SalesOrders(queue: queue, api: api, tokens: tokens),
        ),
      ],
      child: MaterialApp(
        home: InventoryScreen(productId: productId, backOffice: backOffice),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets(
    'Products shows stock and refreshes it after editing the product',
    (tester) async {
      final tokens = _Tokens();
      final api = _InventoryApi(tokens, canUpdate: true);
      final revision = ProductsRevisionCubit();
      final queue = Future<OfflineSalesQueue>.value(_CatalogQueue());
      final sync = InventorySync(
        queue: queue,
        api: api,
        tokens: tokens,
        onKioskStockChanged: revision.increment,
      );
      final router = GoRouter(
        initialLocation: '/inventory',
        routes: [
          GoRoute(
            path: '/inventory',
            builder: (_, _) => const InventoryScreen(),
            routes: [
              GoRoute(
                path: 'products',
                builder: (_, _) => const ProductsScreen(),
              ),
              GoRoute(
                path: 'edit',
                builder:
                    (_, state) => InventoryScreen(
                      productId: state.uri.queryParameters['product'],
                    ),
              ),
            ],
          ),
        ],
      );
      addTearDown(revision.close);
      addTearDown(router.dispose);
      addTearDown(sync.close);
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<TokenStore>.value(value: tokens),
            RepositoryProvider<ApiClient>.value(value: api),
            RepositoryProvider<InventorySync>.value(value: sync),
            RepositoryProvider<ProductsRevisionCubit>.value(value: revision),
            RepositoryProvider<SalesOrders>.value(
              value: SalesOrders(queue: queue, api: api, tokens: tokens),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Assorted pack'), 60);
      expect(
        tester.getTopLeft(find.text('Cocoa & Milk')).dy,
        lessThan(tester.getTopLeft(find.text('Assorted pack')).dy),
      );
      router.go('/inventory/products');
      await tester.pumpAndSettle();
      expect(find.text('Kiosk stock: 8 minis'), findsOneWidget);
      expect(find.textContaining('20 pcs'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Cocoa & Milk')).dy,
        lessThan(tester.getTopLeft(find.text('Assorted pack')).dy),
      );
      await tester.tap(find.text('Cocoa & Milk'));
      await tester.pumpAndSettle();
      expect(find.text('Cremkakao'), findsNothing);
      expect(find.text('Pcs: 8'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey(InventoryBalance.loose)),
        '14',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save count'));
      await tester.pumpAndSettle();
      expect(api.saves, 1);
      expect(find.text('14 pcs'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.textContaining('14 pcs'), findsOneWidget);
    },
  );

  testWidgets('a product shortcut opens the selected stock form directly', (
    tester,
  ) async {
    await _openInventory(tester, true, productId: 'mini');
    expect(find.text('Cocoa & Milk'), findsOneWidget);
    expect(find.text('Cremkakao'), findsNothing);
    expect(find.text('Pcs: 8'), findsOneWidget);
    expect(find.text('Cartons'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('20 pcs'), findsOneWidget);
    expect(find.text('Loose pieces'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Edit'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(InventoryBalance.kiosk)), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Entry inventory'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Image && widget.semanticLabel == 'Cardboard carton',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text('Leave a field blank to keep its current count.'),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Cartons'),
      ),
      findsOneWidget,
    );
    final looseField = find.byKey(const ValueKey(InventoryBalance.loose));
    expect(
      find.descendant(of: looseField, matching: find.text('Pcs')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: looseField,
        matching: find.byWidgetPredicate(
          (widget) => widget is Image && widget.semanticLabel == 'Open carton',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text('Kiosk minis'), findsNothing);
  });

  testWidgets(
    'editing a piece count loads its value and saves independently of cartons',
    (tester) async {
      final api = await _openInventory(tester, true, backOffice: true);
      await tester.tap(find.text('Edit').first);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey(InventoryBalance.loose));
      expect(field, findsOneWidget);
      final input = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(input).controller.text, '20');
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save count'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(field, '12.5');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save count'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(field, '0');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save count of 0'));
      await tester.pumpAndSettle();
      expect(api.saves, 1);
      expect(find.text('0 pcs'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    },
  );

  testWidgets('scheduled inventory locks both stock screens', (tester) async {
    final kioskBanner = await tester.runAsync(
      () => rootBundle.load('assets/illustrations/inventory_kiosk_v2.png'),
    );
    expect(kioskBanner?.lengthInBytes, greaterThan(0));
    await _openInventory(tester, false);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.semanticLabel == 'Mall kiosk with bins of wrapped snacks',
      ),
      findsOneWidget,
    );
    expect(find.text('Pcs: 8'), findsOneWidget);
    expect(
      find.text('Promoter counts can be saved on Mondays (IST).'),
      findsNothing,
    );
    final kioskButton = find.widgetWithText(TextButton, 'Edit').first;
    expect(tester.widget<TextButton>(kioskButton).onPressed, isNull);
    expect(find.textContaining('SEALED UNTIL'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await _openInventory(tester, false, backOffice: true);
    expect(find.text('Pcs: 8'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.semanticLabel == 'Mall stockroom with cartons on shelves',
      ),
      findsOneWidget,
    );
    final button = find.widgetWithText(OutlinedButton, 'Edit').first;
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    expect(find.textContaining('SEALED UNTIL'), findsOneWidget);
  });
}
