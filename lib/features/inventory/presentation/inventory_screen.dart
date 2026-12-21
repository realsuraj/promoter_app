import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
import '../data/inventory_counts.dart';
import '../data/inventory_sync.dart';
import '../domain/inventory.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, this.productId});

  final String? productId;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  late final InventorySync _sync;
  late final StreamSubscription<void> _changes;
  late Future<InventoryState> _inventory;
  bool _backOffice = false;

  @override
  void initState() {
    super.initState();
    _sync = context.read<InventorySync>();
    _inventory = _sync.read();
    _changes = _sync.changes.listen((_) {
      if (mounted)
        setState(() {
          _inventory = _sync.read();
        });
    });
    unawaited(_refresh());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      await _sync.synchronize();
    } catch (_) {
      // Read the existing SQLite state even if the sync could not start.
    } finally {
      if (mounted)
        setState(() {
          _inventory = _sync.read();
        });
    }
  }

  Future<void> _edit(
    InventorySnapshot inventory,
    InventoryProduct product,
    Set<InventoryBalance> balances, {
    String? imageUrl,
  }) async {
    final owner = await context.read<TokenStore>().userId();
    if (!mounted || owner == null) return;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => _CountDialog(
            product: product,
            imageUrl: imageUrl,
            balances: balances,
            onSave:
                (counts) => _sync.stageCounts(owner, inventory, [
                  for (final entry in counts.entries)
                    InventoryCount(
                      id: const Uuid().v4(),
                      locationId: inventory.locationId,
                      product: product,
                      balance: entry.key,
                      quantity: entry.value,
                    ),
                ]),
          ),
    );
    if (!mounted || saved != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Inventory saved on this phone.')),
    );
    await _refresh();
  }

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Inventory',
    actions: [
      if (widget.productId == null)
        TextButton.icon(
          onPressed: () => context.push('/inventory/products'),
          icon: const Icon(Icons.category_outlined),
          label: const Text('Products'),
          style: TextButton.styleFrom(foregroundColor: Colors.white),
        )
      else
        IconButton(
          tooltip: 'Back to products',
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/inventory/products');
            }
          },
          icon: const Icon(Icons.arrow_back),
        ),
      IconButton(
        tooltip: 'Sync inventory',
        onPressed: _refresh,
        icon: const Icon(Icons.refresh),
      ),
    ],
    child: FutureBuilder<InventoryState>(
      future: _inventory,
      builder: (context, snapshot) {
        if (!snapshot.hasData && !snapshot.hasError) {
          return const Center(child: CircularProgressIndicator());
        }
        final state = snapshot.data;
        final inventory = state?.snapshot;
        if (inventory == null) {
          return Center(
            child: Padding(
              padding: loackerPagePadding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    snapshot.hasError
                        ? inventoryError(snapshot.error!)
                        : state?.error ??
                            'Connect to load your assigned inventory.',
                    textAlign: TextAlign.center,
                  ),
                  TextButton(onPressed: _refresh, child: const Text('Retry')),
                ],
              ),
            ),
          );
        }
        final entries = state!.entries;
        final canEdit =
            inventory.canCountAt(DateTime.now()) &&
            (!state.online || inventory.canUpdate);
        final productId = widget.productId;
        final products = inventory.products.where(
          (item) =>
              productId == null
                  ? !_backOffice || item.hasBackOfficeStock
                  : item.id == productId,
        );
        final orderedProducts = [
          ...products.where((product) => product.isMini),
          ...products.where((product) => !product.isMini),
        ];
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
              if (!state.online)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Showing saved stock. New counts sync when the connection returns.',
                  ),
                ),
              if (inventory.mondayOnly)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Promoter counts can be saved on Mondays (IST).'),
                ),
              const SizedBox(height: 12),
              for (final entry in entries.where(
                (entry) => productId == null || entry.product.id == productId,
              ))
                LoackerCard(
                  child: ListTile(
                    title: Text(
                      '${entry.product.name} · ${entry.balance.label}: ${entry.quantity}',
                    ),
                    subtitle: Text(entry.review ?? 'Pending sync'),
                    trailing:
                        entry.review == null
                            ? null
                            : TextButton(
                              onPressed: () async {
                                await _sync.discardReview(entry.id);
                                if (mounted) await _refresh();
                              },
                              child: const Text('Discard'),
                            ),
                  ),
                ),
              if (productId == null) ...[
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
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset(
                    _backOffice
                        ? 'assets/illustrations/inventory_back_office.png'
                        : 'assets/illustrations/inventory_kiosk_v2.png',
                    width: double.infinity,
                    height: 110,
                    fit: BoxFit.cover,
                    cacheWidth: 1080,
                    semanticLabel:
                        _backOffice
                            ? 'Mall stockroom with cartons on shelves'
                            : 'Mall kiosk with bins of wrapped snacks',
                    errorBuilder: (_, _, _) => const SizedBox(height: 110),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (orderedProducts.isEmpty)
                LoackerCard(
                  child: Text(
                    productId == null
                        ? 'No products available.'
                        : 'This product is no longer available at your kiosk.',
                  ),
                ),
              for (final product in orderedProducts)
                _productCard(
                  context,
                  inventory,
                  product,
                  entries,
                  canEdit,
                  state.imageUrls[product.id],
                ),
            ],
          ),
        );
      },
    ),
  );

  Widget _productCard(
    BuildContext context,
    InventorySnapshot inventory,
    InventoryProduct product,
    List<InventoryCount> entries,
    bool canEdit,
    String? imageUrl,
  ) {
    final showDetail = widget.productId != null;
    final showBackOffice =
        (_backOffice || showDetail) && product.hasBackOfficeStock;
    final pending = {
      for (final entry in entries)
        if (entry.locationId == inventory.locationId &&
            entry.product.id == product.id)
          entry.balance,
    };
    final backOfficeBalances = {
      if (product.unitsPerBox != null) InventoryBalance.boxes,
      InventoryBalance.loose,
    }..removeAll(pending);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LoackerCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LoackerProductImage(
              imageUrl: imageUrl,
              size: 62,
              fit: BoxFit.contain,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (product.sku.isNotEmpty) Text(product.sku),
                  const SizedBox(height: 8),
                  if (showDetail || !_backOffice)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Kiosk ${product.unit}: ${product.kioskStock}',
                          ),
                        ),
                        TextButton.icon(
                          onPressed:
                              canEdit &&
                                      !pending.contains(InventoryBalance.kiosk)
                                  ? () => _edit(inventory, product, {
                                    InventoryBalance.kiosk,
                                  }, imageUrl: imageUrl)
                                  : null,
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('Edit'),
                        ),
                      ],
                    ),
                  if (showBackOffice) ...[
                    if (showDetail) ...[
                      const SizedBox(height: 8),
                      const Text('Back office'),
                    ],
                    if (product.unitsPerBox case final int size) ...[
                      Text('Cartons: ${product.boxes}'),
                      Text('$size ${product.unit} per carton'),
                    ],
                    Text('Pcs: ${product.looseUnits}'),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed:
                            canEdit && backOfficeBalances.isNotEmpty
                                ? () => _edit(
                                  inventory,
                                  product,
                                  backOfficeBalances,
                                  imageUrl: imageUrl,
                                )
                                : null,
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Edit'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountDialog extends StatefulWidget {
  const _CountDialog({
    required this.product,
    this.imageUrl,
    required this.balances,
    required this.onSave,
  });

  final InventoryProduct product;
  final String? imageUrl;
  final Set<InventoryBalance> balances;
  final Future<void> Function(Map<InventoryBalance, int>) onSave;

  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  static final _wholeNumber = RegExp(r'^[0-9]+$');
  final _inputs = <InventoryBalance, String>{};
  bool _saving = false;
  String? _error;

  int? _quantity(String input) {
    if (!_wholeNumber.hasMatch(input)) return null;
    final count = int.tryParse(input);
    return count != null && count <= 2147483647 ? count : null;
  }

  Map<InventoryBalance, int> get _counts => {
    for (final entry in _inputs.entries)
      if (_quantity(entry.value) case final count?) entry.key: count,
  };

  bool get _hasInvalidCount => _inputs.values.any(
    (value) => value.isNotEmpty && _quantity(value) == null,
  );

  Future<void> _save() async {
    final counts = _counts;
    if (counts.isEmpty || _hasInvalidCount || _saving) return;
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await widget.onSave(counts);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = inventoryError(error);
          _saving = false;
        });
      }
    }
  }

  String _label(InventoryBalance balance) =>
      balance == InventoryBalance.kiosk && widget.product.isMini
          ? 'Kiosk minis'
          : balance.label;

  @override
  Widget build(BuildContext context) {
    final counts = _counts;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Entry inventory'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final balance in widget.balances)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextField(
                  key: ValueKey(balance),
                  autofocus: balance == widget.balances.first,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _label(balance),
                    prefixIcon:
                        balance == InventoryBalance.boxes
                            ? Padding(
                              padding: const EdgeInsets.all(8),
                              child: Image.asset(
                                'assets/illustrations/inventory_carton.png',
                                width: 30,
                                height: 32,
                                fit: BoxFit.contain,
                                cacheWidth: 96,
                                semanticLabel: 'Cardboard carton',
                                errorBuilder:
                                    (_, _, _) =>
                                        const Icon(Icons.inventory_2_outlined),
                              ),
                            )
                            : Padding(
                              padding: const EdgeInsets.all(8),
                              child: LoackerProductImage(
                                imageUrl: widget.imageUrl,
                                size: 30,
                                fit: BoxFit.contain,
                              ),
                            ),
                    helperText: 'Current: ${widget.product.count(balance)}',
                    errorText:
                        (_inputs[balance]?.isNotEmpty ?? false) &&
                                !counts.containsKey(balance)
                            ? 'Enter a whole number up to 2,147,483,647.'
                            : null,
                  ),
                  onChanged:
                      (value) => setState(() {
                        _inputs[balance] = value;
                        _error = null;
                      }),
                ),
              ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error,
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
            onPressed:
                _saving || counts.isEmpty || _hasInvalidCount ? null : _save,
            child: Text(
              _saving
                  ? 'Saving…'
                  : counts.length == 1 && counts.values.single == 0
                  ? 'Save count of 0'
                  : 'Save count',
            ),
          ),
        ],
      ),
    );
  }
}
