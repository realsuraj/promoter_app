import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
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
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  var _stockFilter = _StockFilter.all;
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
    _search.dispose();
    _searchFocus.dispose();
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
            ? 'Back Office Stock'
            : 'Kiosk Stock',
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
        final query = _search.text.trim().toLowerCase();
        final products = inventory.products.where((item) {
          if (productId != null) return item.id == productId;
          if (widget.backOffice && !item.hasBackOfficeStock) return false;
          if (!item.name.toLowerCase().contains(query) &&
              !item.sku.toLowerCase().contains(query)) {
            return false;
          }
          final quantity =
              widget.backOffice ? _officeTotal(item) : item.kioskStock;
          return switch (_stockFilter) {
            _StockFilter.all => true,
            _StockFilter.inStock => quantity > 0,
            _StockFilter.outOfStock => quantity == 0,
          };
        });
        final orderedProducts = [
          ...products.where((product) => product.isMini),
          ...products.where((product) => !product.isMini),
        ];
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: productId == null ? EdgeInsets.zero : loackerPagePadding,
            children: [
              if (productId == null) ...[
                _stockLocationCard(),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _searchBar(),
                ),
                const SizedBox(height: 12),
              ],
              for (final entry in entries.where(
                (entry) =>
                    productId != null
                        ? entry.product.id == productId
                        : widget.backOffice ==
                            (entry.balance != InventoryBalance.kiosk),
              ))
                Padding(
                  padding:
                      productId == null
                          ? const EdgeInsets.symmetric(horizontal: 12)
                          : EdgeInsets.zero,
                  child: LoackerCard(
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
                ),
              const SizedBox(height: 12),
              if (orderedProducts.isEmpty)
                Padding(
                  padding:
                      productId == null
                          ? const EdgeInsets.symmetric(horizontal: 12)
                          : EdgeInsets.zero,
                  child: LoackerCard(
                    child: Text(
                      productId == null
                          ? 'No products match this view.'
                          : 'This product is no longer available at your kiosk.',
                    ),
                  ),
                ),
              for (final product in orderedProducts)
                Padding(
                  padding:
                      productId == null
                          ? const EdgeInsets.symmetric(horizontal: 12)
                          : EdgeInsets.zero,
                  child: _productCard(
                    context,
                    inventory,
                    product,
                    entries,
                    state.imageUrls[product.id],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  int _officeTotal(InventoryProduct product) =>
      product.boxes * (product.unitsPerBox ?? 0) + product.looseUnits;

  Widget _searchBar() => Row(
    children: [
      Expanded(
        child: TextField(
          controller: _search,
          focusNode: _searchFocus,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Search product…',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon:
                _search.text.isEmpty
                    ? null
                    : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.close_rounded),
                    ),
            filled: true,
            fillColor: const Color(0xFFF7F7FA),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
            isDense: true,
          ),
        ),
      ),
      const SizedBox(width: 10),
      PopupMenuButton<_StockFilter>(
        tooltip: 'Filter by stock',
        initialValue: _stockFilter,
        onSelected: (filter) => setState(() => _stockFilter = filter),
        style: IconButton.styleFrom(
          backgroundColor: loackerBlush,
          foregroundColor: loackerRed,
        ),
        icon: Icon(
          _stockFilter == _StockFilter.all
              ? Icons.filter_alt_outlined
              : Icons.filter_alt_rounded,
        ),
        itemBuilder:
            (_) => const [
              PopupMenuItem(
                value: _StockFilter.all,
                child: Text('All products'),
              ),
              PopupMenuItem(
                value: _StockFilter.inStock,
                child: Text('In stock'),
              ),
              PopupMenuItem(
                value: _StockFilter.outOfStock,
                child: Text('Out of stock'),
              ),
            ],
      ),
    ],
  );

  Widget _lockBadge(InventorySnapshot inventory) {
    final date = inventory.schedule.nextUpdateDate;
    final label =
        inventory.schedule.frequency == 'WEEKLY'
            ? DateFormat('EEEE').format(date)
            : DateFormat('d MMM').format(date);
    return IgnorePointer(
      child: Container(
        width: 112,
        height: 24,
        decoration: BoxDecoration(
          color: loackerAccent,
          borderRadius: BorderRadius.circular(4),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_rounded, size: 11, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label.toUpperCase(),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 9,
                  letterSpacing: .6,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stockLocationCard() => SizedBox(
    width: double.infinity,
    child: AspectRatio(
      aspectRatio: 3.75,
      child: Image.asset(
        widget.backOffice
            ? 'assets/illustrations/inventory_back_office.png'
            : 'assets/illustrations/inventory_kiosk_v2.png',
        width: double.infinity,
        fit: BoxFit.cover,
        semanticLabel:
            widget.backOffice
                ? 'Stockroom shelves with cartons'
                : 'Kiosk display with bins of wrapped snacks',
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
    final officeBalances = {
      if (product.unitsPerBox != null) InventoryBalance.boxes,
      InventoryBalance.loose,
    }..removeAll(pending);
    final editKiosk =
        inventory.canUpdate && !pending.contains(InventoryBalance.kiosk);
    final editOffice = inventory.canUpdate && officeBalances.isNotEmpty;
    final number = NumberFormat.decimalPattern('en_IN');
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Colors.white, Color(0xFFFFF2F4)],
          begin: Alignment.topCenter,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: const Color(0xFFF1CCD2)),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x100F0004),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final imageSize =
                  (constraints.maxWidth * .24).clamp(54.0, 104.0).toDouble();
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFEDF0),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: LoackerProductImage(
                        imageUrl: imageUrl,
                        size: imageSize,
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.only(left: 9),
                        decoration: const BoxDecoration(
                          border: Border(
                            left: BorderSide(color: Color(0xFFF1CCD2)),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        product.name,
                                        maxLines: 2,
                                        softWrap: true,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.titleMedium?.copyWith(
                                          color: loackerInk,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!widget.backOffice)
                                  IconButton(
                                    tooltip: 'Edit kiosk stock',
                                    style: IconButton.styleFrom(
                                      foregroundColor: loackerRed,
                                      backgroundColor: loackerBlush,
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.all(8),
                                      minimumSize: const Size(38, 38),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      disabledBackgroundColor: const Color(
                                        0xFFF9E9EB,
                                      ),
                                    ),
                                    onPressed:
                                        editKiosk
                                            ? () => _edit(inventory, product, {
                                              InventoryBalance.kiosk,
                                            }, imageUrl: imageUrl)
                                            : null,
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 19,
                                    ),
                                  ),
                              ],
                            ),
                            if (!widget.backOffice) ...[
                              const SizedBox(height: 8),
                              _StockPill(
                                icon: Icons.storefront_outlined,
                                label: 'Stock',
                                value:
                                    'Pcs: ${number.format(product.kioskStock)}',
                              ),
                            ],
                            if (showBackOffice) ...[
                              const SizedBox(height: 9),
                              if (showDetail)
                                const Text(
                                  'Back Office',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              _BackOfficeStock(
                                product: product,
                                imageUrl: imageUrl,
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Flexible(
                                    child: _StockPill(
                                      icon: Icons.bar_chart_rounded,
                                      label: 'Total',
                                      value:
                                          '${number.format(_officeTotal(product))} pcs',
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: loackerRed,
                                      side: const BorderSide(
                                        color: Color(0xFFF1CCD2),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed:
                                        editOffice
                                            ? () => _edit(
                                              inventory,
                                              product,
                                              officeBalances,
                                              imageUrl: imageUrl,
                                            )
                                            : null,
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 15,
                                    ),
                                    label: const Text('Edit'),
                                  ),
                                ],
                              ),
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
          if (!inventory.canUpdate)
            Positioned(
              left: -25,
              top: 15,
              child: Transform.rotate(
                angle: -.58,
                child: _lockBadge(inventory),
              ),
            ),
        ],
      ),
    );
  }
}

enum _StockFilter { all, inStock, outOfStock }

class _StockPill extends StatelessWidget {
  const _StockPill({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    decoration: BoxDecoration(
      color: loackerBlush,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Wrap(
      spacing: 6,
      runSpacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(icon, color: loackerRed, size: 17),
        Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        Text(
          value,
          style: const TextStyle(
            color: loackerRed,
            fontSize: 14,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    ),
  );
}

class _BackOfficeStock extends StatelessWidget {
  const _BackOfficeStock({required this.product, this.imageUrl});

  final InventoryProduct product;
  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    final number = NumberFormat.decimalPattern('en_IN');
    final loose = _StockTile(
      label: 'Pcs',
      value: number.format(product.looseUnits),
      open: true,
      imageUrl: imageUrl,
    );
    if (product.unitsPerBox == null) return loose;
    final carton = _StockTile(
      label: 'Cartons',
      value: number.format(product.boxes),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 6.0;
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(165)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [carton, const SizedBox(height: gap), loose],
          );
        }
        return Row(
          children: [
            Expanded(child: carton),
            const SizedBox(width: gap),
            Expanded(child: loose),
          ],
        );
      },
    );
  }
}

class _StockTile extends StatelessWidget {
  const _StockTile({
    required this.label,
    required this.value,
    this.open = false,
    this.imageUrl,
  });

  final String label;
  final String value;
  final bool open;
  final String? imageUrl;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $value',
    child: Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: const Color(0xFFFFEDF0),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          ExcludeSemantics(
            child: SizedBox(width: 21, child: _CartonImage(open: open)),
          ),
          if (open && imageUrl != null) ...[
            const SizedBox(width: 4),
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: LoackerProductImage(
                  imageUrl: imageUrl,
                  size: 24,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ],
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: open ? loackerRed : loackerInk,
                fontSize: 14,
                fontWeight: FontWeight.w900,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
  );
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
