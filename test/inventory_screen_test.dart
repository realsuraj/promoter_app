import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/inventory/domain/inventory.dart';
import 'package:promoter_kiosk/features/inventory/presentation/inventory_screen.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/data/sales_orders.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_revision.dart';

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
  Future<InventorySnapshot> getInventory() async => InventorySnapshot.fromJson({
    'locationId': 'powai',
    'locationName': 'Powai Freshpik Mumbai',
    'mondayOnly': true,
    'canUpdate': canUpdate,
    'products': [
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
    ],
  });

  @override
  Future<void> saveInventoryCount({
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

Future<_InventoryApi> _openInventory(WidgetTester tester, bool enabled) async {
  final tokens = _Tokens();
  final api = _InventoryApi(tokens, canUpdate: enabled);
  final revision = ProductsRevisionCubit();
  addTearDown(revision.close);
  await tester.pumpWidget(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<TokenStore>.value(value: tokens),
        RepositoryProvider<ApiClient>.value(value: api),
        RepositoryProvider<ProductsRevisionCubit>.value(value: revision),
        RepositoryProvider<SalesOrders>.value(
          value: SalesOrders(
            queue: Completer<OfflineSalesQueue>().future,
            api: api,
            tokens: tokens,
          ),
        ),
      ],
      child: const MaterialApp(home: InventoryScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('a loose count starts blank and saves independently of boxes', (
    tester,
  ) async {
    final api = await _openInventory(tester, true);
    await tester.tap(find.text('Back office'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Count loose units'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.enterText(field, '12.5');
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.enterText(field, '0');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save count of 0'));
    await tester.pumpAndSettle();
    expect(api.saves, 1);
    expect(find.text('Loose units: 0'), findsOneWidget);
    expect(find.text('Sealed boxes: 2'), findsOneWidget);
  });

  testWidgets('restricted days show the balance and disable entry', (
    tester,
  ) async {
    await _openInventory(tester, false);
    expect(find.text('Kiosk minis: 8'), findsOneWidget);
    expect(
      find.text('Promoter counts can be saved on Mondays (IST).'),
      findsOneWidget,
    );
    final button = find.widgetWithText(TextButton, 'Count kiosk minis');
    expect(tester.widget<TextButton>(button).onPressed, isNull);
  });
}
