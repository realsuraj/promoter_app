// ignore_for_file: deprecated_member_use

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../../core/utils/csv_codec.dart';
import '../../../core/widgets/loacker_page.dart';
import '../data/offline_sales_queue.dart';
import '../domain/promoter_models.dart';

class SalesHistoryScreen extends StatefulWidget {
  const SalesHistoryScreen({super.key});
  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  late Future<List<SaleHistory>> _sales;
  late final Future<OfflineSalesQueue> _queue;
  late final Future<String?> _ownerId;
  List<QueuedSale> _local = const [];
  String _filter = 'Today';
  DateTime _selectedDate = DateUtils.dateOnly(DateTime.now());
  Map<String, String?> _productImages = {};

  @override
  void initState() {
    super.initState();
    _queue = OfflineSalesQueue.open();
    _ownerId = context.read<TokenStore>().userId();
    _sales = _loadSales();
    _loadLocal();
  }

  Future<void> _loadLocal() async {
    try {
      final owner = await _ownerId;
      if (owner == null) return;
      final items = await (await _queue).recent(owner);
      if (mounted)
        setState(
          () =>
              _local = items
                  .where((sale) => sale.status != 'SYNCED')
                  .toList(growable: false),
        );
    } catch (_) {}
  }

  Future<void> _refresh() async {
    setState(() {
      _sales = _loadSales();
    });
    await _loadLocal();
    await _sales;
  }

  Future<List<SaleHistory>> _loadSales() async {
    final tokens = context.read<TokenStore>();
    final api = context.read<ApiClient>();
    final owner = await _ownerId;
    if (owner == null) return const [];
    final storage = await _queue;
    _productImages = {
      for (final product in await storage.products(owner))
        product['product_id'].toString(): product['image_url']?.toString(),
    };
    if (!await tokens.isOfflineSession() && !await tokens.isBackendDisabled()) {
      try {
        final remote = await api.getSalesHistory();
        await storage.saveServerSales(
          owner,
          remote
              .map(
                (sale) => <String, Object?>{
                  'transactionId': sale.transactionId,
                  'createdAt': sale.createdAt.toUtc().toIso8601String(),
                  'status': sale.status,
                  'items': sale.items
                      .map(
                        (item) => <String, Object>{
                          'productId': item.productId ?? '',
                          'productName': item.productName,
                          'sku': item.sku,
                          'quantity': item.quantity,
                          'unitPrice': item.unitPrice,
                          'totalAmount': item.totalAmount,
                          'children': item.children,
                        },
                      )
                      .toList(growable: false),
                },
              )
              .toList(growable: false),
        );
      } catch (_) {}
    }
    final rows = await storage.recent(owner, limit: 10000);
    return rows
        .where((sale) => sale.status == 'SYNCED')
        .map(_historyFromLocal)
        .toList(growable: false);
  }

  SaleHistory _historyFromLocal(QueuedSale sale) {
    final items = sale.items
        .map((item) {
          final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
          final price = (item['unitPrice'] as num?)?.toDouble() ?? 0;
          return SaleHistoryItem(
            productId: item['productId']?.toString(),
            productName: item['productName']?.toString() ?? 'Product',
            sku: item['sku']?.toString() ?? '',
            quantity: quantity,
            unitPrice: price,
            totalAmount: quantity * price,
            children:
                (item['children'] as List? ?? const [])
                    .map((child) => Map<String, Object>.from(child as Map))
                    .toList(),
          );
        })
        .toList(growable: false);
    return SaleHistory(
      transactionId: sale.serverTransactionId ?? sale.idempotencyKey,
      createdAt: sale.createdAt.toLocal(),
      totalAmount: items.fold<double>(0, (sum, item) => sum + item.totalAmount),
      status: sale.status,
      items: items,
    );
  }

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Order History',
    child: RefreshIndicator(
      onRefresh: _refresh,
      child: FutureBuilder<List<SaleHistory>>(
        future: _sales,
        builder: (context, snapshot) {
          if (snapshot.hasError && !snapshot.hasData) {
            return _historyList(sales: const [], local: _filteredLocal());
          }
          if (!snapshot.hasData)
            return const Center(child: CircularProgressIndicator());
          final todaySales =
              snapshot.data!
                  .where(
                    (sale) => DateUtils.isSameDay(
                      sale.createdAt.toLocal(),
                      _selectedDate,
                    ),
                  )
                  .toList();
          final todayLocal =
              _local.where((sale) {
                final date = sale.createdAt.toLocal();
                return DateUtils.isSameDay(date, _selectedDate);
              }).toList();
          final sales =
              _filter == 'Today'
                  ? todaySales
                  : _filter == 'Pending Sync'
                  ? <SaleHistory>[]
                  : snapshot.data!;
          final local =
              _filter == 'Today'
                  ? todayLocal
                  : _filter == 'Pending Sync'
                  ? _local.where((sale) => sale.status == 'PENDING').toList()
                  : _local;
          return _historyList(sales: sales, local: local);
        },
      ),
    ),
  );

  List<QueuedSale> _filteredLocal() {
    return _local.where((sale) {
      if (_filter == 'Pending Sync') return sale.status == 'PENDING';
      if (_filter == 'Today') {
        final date = sale.createdAt.toLocal();
        return DateUtils.isSameDay(date, _selectedDate);
      }
      return true;
    }).toList();
  }

  Widget _historyList({
    required List<SaleHistory> sales,
    required List<QueuedSale> local,
  }) {
    final entries = <({DateTime date, Widget tile})>[
      ...sales.map((sale) => (date: sale.createdAt, tile: _saleTile(sale))),
      ...local.map(
        (sale) => (date: sale.createdAt.toLocal(), tile: _localTile(sale)),
      ),
    ]..sort((a, b) => b.date.compareTo(a.date));
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: loackerPagePadding,
      children: [
        _filterBar(),
        const SizedBox(height: 22),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Expanded(
              child: Text(
                'Orders',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 21),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: _pickDate,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: loackerPageInk,
                    side: const BorderSide(color: Color(0xFFE0DADA)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 19),
                      const SizedBox(width: 8),
                      Text(_dateLabel, style: const TextStyle(fontSize: 12)),
                      const SizedBox(width: 8),
                      const Icon(Icons.keyboard_arrow_down, size: 20),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Export orders as CSV',
                  onPressed:
                      entries.isEmpty
                          ? null
                          : () => _exportOrders(sales, local),
                  icon: const Icon(Icons.download_outlined),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (entries.isEmpty)
          LoackerCard(
            child: Text(
              _filter == 'Pending Sync'
                  ? 'No orders waiting to sync.'
                  : 'No orders found for this view.',
            ),
          ),
        ...entries.map((entry) => entry.tile),
      ],
    );
  }

  String get _dateLabel {
    if (_filter != 'Today') return 'All dates';
    final date = DateFormat('dd MMM').format(_selectedDate);
    return DateUtils.isSameDay(_selectedDate, DateTime.now())
        ? 'Today, $date'
        : DateFormat('dd MMM yyyy').format(_selectedDate);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (selected != null && mounted) {
      setState(() {
        _selectedDate = selected;
        _filter = 'Today';
      });
    }
  }

  Future<void> _exportOrders(
    List<SaleHistory> sales,
    List<QueuedSale> local,
  ) async {
    final orders = [...sales, ...local.map(_historyFromLocal)]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final rows = <List<Object?>>[
      ['order_id', 'date', 'status', 'total_amount', 'items'],
      ...orders.map(
        (sale) => [
          sale.transactionId,
          sale.createdAt.toLocal().toIso8601String(),
          sale.status,
          sale.totalAmount.toStringAsFixed(2),
          sale.items
              .map((item) => '${item.productName} x ${item.quantity}')
              .join('; '),
        ],
      ),
    ];
    final name = 'orders-${DateFormat('yyyyMMdd').format(DateTime.now())}.csv';
    try {
      final saved = await FilePicker.saveFile(
        fileName: name,
        bytes: Uint8List.fromList(utf8.encode('${CsvCodec.encode(rows)}\r\n')),
        mimeType: 'text/csv',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved == null ? 'Export cancelled.' : 'Orders exported.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not export orders.')));
    }
  }

  Widget _filterBar() => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: const Color(0xFFEDF2FF),
      borderRadius: BorderRadius.circular(28),
    ),
    child: Row(
      children:
          ['Today', 'Pending Sync', 'All'].map((filter) {
            final selected = _filter == filter;
            return Expanded(
              child: Semantics(
                selected: selected,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap:
                      () => setState(() {
                        _filter = filter;
                        if (filter == 'Today')
                          _selectedDate = DateUtils.dateOnly(DateTime.now());
                      }),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: selected ? loackerAccent : Colors.transparent,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow:
                          selected
                              ? const [
                                BoxShadow(
                                  color: Color(0x22B0000C),
                                  blurRadius: 7,
                                  offset: Offset(0, 2),
                                ),
                              ]
                              : null,
                    ),
                    child: Center(
                      child: Text(
                        filter == 'Today' &&
                                !DateUtils.isSameDay(
                                  _selectedDate,
                                  DateTime.now(),
                                )
                            ? DateFormat('dd MMM').format(_selectedDate)
                            : filter,
                        style: TextStyle(
                          color:
                              selected ? Colors.white : const Color(0xFF13243A),
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
    ),
  );

  Widget _saleTile(SaleHistory sale) {
    final currency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final id =
        sale.transactionId
            .substring(
              0,
              sale.transactionId.length > 8 ? 8 : sale.transactionId.length,
            )
            .toUpperCase();
    final synced = sale.status == 'SYNCED';
    final pending = sale.status == 'PENDING';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LoackerCard(
        padding: const EdgeInsets.fromLTRB(13, 10, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '#ORD-$id',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 125),
                  child: LoackerBadge(
                    label: currency.format(sale.totalAmount),
                    fontSize: 16,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            ...sale.items.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    LoackerProductImage(
                      imageUrl: _productImages[item.productId],
                      size: 66,
                    ),
                    const SizedBox(width: 15),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.productName} × ${item.quantity}',
                            style: const TextStyle(fontSize: 15, height: 1.25),
                          ),
                          for (final child in item.children)
                            Padding(
                              padding: const EdgeInsets.only(top: 4, left: 2),
                              child: Text(
                                '• ${child['productName'] ?? 'Child'} × ${child['quantity'] ?? 0}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  height: 1.2,
                                  color: Colors.blueGrey,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 10, color: Color(0xFFF0EDEE)),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 18),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          DateFormat(
                            'dd MMM yyyy, hh:mm a',
                          ).format(sale.createdAt.toLocal()),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  LoackerBadge(
                    label:
                        synced
                            ? 'Synced'
                            : pending
                            ? 'Pending Sync'
                            : sale.status.replaceAll('_', ' '),
                    icon:
                        synced
                            ? Icons.check
                            : pending
                            ? Icons.schedule
                            : Icons.error_outline,
                    color:
                        synced
                            ? const Color(0xFF076900)
                            : pending
                            ? const Color(0xFF916000)
                            : const Color(0xFFB0000A),
                    background:
                        synced
                            ? const Color(0xFFE1FFD7)
                            : pending
                            ? const Color(0xFFFFF2CF)
                            : loackerBlush,
                    fontSize: 12,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _localTile(QueuedSale sale) => _saleTile(_historyFromLocal(sale));
}
