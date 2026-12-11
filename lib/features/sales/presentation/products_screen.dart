import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../authentication/presentation/import_access_file_flow.dart';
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
  bool _importing = false;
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

  Future<void> _importProducts() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final ownerId = await context.read<TokenStore>().userId();
      if (ownerId == null) throw StateError('Sign in before importing a file.');
      final imported = await importAccessFileForOwner(
        context,
        ownerId: ownerId,
      );
      if (!mounted) return;
      if (imported) {
        setState(() {
          _products = _load();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Products imported successfully.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Products',
    child: FutureBuilder<List<Map<String, Object?>>>(
      future: _products,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text('Assigned products could not be opened.'),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final money = NumberFormat.currency(locale: 'en_IN', symbol: '₹');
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
              LoackerCard(
                color: const Color(0xFFFFF3F3),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        LoackerBoxIcon(size: 27),
                        SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            'Products are managed by your administrator. Import an updated access file to refresh this catalog.',
                            style: TextStyle(fontSize: 13, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _importing ? null : _importProducts,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: loackerAccent,
                        backgroundColor: Colors.white,
                        side: const BorderSide(color: loackerAccent),
                        shape: const StadiumBorder(),
                        minimumSize: const Size.fromHeight(38),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const TextStyle(
                          fontFamily: 'Roboto',
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      icon:
                          _importing
                              ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                              : const Icon(Icons.file_upload_outlined),
                      label: Text(
                        _importing ? 'Importing…' : 'Import products',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (snapshot.data!.isEmpty)
                const LoackerCard(
                  child: Text(
                    'No assigned products. Ask your administrator for a new file.',
                  ),
                ),
              ...snapshot.data!.map(
                (product) => Padding(
                  padding: const EdgeInsets.only(bottom: 11),
                  child: _ProductCard(product: product, money: money),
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
  const _ProductCard({required this.product, required this.money});
  final Map<String, Object?> product;
  final NumberFormat money;

  @override
  Widget build(BuildContext context) {
    final quantity = (product['available_quantity'] as num?)?.toInt() ?? 0;
    final inStock = quantity > 0;
    return LoackerCard(
      padding: const EdgeInsets.all(10),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final compact =
              bounds.maxWidth < 310 ||
              MediaQuery.textScalerOf(context).scale(1) > 1.2;
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product['name']?.toString() ?? 'Product',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  letterSpacing: -.4,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                '${product['sku']} · $quantity available\nat ${product['location_name'] ?? 'assigned kiosk'}',
                style: const TextStyle(fontSize: 13, height: 1.35),
              ),
            ],
          );
          final price = LoackerBadge(
            label: money.format(product['price']),
            fontSize: 15,
          );
          final stock = LoackerBadge(
            label: inStock ? 'In Stock' : 'Out of Stock',
            color: inStock ? const Color(0xFF086600) : const Color(0xFFBF0008),
            background: inStock ? const Color(0xFFE1FFD7) : loackerBlush,
            fontSize: 11,
          );
          return Row(
            children: [
              LoackerProductImage(
                imageUrl: product['image_url']?.toString(),
                size: compact ? 60 : 70,
              ),
              const SizedBox(width: 11),
              Expanded(
                child:
                    compact
                        ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            details,
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [price, stock],
                            ),
                          ],
                        )
                        : details,
              ),
              if (!compact) ...[
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [price, const SizedBox(height: 30), stock],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
