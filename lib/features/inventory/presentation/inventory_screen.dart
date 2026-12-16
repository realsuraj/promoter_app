import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../sales/data/sales_orders.dart';
import '../../sales/presentation/products_revision.dart';
import '../domain/inventory.dart';

String _message(Object error) {
  if (error is DioException) {
    final response = error.response?.data;
    if (response is Map && response['message'] is String) {
      return response['message'] as String;
    }
    if (error.response?.statusCode == 404) {
      return 'Inventory is unavailable. Check with your administrator.';
    }
    return 'Could not reach inventory. Check your connection and retry.';
  }
  if (error is StateError) return error.message;
  return 'Could not open inventory. Try again.';
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, this.productId});

  final String? productId;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  late Future<InventorySnapshot> _inventory;
  bool _backOffice = false;

  @override
  void initState() {
    super.initState();
    _inventory = _load();
  }

  Future<InventorySnapshot> _load() async {
    final api = context.read<ApiClient>();
    if (await context.read<TokenStore>().isOfflineSession()) {
      throw StateError('Sign in online to view and submit inventory counts.');
    }
    return api.getInventory();
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() {
      _inventory = next;
    });
    try {
      await next;
    } catch (_) {
      // The FutureBuilder presents the same error and a retry action.
    }
  }

  Future<void> _edit(
    InventorySnapshot inventory,
    InventoryProduct product,
    InventoryBalance balance,
  ) async {
    final api = context.read<ApiClient>();
    final tokens = context.read<TokenStore>();
    final queue = context.read<SalesOrders>().queue;
    final revision = context.read<ProductsRevisionCubit>();
    final owner = await tokens.userId();
    if (!mounted || owner == null) return;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder:
          (context) => _CountDialog(
            title: product.name,
            location: inventory.locationName,
            balance: balance,
            current: product.count(balance),
            onSave: (submissionId, count) async {
              if (await tokens.userId() != owner) {
                throw StateError('Your session changed. Reopen inventory.');
              }
              if (balance == InventoryBalance.kiosk &&
                  (await (await queue).pending(owner)).isNotEmpty) {
                throw StateError(
                  'Sync pending sales before counting kiosk stock.',
                );
              }
              await api.saveInventoryCount(
                submissionId: submissionId,
                locationId: inventory.locationId,
                product: product,
                balance: balance,
                count: count,
              );
            },
          ),
    );
    if (!mounted) return;
    if (saved == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Inventory count saved.')));
    }
    await _refresh();
    if (saved != true || balance != InventoryBalance.kiosk) return;

    try {
      final catalog = await api.getProducts();
      if (await tokens.userId() != owner) return;
      await (await queue).saveProducts(
        owner,
        catalog.map((product) => product.toCatalogJson()).toList(),
      );
      if (mounted) revision.increment();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Refresh Sales to load the new stock.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Inventory',
    actions: [
      IconButton(
        tooltip: 'Back to products',
        onPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/products');
          }
        },
        icon: const Icon(Icons.arrow_back),
      ),
      IconButton(
        tooltip: 'Refresh inventory',
        onPressed: _refresh,
        icon: const Icon(Icons.refresh),
      ),
    ],
    child: FutureBuilder<InventorySnapshot>(
      future: _inventory,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: loackerPagePadding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_message(snapshot.error!), textAlign: TextAlign.center),
                  TextButton(onPressed: _refresh, child: const Text('Retry')),
                ],
              ),
            ),
          );
        }
        final inventory = snapshot.requireData;
        final productId = widget.productId;
        final products = inventory.products.where(
          (item) =>
              productId == null
                  ? !_backOffice || item.hasBackOfficeStock
                  : item.id == productId,
        );
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: loackerPagePadding,
            children: [
              Text(
                inventory.locationName,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (inventory.mondayOnly)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Promoter counts can be saved on Mondays (IST).'),
                ),
              const SizedBox(height: 12),
              if (productId == null)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Kiosk')),
                    ButtonSegment(value: true, label: Text('Back office')),
                  ],
                  selected: {_backOffice},
                  onSelectionChanged:
                      (values) => setState(() => _backOffice = values.single),
                ),
              const SizedBox(height: 12),
              if (products.isEmpty)
                LoackerCard(
                  child: Text(
                    productId == null
                        ? 'No products available.'
                        : 'This product is no longer available at your kiosk.',
                  ),
                ),
              for (final product in products)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: LoackerCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          product.name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (product.sku.isNotEmpty) Text(product.sku),
                        if (productId != null || !_backOffice)
                          _balance(inventory, product, InventoryBalance.kiosk),
                        if ((productId != null || _backOffice) &&
                            product.hasBackOfficeStock) ...[
                          if (product.unitsPerBox case final int size) ...[
                            Text('$size ${product.unit} per sealed box'),
                            _balance(
                              inventory,
                              product,
                              InventoryBalance.boxes,
                            ),
                          ],
                          _balance(inventory, product, InventoryBalance.loose),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  Widget _balance(
    InventorySnapshot inventory,
    InventoryProduct product,
    InventoryBalance balance,
  ) {
    final count = product.count(balance);
    final label =
        balance == InventoryBalance.kiosk && product.isMini
            ? 'Kiosk minis'
            : balance.label;
    return Row(
      children: [
        Expanded(child: Text('$label: $count')),
        TextButton(
          onPressed:
              inventory.canUpdate
                  ? () => _edit(inventory, product, balance)
                  : null,
          child: Text('Edit ${label.toLowerCase()}'),
        ),
      ],
    );
  }
}

class _CountDialog extends StatefulWidget {
  const _CountDialog({
    required this.title,
    required this.location,
    required this.balance,
    required this.current,
    required this.onSave,
  });

  final String title;
  final String location;
  final InventoryBalance balance;
  final int current;
  final Future<void> Function(String submissionId, int count) onSave;

  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  static final _wholeNumber = RegExp(r'^[0-9]+$');
  final _quantity = TextEditingController();
  bool _saving = false;
  String? _error;
  int? _submittedQuantity;
  String? _submissionId;

  int? get _validQuantity {
    final input = _quantity.text;
    if (!_wholeNumber.hasMatch(input)) return null;
    final count = int.tryParse(input, radix: 10);
    return count != null && count <= 2147483647 ? count : null;
  }

  Future<void> _save() async {
    final count = _validQuantity;
    if (count == null || _saving) return;
    if (_submittedQuantity != count) {
      _submittedQuantity = count;
      _submissionId = const Uuid().v4();
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await widget.onSave(_submissionId!, count);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _saving = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.location),
          const SizedBox(height: 8),
          Text(
            'Current ${widget.balance.label.toLowerCase()}: ${widget.current}',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _quantity,
            autofocus: true,
            enabled: !_saving,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Counted ${widget.balance.label.toLowerCase()}',
              helperText: 'This replaces the current count.',
              errorText:
                  _quantity.text.isNotEmpty && _validQuantity == null
                      ? 'Enter a whole number up to 2,147,483,647.'
                      : null,
            ),
            onChanged: (_) => setState(() => _error = null),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving || _validQuantity == null ? null : _save,
          child: Text(
            _saving
                ? 'Saving…'
                : _validQuantity == 0
                ? 'Save count of 0'
                : 'Save count',
          ),
        ),
      ],
    ),
  );
}
