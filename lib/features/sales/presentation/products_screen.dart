import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../../core/widgets/shimmer_loading.dart';
import '../../inventory/domain/inventory.dart';
import '../../inventory/data/inventory_sync.dart';
import '../data/offline_sales_queue.dart';
import '../data/sales_orders.dart';
import 'products_revision.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  late Future<List<Map<String, Object?>>> _products;
  late Future<InventoryState?> _inventory;
  InventorySync? _inventorySync;
  StreamSubscription<void>? _inventoryChanges;
  late final StreamSubscription<int> _productsRevisionSubscription;
  @override
  void initState() {
    super.initState();
    _products = _load();
    _inventorySync = context.read<InventorySync?>();
    _inventory = _loadInventory();
    _inventoryChanges = _inventorySync?.changes.listen((_) {
      if (mounted)
        setState(() {
          _inventory = _loadInventory();
        });
    });
    _productsRevisionSubscription = context
        .read<ProductsRevisionCubit>()
        .stream
        .listen((_) {
          if (mounted)
            setState(() {
              _products = _load();
              _inventory = _loadInventory();
            });
        });
  }

  @override
  void dispose() {
    unawaited(_productsRevisionSubscription.cancel());
    unawaited(_inventoryChanges?.cancel());
    super.dispose();
  }

  Future<List<Map<String, Object?>>> _load() async {
    final sharedQueue = context.read<SalesOrders?>()?.queue;
    final ownerId = await context.read<TokenStore>().userId();
    if (ownerId == null) return [];
    final queue = await (sharedQueue ?? OfflineSalesQueue.open());
    return queue.products(ownerId);
  }

  Future<InventoryState?> _loadInventory() async {
    try {
      return await _inventorySync?.read();
    } catch (_) {
      // The catalog can still show the last locally saved kiosk quantity.
      return null;
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _products = _load();
      _inventory = _loadInventory();
    });
    try {
      await Future.wait([
        _products,
        _inventory,
        if (_inventorySync case final sync?) sync.synchronize(),
      ]);
    } catch (_) {
      // The product list reports load failures in its FutureBuilder.
    }
  }

  Future<void> _openInventory(String productId) async {
    await context.push(
      Uri(
        path: '/inventory/edit',
        queryParameters: {'product': productId},
      ).toString(),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Products',
    actions: [
      TextButton.icon(
        onPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/inventory');
          }
        },
        icon: const Icon(Icons.inventory_2_outlined),
        label: const Text('Inventory'),
        style: TextButton.styleFrom(foregroundColor: Colors.white),
      ),
    ],
    child: FutureBuilder<List<Map<String, Object?>>>(
      future: _products,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text('Assigned products could not be opened.'),
          );
        if (!snapshot.hasData) {
          return ListView(
            padding: loackerPagePadding,
            children: const [
              ShimmerCardRows(label: 'Loading products', count: 4),
            ],
          );
        }
        return FutureBuilder<InventoryState?>(
          future: _inventory,
          builder: (context, inventorySnapshot) {
            final inventory = inventorySnapshot.data;
            final stock = {
              for (final product
                  in inventory?.snapshot?.products ?? <InventoryProduct>[])
                product.id: product,
            };
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: loackerPagePadding,
                children: [
                  if (snapshot.data!.isEmpty)
                    const LoackerCard(
                      child: Text(
                        'No products assigned. Contact your administrator.',
                      ),
                    ),
                  ...snapshot.data!.map((product) {
                    final id = product['product_id'] as String?;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 11),
                      child: _ProductCard(
                        product: product,
                        stock: stock[id],
                        online: inventory?.online ?? false,
                        onTap: id == null ? null : () => _openInventory(id),
                      ),
                    );
                  }),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    this.stock,
    this.onTap,
    required this.online,
  });
  final Map<String, Object?> product;
  final InventoryProduct? stock;
  final VoidCallback? onTap;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final storedCount = (product['available_quantity'] as num?)?.toInt();
    final current = stock;
    final kioskCount = current?.kioskStock ?? storedCount;
    final label =
        current == null || !online ? 'Saved kiosk stock' : 'Kiosk stock';
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(17),
      child: LoackerCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            LoackerProductImage(
              imageUrl: product['image_url']?.toString(),
              size: 48,
              fit: BoxFit.contain,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: product['name']?.toString() ?? 'Product',
                    child: Text(
                      product['name']?.toString() ?? 'Product',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    kioskCount == null
                        ? 'Kiosk stock unavailable'
                        : '$label: $kioskCount ${current?.unit ?? 'units'}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: kioskCount == 0 ? loackerAccent : null,
                    ),
                  ),
                  if (current != null && current.hasBackOfficeStock)
                    Text(
                      '${online ? 'Back office' : 'Saved back office'}: '
                      '${current.unitsPerBox == null ? '' : '${current.boxes} sealed boxes · '}'
                      '${current.looseUnits} loose ${current.unit}',
                      style: const TextStyle(fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
