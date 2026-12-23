import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_brand.dart';
import '../../../core/widgets/loacker_page.dart';
import '../data/inventory_counts.dart';
import '../data/inventory_sync.dart';
import '../domain/inventory.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, this.productId, this.backOffice = false});

  final String? productId;
  final bool backOffice;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  late final InventorySync _sync;
  late final StreamSubscription<void> _changes;
  late Future<InventoryState> _inventory;
  Timer? _scheduleRefresh;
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
    _scheduleRefresh = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _scheduleRefresh?.cancel();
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
    if (!inventory.canUpdate) return;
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
    title:
        widget.productId != null
            ? 'Inventory'
            : widget.backOffice
            ? 'Back office'
            : 'Kiosk',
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
                  ? !widget.backOffice || item.hasBackOfficeStock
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
              for (final entry in entries.where(
                (entry) =>
                    productId != null
                        ? entry.product.id == productId
                        : widget.backOffice ==
                            (entry.balance != InventoryBalance.kiosk),
              ))
                LoackerCard(
                  child: ListTile(
                    title: Text(
                      '${entry.product.name} Â· ${entry.balance.label}: ${entry.quantity}',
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
              if (productId == null) _stockLocationCard(inventory),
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

  Widget _lockBadge(InventorySnapshot inventory) {
    final date = inventory.schedule.nextUpdateDate;
    final label =
        inventory.schedule.frequency == 'WEEKLY'
            ? DateFormat('EEEE').format(date)
            : DateFormat('d MMM').format(date);
    return Container(
      width: 118,
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      color: Colors.white,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 1.5, color: loackerRed),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'SEAL TO ${label.toUpperCase()}',
                maxLines: 1,
                style: const TextStyle(
                  color: loackerRed,
                  fontFamily: 'sans-serif-condensed',
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                  letterSpacing: 0.35,
                  height: 1.05,
                ),
              ),
            ),
          ),
          Container(height: 1.5, color: loackerRed),
        ],
      ),
    );
  }

  Widget _stockLocationCard(InventorySnapshot inventory) => LoackerCard(
    padding: const EdgeInsets.all(8),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: Image.asset(
        widget.backOffice
            ? 'assets/illustrations/inventory_back_office.png'
            : 'assets/illustrations/inventory_kiosk_v2.png',
        width: double.infinity,
        height: 88,
        fit: BoxFit.cover,
        cacheWidth: 1080,
        semanticLabel:
            widget.backOffice
                ? 'Mall stockroom with cartons on shelves'
                : 'Mall kiosk with bins of wrapped snacks',
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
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
        (widget.backOffice || showDetail) && product.hasBackOfficeStock;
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
        clipBehavior: Clip.none,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Padding(
              padding: EdgeInsets.only(top: inventory.canUpdate ? 0 : 32),
              child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFAF6F3),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: LoackerProductImage(
                    imageUrl: imageUrl,
                    size: 44,
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        style: Theme.of(
                          context,
                        ).textTheme.titleMedium?.copyWith(
                          color: loackerInk,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (product.sku.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          product.sku,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (showDetail || !widget.backOffice) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _StockTile(
                      label: 'Kiosk stock',
                      value:
                          'Pcs: ${NumberFormat.decimalPattern('en_IN').format(product.kioskStock)}',
                      image: const Icon(
                        Icons.storefront_outlined,
                        size: 23,
                        color: loackerRed,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed:
                        !inventory.canUpdate ||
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
              const SizedBox(height: 12),
              if (showDetail) ...[
                const Text(
                  'Back office',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
              ],
              _BackOfficeStock(product: product, imageUrl: imageUrl),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: loackerRed,
                    side: const BorderSide(color: Color(0xFFEBC4C1)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed:
                      !inventory.canUpdate || backOfficeBalances.isEmpty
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
            if (!inventory.canUpdate)
              Positioned(
                left: -20,
                top: 15,
                child: Transform.rotate(
                  angle: -0.78,
                  alignment: Alignment.center,
                  child: _lockBadge(inventory),
                ),
              ),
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
      label: 'Loose pieces',
      value: '${number.format(product.looseUnits)} pcs',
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
      label: 'Cartons',
      value: number.format(product.boxes),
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
  });

  final String label;
  final String value;
  final Widget image;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF6F3),
        border: Border.all(color: const Color(0xFFF0E5DF)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ExcludeSemantics(child: image),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: const Color(0xFF645951),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              color: loackerInk,
              fontWeight: FontWeight.w700,
            ),
          ),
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
      InventoryBalance.loose => 'Pcs',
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
                  ? 'Savingâ€¦'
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
