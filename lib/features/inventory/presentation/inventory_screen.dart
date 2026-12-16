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
    InventoryBalance balance,
  ) async {
    final tokens = context.read<TokenStore>();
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
            onSave:
                (submissionId, count) => _sync.stage(
                  owner,
                  inventory,
                  InventoryCount(
                    id: submissionId,
                    locationId: inventory.locationId,
                    product: product,
                    balance: balance,
                    quantity: count,
                  ),
                ),
          ),
    );
    if (!mounted) return;
    if (saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Count saved on this phone.')),
      );
      await _refresh();
    }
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
                          _balance(
                            inventory,
                            product,
                            InventoryBalance.kiosk,
                            entries,
                            canEdit,
                          ),
                        if ((productId != null || _backOffice) &&
                            product.hasBackOfficeStock) ...[
                          if (product.unitsPerBox case final int size) ...[
                            Text('$size ${product.unit} per sealed box'),
                            _balance(
                              inventory,
                              product,
                              InventoryBalance.boxes,
                              entries,
                              canEdit,
                            ),
                          ],
                          _balance(
                            inventory,
                            product,
                            InventoryBalance.loose,
                            entries,
                            canEdit,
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
  );

  Widget _balance(
    InventorySnapshot inventory,
    InventoryProduct product,
    InventoryBalance balance,
    List<InventoryCount> entries,
    bool canEdit,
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
              canEdit &&
                      !entries.any(
                        (entry) =>
                            entry.locationId == inventory.locationId &&
                            entry.product.id == product.id &&
                            entry.balance == balance,
                      )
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
          _error = inventoryError(error);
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
