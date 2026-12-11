// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/kiosk_icon.dart';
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
  }

  Future<List<SaleHistory>> _loadSales() async {
    final tokens = context.read<TokenStore>();
    final api = context.read<ApiClient>();
    final owner = await _ownerId;
    if (owner == null) return const [];
    final storage = await _queue;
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Order History'),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _refresh,
          icon: const KioskIcon('refresh', color: Colors.white),
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _refresh,
      child: FutureBuilder<List<SaleHistory>>(
        future: _sales,
        builder: (context, snapshot) {
          if (snapshot.hasError && !snapshot.hasData) {
            return _historyList(sales: const [], local: _filteredLocal());
          }
          if (!snapshot.hasData)
            return const Center(child: CircularProgressIndicator());
          final now = DateTime.now();
          final todaySales =
              snapshot.data!
                  .where(
                    (sale) =>
                        sale.createdAt.year == now.year &&
                        sale.createdAt.month == now.month &&
                        sale.createdAt.day == now.day,
                  )
                  .toList();
          final todayLocal =
              _local.where((sale) {
                final date = sale.createdAt.toLocal();
                return date.year == now.year &&
                    date.month == now.month &&
                    date.day == now.day;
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
    final now = DateTime.now();
    return _local.where((sale) {
      if (_filter == 'Pending Sync') return sale.status == 'PENDING';
      if (_filter == 'Today') {
        final date = sale.createdAt.toLocal();
        return date.year == now.year &&
            date.month == now.month &&
            date.day == now.day;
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
      padding: const EdgeInsets.all(16),
      children: [
        _filterBar(),
        const SizedBox(height: 18),
        const Text(
          'Orders',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        const SizedBox(height: 8),
        if (entries.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                _filter == 'Pending Sync'
                    ? 'No orders waiting to sync.'
                    : 'No orders found for this view.',
              ),
            ),
          ),
        ...entries.map((entry) => entry.tile),
      ],
    );
  }

  Widget _filterBar() => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: const Color(0xFFDCEBFF),
      borderRadius: BorderRadius.circular(28),
    ),
    child: Row(
      children:
          ['Today', 'Pending Sync', 'All'].map((filter) {
            final selected = _filter == filter;
            return Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _filter = filter),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color:
                        selected ? const Color(0xFF1157B1) : Colors.transparent,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow:
                        selected
                            ? const [
                              BoxShadow(
                                color: Color(0x260870DF),
                                blurRadius: 7,
                                offset: Offset(0, 2),
                              ),
                            ]
                            : null,
                  ),
                  child: Center(
                    child: Text(
                      filter,
                      style: TextStyle(
                        color:
                            selected ? Colors.white : const Color(0xFF13243A),
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 12,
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
    final products = sale.items
        .map((item) => '${item.productName} × ${item.quantity}')
        .join('\n');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        isThreeLine: true,
        title: Text('#ORD-$id'),
        subtitle: Text(
          '$products\n${DateFormat('dd MMM yyyy, hh:mm a').format(sale.createdAt.toLocal())}',
        ),
        trailing: Text(
          currency.format(sale.totalAmount),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _localTile(QueuedSale sale) {
    final currency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final id =
        sale.idempotencyKey
            .substring(
              0,
              sale.idempotencyKey.length > 8 ? 8 : sale.idempotencyKey.length,
            )
            .toUpperCase();
    final products = sale.items
        .map(
          (item) => '${item['productName'] ?? 'Product'} × ${item['quantity']}',
        )
        .join('\n');
    final total = sale.items.fold<double>(0, (sum, item) {
      final quantity = (item['quantity'] as num?)?.toDouble() ?? 0;
      final unitPrice = (item['unitPrice'] as num?)?.toDouble() ?? 0;
      return sum + quantity * unitPrice;
    });
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        isThreeLine: true,
        title: Text('#ORD-$id'),
        subtitle: Text(
          '$products\n${DateFormat('dd MMM yyyy, hh:mm a').format(sale.createdAt.toLocal())}',
        ),
        trailing: Text(
          currency.format(total),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
