import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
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
                (counts) => _sync.stageCounts(owner, [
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
              if (inventory.locationCity?.isNotEmpty == true)
                Text(inventory.locationCity!),
              if (!state.online)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Showing saved stock. New counts sync when the connection returns.',
                  ),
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                LoackerProductImage(
                  imageUrl: imageUrl,
                  size: 48,
                  fit: BoxFit.contain,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (product.sku.isNotEmpty)
                        Text(
                          product.sku,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (showDetail || !_backOffice) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Pcs: ${NumberFormat.decimalPattern('en_IN').format(product.kioskStock)}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  TextButton.icon(
                    onPressed:
                        pending.contains(InventoryBalance.kiosk)
                            ? null
                            : () => _edit(inventory, product, {
                              InventoryBalance.kiosk,
                            }, imageUrl: imageUrl),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit'),
                  ),
                ],
              ),
            ],
            if (showBackOffice) ...[
              const SizedBox(height: 10),
              if (showDetail)
                Text(
                  'Back office',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              _BackOfficeStock(product: product, imageUrl: imageUrl),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed:
                      backOfficeBalances.isEmpty
                          ? null
                          : () => _edit(
                            inventory,
                            product,
                            backOfficeBalances,
                            imageUrl: imageUrl,
                          ),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Edit'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BackOfficeStock extends StatelessWidget {
  const _BackOfficeStock({required this.product, this.imageUrl});

  final InventoryProduct product;
  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    final capacity = product.unitsPerBox;
    final number = NumberFormat.decimalPattern('en_IN');
    final loose = _StockTile(
      label: product.isMini ? 'Loose minis' : 'Loose pieces',
      value: '${number.format(product.looseUnits)} ${product.unit}',
      image: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _CartonImage(open: true),
          const SizedBox(width: 4),
          LoackerProductImage(
            imageUrl: imageUrl,
            size: 28,
            fit: BoxFit.contain,
          ),
        ],
      ),
    );
    if (capacity == null) return loose;

    final carton = _StockTile(
      label: 'Carton',
      value: number.format(product.boxes),
      detail: '1 carton has ${number.format(capacity)} pcs',
      image: const _CartonImage(open: false),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        if (constraints.maxWidth < 240 ||
            MediaQuery.textScalerOf(context).scale(14) > 21) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [carton, const SizedBox(height: gap), loose],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: carton),
              const SizedBox(width: gap),
              Expanded(child: loose),
            ],
          ),
        );
      },
    );
  }
}

class _StockTile extends StatelessWidget {
  const _StockTile({
    required this.label,
    required this.value,
    required this.image,
    this.detail,
  });

  final String label;
  final String value;
  final Widget image;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: 32, child: ExcludeSemantics(child: image)),
          const SizedBox(height: 6),
          Text(label, style: theme.textTheme.labelMedium),
          const SizedBox(height: 2),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (detail case final helper?) ...[
            const SizedBox(height: 4),
            Text(helper, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}

class _CartonImage extends StatelessWidget {
  const _CartonImage({required this.open});

  final bool open;

  @override
  Widget build(BuildContext context) => Image.asset(
    open
        ? 'assets/illustrations/inventory_open_carton.png'
        : 'assets/illustrations/inventory_carton.png',
    width: 30,
    height: 32,
    fit: BoxFit.contain,
    cacheWidth: 96,
    semanticLabel: open ? 'Open carton' : 'Cardboard carton',
    errorBuilder: (_, _, _) => const Icon(Icons.inventory_2_outlined),
  );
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

  String _label(InventoryBalance balance) {
    if (!widget.product.isMini) return balance.label;
    return switch (balance) {
      InventoryBalance.kiosk => 'Kiosk minis',
      InventoryBalance.loose => 'Loose minis',
      InventoryBalance.boxes => balance.label,
    };
  }

  Widget _countIcon(InventoryBalance balance) => Padding(
    padding: const EdgeInsets.all(8),
    child:
        balance == InventoryBalance.boxes
            ? const _CartonImage(open: false)
            : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (balance == InventoryBalance.loose) ...[
                  const _CartonImage(open: true),
                  const SizedBox(width: 5),
                ],
                LoackerProductImage(
                  imageUrl: widget.imageUrl,
                  size: 30,
                  fit: BoxFit.contain,
                ),
              ],
            ),
  );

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
                child: TextFormField(
                  key: ValueKey(balance),
                  initialValue: widget.product.count(balance).toString(),
                  autofocus: balance == widget.balances.first,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _label(balance),
                    prefixIcon: _countIcon(balance),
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
