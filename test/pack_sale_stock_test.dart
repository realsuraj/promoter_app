import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/features/sales/domain/models.dart';
import 'package:promoter_kiosk/features/sales/presentation/pack_sale_sheet.dart';

void main() {
  testWidgets('pack picker shows stock after reservations from other packs', (
    tester,
  ) async {
    const products = [
      Product(
        id: 'bag',
        name: 'Assorted Bag',
        sku: 'BAG',
        price: 419,
        availableQuantity: 4,
        totalQuantity: 2,
      ),
      Product(
        id: 'cocoa',
        name: 'Cocoa & Milk',
        sku: 'COCOA',
        price: 0,
        availableQuantity: 8,
        role: 'CHILD',
        parentIds: ['bag', 'other-pack'],
      ),
      Product(
        id: 'vanilla',
        name: 'Vanilla',
        sku: 'VANILLA',
        price: 0,
        availableQuantity: 1,
        role: 'CHILD',
        parentIds: ['bag', 'other-pack'],
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PackSaleSheet(
            products: products,
            initialItems: const [
              {
                'productId': 'bag',
                'quantity': 1,
                'unitPrice': 419,
                'children': [
                  {'productId': 'cocoa', 'quantity': 2},
                ],
              },
              {
                'productId': 'other-pack',
                'quantity': 1,
                'unitPrice': 250,
                'children': [
                  {'productId': 'cocoa', 'quantity': 3},
                  {'productId': 'vanilla', 'quantity': 1},
                ],
              },
            ],
            onChanged: (_) {},
            onSave: (_) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Edit'));
    await tester.pumpAndSettle();

    expect(find.text('4 packs available'), findsOneWidget);
    expect(find.text('Packs'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('Selected 2 / 2 pieces'), findsOneWidget);
    expect(find.text('5 available'), findsOneWidget);
    expect(find.text('Out of stock'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Out of stock')).dy,
      lessThan(tester.getTopLeft(find.text('4 packs available')).dy),
    );
  });
}
