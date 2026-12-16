import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../../core/widgets/shimmer_loading.dart';
import '../data/offline_sales_queue.dart';
import 'products_revision.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  late Future<List<Map<String, Object?>>> _products;
  late final StreamSubscription<int> _productsRevisionSubscription;
  @override
  void initState() {
    super.initState();
    _products = _load();
    _productsRevisionSubscription = context
        .read<ProductsRevisionCubit>()
        .stream
        .listen((_) {
          if (mounted)
            setState(() {
              _products = _load();
            });
        });
  }

  @override
  void dispose() {
    unawaited(_productsRevisionSubscription.cancel());
    super.dispose();
  }

  Future<List<Map<String, Object?>>> _load() async {
    final ownerId = await context.read<TokenStore>().userId();
    if (ownerId == null) return [];
    final queue = await OfflineSalesQueue.open();
    final profile = await queue.localProfile(ownerId);
    final locationName = profile?['locationName']?.toString();
    return (await queue.products(ownerId))
        .map((product) => {...product, 'location_name': locationName})
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Products',
    actions: [
      TextButton.icon(
        onPressed: () => context.push('/products/inventory'),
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
        return RefreshIndicator(
          onRefresh: () async {
            setState(() {
              _products = _load();
            });
            await _products;
          },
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
              ...snapshot.data!.map(
                (product) => Padding(
                  padding: const EdgeInsets.only(bottom: 11),
                  child: _ProductCard(product: product),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.product});
  final Map<String, Object?> product;

  @override
  Widget build(BuildContext context) => LoackerCard(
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
              if (((product['available_quantity'] as num?)?.toInt() ?? 0) <=
                  0) ...[
                const SizedBox(height: 3),
                const Text(
                  'Out of stock',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: loackerAccent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}
