// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/widgets/loacker_page.dart';
import '../domain/promoter_models.dart';

class OrderCard extends StatelessWidget {
  const OrderCard({super.key, required this.sale, required this.productImages});

  final SaleHistory sale;
  final Map<String, String?> productImages;

  @override
  Widget build(BuildContext context) {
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
                      imageUrl: productImages[item.productId],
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
}
