// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/security/token_store.dart';
import '../../../core/utils/csv_codec.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../../core/widgets/shimmer_loading.dart';
import '../data/sales_orders.dart';
import '../domain/promoter_models.dart';
import 'order_card.dart';

class SalesHistoryScreen extends StatefulWidget {
  const SalesHistoryScreen({super.key});
  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

enum _OrderFilter {
  date('Today'),
  pending('Pending Sync'),
  all('All');

  const _OrderFilter(this.label);

  final String label;
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  late final SalesOrders _orders;
  late final Future<String?> _ownerId;
  late final Stream<SalesOrdersSnapshot> _sales;
  _OrderFilter _filter = _OrderFilter.date;
  DateTime? _pickedDate;

  DateTime get _selectedDate => _pickedDate ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _orders = context.read<SalesOrders>();
    _ownerId = context.read<TokenStore>().userId();
    _sales = _orders.watch(_ownerId);
    unawaited(_refresh());
  }

  Future<void> _refresh() => _orders.refresh(_ownerId);

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Order History',
    child: RefreshIndicator(
      onRefresh: _refresh,
      child: StreamBuilder<SalesOrdersSnapshot>(
        stream: _sales,
        builder: (context, snapshot) {
          final date = _selectedDate;
          final sales = snapshot.data?.orders ?? const <SaleHistory>[];
          final filtered = switch (_filter) {
            _OrderFilter.date => sales
                .where((sale) => DateUtils.isSameDay(sale.createdAt, date))
                .toList(growable: false),
            _OrderFilter.pending => sales
                .where((sale) => sale.status == 'PENDING')
                .toList(growable: false),
            _OrderFilter.all => sales,
          };
          return _historyList(
            orders: filtered,
            productImages: snapshot.data?.productImages ?? const {},
            loading: !snapshot.hasData && !snapshot.hasError,
            hasError: snapshot.hasError,
          );
        },
      ),
    ),
  );

  Widget _historyList({
    required List<SaleHistory> orders,
    required Map<String, String?> productImages,
    required bool loading,
    required bool hasError,
  }) {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: loackerPagePadding,
      itemCount: orders.length + 1,
      itemBuilder: (context, index) {
        if (index > 0) {
          final sale = orders[index - 1];
          return OrderCard(
            key: ValueKey(sale.transactionId),
            sale: sale,
            productImages: productImages,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _filterBar(),
            const SizedBox(height: 22),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 8,
              children: [
                const Text(
                  'Orders',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 21),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: OutlinedButton(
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
                            Flexible(
                              child: Text(
                                _dateLabel,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.keyboard_arrow_down, size: 20),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Export orders as CSV',
                      onPressed:
                          orders.isEmpty ? null : () => _exportOrders(orders),
                      icon: const Icon(Icons.download_outlined),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (loading)
              const ShimmerCardRows(label: 'Loading order history', count: 4)
            else if (hasError)
              const LoackerCard(child: Text('Could not load saved orders.'))
            else if (orders.isEmpty)
              LoackerCard(
                child: Text(
                  _filter == _OrderFilter.pending
                      ? 'No orders waiting to sync.'
                      : 'No orders found for this view.',
                ),
              ),
          ],
        );
      },
    );
  }

  String get _dateLabel {
    if (_filter != _OrderFilter.date) return 'All dates';
    final date = _selectedDate;
    return DateUtils.isSameDay(date, DateTime.now())
        ? 'Today, ${DateFormat('dd MMM').format(date)}'
        : DateFormat('dd MMM yyyy').format(date);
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
        _pickedDate = DateUtils.isSameDay(selected, now) ? null : selected;
        _filter = _OrderFilter.date;
      });
    }
  }

  Future<void> _exportOrders(List<SaleHistory> orders) async {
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
          _OrderFilter.values.map((filter) {
            final selected = _filter == filter;
            return Expanded(
              child: Semantics(
                selected: selected,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => setState(() => _filter = filter),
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
                        filter == _OrderFilter.date && _pickedDate != null
                            ? DateFormat('dd MMM').format(_selectedDate)
                            : filter.label,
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
}
