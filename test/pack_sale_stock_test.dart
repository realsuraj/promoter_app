import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/features/sales/domain/models.dart';
import 'package:promoter_kiosk/features/sales/presentation/pack_sale_sheet.dart';

void main() {
  testWidgets('quantity accepts consecutive digits and repeats while held', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    tester.platformDispatcher.textScaleFactorTestValue = 2.25;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PackSaleSheet(
            products: const [
              Product(
                id: 'pack',
                name: 'Pack',
                sku: 'PACK',
                price: 100,
                availableQuantity: 1,
                totalQuantity: 20,
              ),
              Product(
                id: 'piece',
                name: 'Piece',
                sku: 'PIECE',
                price: 0,
                availableQuantity: 16,
                role: 'CHILD',
                parentIds: ['pack'],
              ),
            ],
            initialItems: const [],
            onChanged: (_) {},
            onSave: (_) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    final quantity = find.byType(TextField);
    String value() => tester.widget<TextField>(quantity).controller!.text;
    await tester.enterText(quantity, '');
    await tester.pump();
    expect(value(), isEmpty);
    await tester.enterText(quantity, '1');
    await tester.pump();
    await tester.enterText(quantity, '12');
    await tester.pump();
    expect(find.text('Selected 12 / 20 pieces'), findsOneWidget);
    final editable =
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .renderEditable;
    final boxes = editable.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 2),
    );
    expect(boxes, isNotEmpty);
    expect(boxes.first.left, greaterThanOrEqualTo(0));
    expect(boxes.last.right, lessThanOrEqualTo(editable.size.width));

    final plus = find.byTooltip('Increase quantity');
    await tester.tap(plus);
    await tester.pump();
    expect(value(), '13');
    final increment = await tester.startGesture(tester.getCenter(plus));
    await tester.pump(const Duration(seconds: 2));
    await increment.up();
    await tester.pump();
    expect(value(), '16');
    expect(find.text('Quantity not available'), findsNothing);

    final minus = find.byTooltip('Decrease quantity');
    final decrement = await tester.startGesture(tester.getCenter(minus));
    await tester.pump(const Duration(milliseconds: 950));
    await decrement.up();
    await tester.pump();
    final afterRelease = int.parse(value());
    expect(afterRelease, inInclusiveRange(1, 13));
    await tester.pump(const Duration(seconds: 1));
    expect(value(), '$afterRelease');
    final clear = await tester.startGesture(tester.getCenter(minus));
    await tester.pump(const Duration(seconds: 3));
    await clear.up();
    await tester.pump();
    expect(value(), '0');
  });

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
