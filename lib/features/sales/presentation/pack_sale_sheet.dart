import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../core/widgets/loacker_page.dart';
import '../domain/models.dart';
import '../domain/pack_sale.dart';

String _packStockLabel(int available) => switch (available) {
  <= 0 => 'Out of stock',
  1 => '1 pack available',
  _ => '$available packs available',
};

class PackSaleSheet extends StatefulWidget {
  const PackSaleSheet({
    super.key,
    required this.products,
    required this.initialItems,
    required this.onChanged,
    required this.onSave,
  });
  final List<Product> products;
  final List<Map<String, Object>> initialItems;
  final ValueChanged<List<Map<String, Object>>> onChanged;
  final Future<void> Function(List<Map<String, Object>>) onSave;

  @override
  State<PackSaleSheet> createState() => _PackSaleSheetState();
}

class _PackSaleSheetState extends State<PackSaleSheet> {
  late final Map<String, Map<String, Object>> _items = {
    for (final item in widget.initialItems)
      item['productId']! as String: Map.of(item),
  };
  bool _saving = false;
  String? _error;

  Future<void> _edit(Product parent) async {
    final children =
        widget.products
            .where(
              (product) =>
                  product.isChild && product.parentIds.contains(parent.id),
            )
            .toList();
    final reserved = PackSale.inventoryQuantities(
      _items.values.where((item) => item['productId'] != parent.id),
    );
    final result = await showModalBottomSheet<Map<String, Object>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder:
          (_) => _PackContentsSheet(
            parent: parent,
            children: children,
            initial: _items[parent.id],
            reserved: reserved,
          ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (result['quantity'] == 0) {
        _items.remove(parent.id);
      } else {
        _items[parent.id] = result;
      }
      _error = null;
    });
    widget.onChanged(_items.values.toList());
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final items = _items.values.toList();
      PackSale.validate(items, widget.products);
      await widget.onSave(items);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted)
        setState(
          () => _error = error.toString().replaceFirst('Bad state: ', ''),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final parents =
        widget.products.where((product) => !product.isChild).toList();
    final total = _items.values.fold<double>(
      0,
      (sum, item) =>
          sum +
          (item['unitPrice']! as num).toDouble() * (item['quantity']! as int),
    );
    final money = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '\u20b9',
      decimalDigits: 2,
    );
    return PopScope(
      canPop: !_saving,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .82,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Record a sale',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed:
                          _saving ? null : () => Navigator.of(context).pop(),
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const Text(
                  'Choose a pack, then its products.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView.separated(
                    itemCount: parents.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final parent = parents[index];
                      final item = _items[parent.id];
                      final stock = _packStockLabel(parent.availableQuantity);
                      final quantity =
                          item == null ? stock : '1 pack selected | $stock';
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: _ProductIdentity(
                                product: parent,
                                subtitle:
                                    '${money.format(parent.price)} | ${parent.totalQuantity} pieces/pack\n$quantity',
                                warning: parent.availableQuantity <= 0,
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _saving ? null : () => _edit(parent),
                              child: Text(item == null ? 'Add' : 'Edit'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: loackerAccent,
                        fontSize: 13,
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Text(
                  'Total: ${money.format(total)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _saving || _items.isEmpty ? null : _save,
                  child: Text(
                    _saving
                        ? 'Saving...'
                        : _items.length > 1
                        ? 'Save ${_items.length} sales'
                        : 'Save sale',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PackContentsSheet extends StatefulWidget {
  const _PackContentsSheet({
    required this.parent,
    required this.children,
    required this.reserved,
    this.initial,
  });
  final Product parent;
  final List<Product> children;
  final Map<String, int> reserved;
  final Map<String, Object>? initial;
  @override
  State<_PackContentsSheet> createState() => _PackContentsSheetState();
}

class _PackContentsSheetState extends State<_PackContentsSheet> {
  late final Map<String, int> _quantities = {
    for (final raw in widget.initial?['children'] as List? ?? const [])
      (raw as Map)['productId'] as String: raw['quantity'] as int,
  };
  String? _error;
  int get _selected =>
      _quantities.values.fold(0, (sum, quantity) => sum + quantity);
  int get _required => widget.parent.totalQuantity;

  int _availableStock(Product child) =>
      child.availableQuantity - (widget.reserved[child.id] ?? 0);

  Future<void> _unavailable(Product product, VoidCallback clear) async {
    final reset = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            icon: const Icon(Icons.inventory_2_outlined, color: loackerAccent),
            title: const Text('Quantity not available'),
            content: Text(
              '${product.name} has insufficient inventory. Clear its selection or close this popup.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Close'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Clear'),
              ),
            ],
          ),
    );
    if (mounted && reset == true) setState(clear);
  }

  bool _setChild(Product child, int quantity, {required bool repeating}) {
    final available = _availableStock(child);
    if (quantity > 0 && quantity > available) {
      if (!repeating) _unavailable(child, () => _quantities.remove(child.id));
      return false;
    }
    if (quantity > (_quantities[child.id] ?? 0) &&
        _selected - (_quantities[child.id] ?? 0) + quantity > _required) {
      if (!repeating)
        setState(() => _error = 'Choose up to $_required pieces.');
      return false;
    }
    setState(() {
      _quantities[child.id] = quantity;
      _error = null;
    });
    return true;
  }

  void _confirm() {
    if (widget.parent.availableQuantity < 1) {
      _unavailable(widget.parent, _quantities.clear);
      return;
    }
    if (widget.children.isNotEmpty && _selected != _required) {
      setState(() => _error = 'Choose exactly $_required pieces.');
      return;
    }
    final contents = <Map<String, Object>>[
      for (final child in widget.children)
        if ((_quantities[child.id] ?? 0) > 0)
          {
            'productId': child.id,
            'productName': child.name,
            'sku': child.sku,
            'quantity': _quantities[child.id]!,
          },
    ];
    Navigator.of(context).pop(<String, Object>{
      'productId': widget.parent.id,
      'productName': widget.parent.name,
      'sku': widget.parent.sku,
      'quantity': 1,
      'unitPrice': widget.parent.price,
      'localOnly': widget.parent.localOnly,
      'children': contents,
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 12,
      ),
      child: SizedBox(
        height: (MediaQuery.sizeOf(context).height * .82 -
                MediaQuery.viewInsetsOf(context).bottom)
            .clamp(180, double.infinity),
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Packs',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const Text('1'),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        tooltip: 'Close',
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (widget.children.isNotEmpty)
                    Text(
                      'Selected $_selected / $_required pieces',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
            if (widget.children.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('No child products in this pack.'),
                ),
              ),
            SliverList.separated(
              itemCount: widget.children.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final child = widget.children[index];
                final available = _availableStock(child);
                final outOfStock = available <= 0;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: _ProductIdentity(
                          product: child,
                          subtitle:
                              outOfStock
                                  ? 'Out of stock'
                                  : '$available available',
                          warning: outOfStock,
                        ),
                      ),
                      const SizedBox(width: 4),
                      _QuantityStepper(
                        key: ValueKey(child.id),
                        value: _quantities[child.id] ?? 0,
                        onChanged:
                            (quantity, {required repeating}) => _setChild(
                              child,
                              quantity,
                              repeating: repeating,
                            ),
                      ),
                    ],
                  ),
                );
              },
            ),
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(),
                  _ProductIdentity(
                    product: widget.parent,
                    subtitle: _packStockLabel(widget.parent.availableQuantity),
                    warning: widget.parent.availableQuantity <= 0,
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          color: loackerAccent,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    'Pack total: ${NumberFormat.currency(locale: 'en_IN', symbol: '\u20b9', decimalDigits: 2).format(widget.parent.price)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (widget.initial != null) ...[
                        OutlinedButton(
                          onPressed:
                              () => Navigator.pop(context, <String, Object>{
                                'quantity': 0,
                              }),
                          child: const Text('Remove'),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton(
                          onPressed: _confirm,
                          child: Text(
                            widget.initial == null ? 'Add pack' : 'Update pack',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ProductIdentity extends StatelessWidget {
  const _ProductIdentity({
    required this.product,
    this.subtitle,
    this.warning = false,
  });
  final Product product;
  final String? subtitle;
  final bool warning;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      LoackerProductImage(
        imageUrl: product.imageUrl,
        size: 40,
        fit: BoxFit.contain,
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: product.name,
              child: Text(
                product.name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 3),
              Text(
                subtitle!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: warning ? loackerAccent : Colors.grey.shade700,
                  fontWeight: warning ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}

class _QuantityStepper extends StatefulWidget {
  const _QuantityStepper({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final int value;
  final bool Function(int value, {required bool repeating}) onChanged;
  @override
  State<_QuantityStepper> createState() => _QuantityStepperState();
}

class _QuantityStepperState extends State<_QuantityStepper> {
  static const _quantityFontSize = 16.0;
  late int _value = widget.value;
  late final _controller = TextEditingController(text: '$_value');
  late final _focus = FocusNode()..addListener(_finishEditing);
  Timer? _repeat;

  @override
  void didUpdateWidget(covariant _QuantityStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_value != widget.value) {
      _value = widget.value;
      _showValue();
    }
  }

  void _finishEditing() {
    if (!_focus.hasFocus) _showValue();
  }

  void _showValue() {
    final text = '$_value';
    if (_controller.text == text) return;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  bool _change(int value, {bool repeating = false}) {
    if (value < 0 || value > 1000000) return false;
    if (value == _value) return true;
    if (!widget.onChanged(value, repeating: repeating)) return false;
    _value = value;
    return true;
  }

  void _step(int delta) {
    _change(_value + delta);
    _showValue();
  }

  void _startRepeating(int delta) {
    _stopRepeating();
    var steps = 0;

    void tick() {
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      if (!_change(_value + delta, repeating: true)) return;
      _showValue();
      steps++;
      _repeat = Timer(Duration(milliseconds: steps < 7 ? 95 : 45), tick);
    }

    tick();
  }

  void _stopRepeating() {
    _repeat?.cancel();
    _repeat = null;
  }

  Widget _stepButton(int delta, IconData icon, String tooltip) => Tooltip(
    message: tooltip,
    triggerMode: TooltipTriggerMode.manual,
    child: GestureDetector(
      excludeFromSemantics: true,
      onLongPressStart: (_) => _startRepeating(delta),
      onLongPressEnd: (_) => _stopRepeating(),
      onLongPressCancel: _stopRepeating,
      child: IconButton(
        onPressed: () => _step(delta),
        constraints: const BoxConstraints.tightFor(width: 34, height: 40),
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 20),
      ),
    ),
  );

  void _enterQuantity(String text) {
    final quantity = int.tryParse(text) ?? 0;
    if (!_change(quantity)) _showValue();
  }

  @override
  void dispose() {
    _stopRepeating();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _stepButton(-1, Icons.remove, 'Decrease quantity'),
      SizedBox(
        width: (MediaQuery.textScalerOf(context).scale(_quantityFontSize) * 2 +
                  30)
              .clamp(62.0, 132.0),
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          selectAllOnFocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(7),
          ],
          textAlign: TextAlign.center,
          textAlignVertical: TextAlignVertical.center,
          style: const TextStyle(
            color: loackerPageInk,
            fontSize: _quantityFontSize,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: const InputDecoration(
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          ),
          onChanged: _enterQuantity,
        ),
      ),
      _stepButton(1, Icons.add, 'Increase quantity'),
    ],
  );
}
