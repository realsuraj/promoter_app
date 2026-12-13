import 'dart:async';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../domain/promoter_models.dart';
import 'offline_sales_queue.dart';

class SalesOrdersSnapshot {
  const SalesOrdersSnapshot(this.orders, this.productImages);

  final List<SaleHistory> orders;
  final Map<String, String?> productImages;
}

class SalesOrders {
  SalesOrders({required this.queue, required this.api, required this.tokens});

  final Future<OfflineSalesQueue> queue;
  final ApiClient api;
  final TokenStore tokens;
  final _refreshes = <String, Future<void>>{};

  Stream<SalesOrdersSnapshot> watch(
    Future<String?> ownerId, {
    int? limit,
  }) async* {
    final owner = await ownerId;
    if (owner == null) {
      yield const SalesOrdersSnapshot([], {});
      return;
    }
    final storage = await queue;
    final changes = Stream<void>.multi((controller) {
      final subscription = storage.ordersChanged.listen(
        controller.add,
        onDone: controller.close,
      );
      controller.onCancel = subscription.cancel;
      controller.add(null);
    });
    yield* changes.asyncMap((_) async {
      final sales = await storage.recent(owner, limit: limit);
      final products = await storage.products(owner);
      return SalesOrdersSnapshot(
        sales.map((sale) => sale.toHistory()).toList(growable: false),
        {
          for (final product in products)
            product['product_id'].toString(): product['image_url']?.toString(),
        },
      );
    });
  }

  Future<void> refresh(Future<String?> ownerId) async {
    final owner = await ownerId;
    if (owner == null) return;
    await (_refreshes[owner] ??= _refresh(owner).whenComplete(() {
      _refreshes.remove(owner);
    }));
  }

  Future<void> _refresh(String owner) async {
    try {
      if (await tokens.isOfflineSession() ||
          await tokens.isBackendDisabled() ||
          await tokens.userId() != owner) {
        return;
      }
      final remote = await api.getSalesHistory();
      if (await tokens.userId() != owner) return;
      await (await queue).saveServerSales(owner, [
        for (final sale in remote)
          {
            'transactionId': sale.transactionId,
            'createdAt': sale.createdAt.toUtc().toIso8601String(),
            'status': sale.status,
            'items': [
              for (final item in sale.items)
                {
                  'productId': item.productId ?? '',
                  'productName': item.productName,
                  'sku': item.sku,
                  'quantity': item.quantity,
                  'unitPrice': item.unitPrice,
                  'totalAmount': item.totalAmount,
                  'children': item.children,
                },
            ],
          },
      ]);
    } catch (_) {
      // The order stream continues to show the local cache when offline.
    }
  }
}
