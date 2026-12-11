import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../core/security/token_store.dart';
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
          if (mounted) setState(() => _products = _load());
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
        setState(() => _products = _load());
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Assigned products'),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: () => setState(() => _products = _load()),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<Map<String, Object?>>>(
      future: _products,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text('Assigned products could not be opened.'),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final money = NumberFormat.currency(locale: 'en_IN', symbol: '₹');
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Products are managed by your administrator. Import an updated access file to refresh this catalog.',
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _importing ? null : _importProducts,
              icon:
                  _importing
                      ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : const Icon(Icons.file_open_outlined),
              label: Text(_importing ? 'Importing…' : 'Import products'),
            ),
            const SizedBox(height: 16),
            if (snapshot.data!.isEmpty)
              const Text(
                'No assigned products. Ask your administrator for a new file.',
              ),
            ...snapshot.data!.map(
              (product) => Card(
                child: ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: Text(product['name']! as String),
                  subtitle: Text(
                    '${product['sku']} · ${product['available_quantity']} available at ${product['location_name'] ?? 'assigned kiosk'}',
                  ),
                  trailing: Text(money.format(product['price'])),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
