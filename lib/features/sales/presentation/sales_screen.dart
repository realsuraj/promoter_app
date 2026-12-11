import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/token_store.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/kiosk_icon.dart';
import '../../attendance/data/attendance_tracking_service.dart';
import '../data/offline_sales_queue.dart';
import '../data/return_export_service.dart';
import 'export_period_dialog.dart';
import '../../authentication/presentation/bloc/auth_cubit.dart';
import '../domain/models.dart';
import '../domain/promoter_models.dart';
import 'products_revision.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> with WidgetsBindingObserver {
  late final ApiClient _api;
  late final TokenStore _tokens;
  late final StreamSubscription<int> _productsRevisionSubscription;
  late Future<SalesSummary> _summary;
  late Future<List<SaleHistory>> _recentSales;
  late Future<List<Product>> _products;
  late Future<PromoterProfile> _profile;
  late final Future<OfflineSalesQueue> _offlineQueue;
  late final Future<String?> _ownerId;
  late final StreamSubscription<List<ConnectivityResult>>
  _connectivitySubscription;
  List<QueuedSale> _queuedSales = const [];
  bool _hasNetwork = true;
  bool _syncing = false;
  bool _isOfflineMode = false;
  DateTime? _punchedInAt;
  DateTime? _punchedShiftEnd;
  Timer? _punchClock;
  bool _punchBusy = false;
  final Map<String, int> _cartQuantities = <String, int>{};

  @override
  void initState() {
    super.initState();
    _api = context.read<ApiClient>();
    _tokens = context.read<TokenStore>();
    unawaited(_loadPunchState());
    _punchClock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _productsRevisionSubscription = context
        .read<ProductsRevisionCubit>()
        .stream
        .listen((_) => _onProductsRevision());
    _offlineQueue = OfflineSalesQueue.open();
    _ownerId = _tokens.userId();
    WidgetsBinding.instance.addObserver(this);
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
      _onConnectivityChanged,
    );
    _products = _loadLocalProducts();
    _recentSales = Future.value(const <SaleHistory>[]);
    _summary = _loadLocalSummary();
    _profile = _loadLocalProfile();
    unawaited(_initializeScreen());
    unawaited(_checkConnectivity());
    unawaited(_loadQueuedSales());
  }

  Widget _attendancePunchCard() {
    final punchedIn = _isPunchedIn;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (punchedIn) ...[
              Row(
                children: [
                  const Icon(Icons.timer_outlined, color: Color(0xFF1157B1)),
                  const SizedBox(width: 8),
                  const Text('Time on shift'),
                  const Spacer(),
                  Text(
                    _elapsedPunchTime,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _punchBusy || punchedIn ? null : _punchIn,
                    icon: const Icon(Icons.login),
                    label: Text(
                      _punchBusy && !punchedIn ? 'Please wait…' : 'Punch in',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _punchBusy || !punchedIn ? null : _punchOut,
                    icon: const Icon(Icons.logout),
                    label: Text(
                      _punchBusy && punchedIn ? 'Please wait…' : 'Punch out',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _onProductsRevision() {
    if (mounted) setState(() => _products = _loadLocalProducts());
  }

  Future<void> _initializeScreen() async {
    final offline = await _tokens.isOfflineSession();
    final backendDisabled = await _tokens.isBackendDisabled();
    if (!mounted) return;
    setState(() {
      _isOfflineMode = offline || backendDisabled;
      _recentSales = _loadRecentSales();
      _refreshDashboard();
    });
    unawaited(_refreshProductsFromServer());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Foregrounding the app must not start background server traffic.
  }

  @override
  void dispose() {
    _punchClock?.cancel();
    unawaited(_productsRevisionSubscription.cancel());
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivitySubscription.cancel());
    super.dispose();
  }

  Future<void> _loadPunchState() async {
    final punchedInAt = await _tokens.punchedInAt();
    final shiftEnd = await _tokens.punchedInShiftEnd();
    if (!mounted) return;
    setState(() {
      _punchedInAt = punchedInAt;
      _punchedShiftEnd = shiftEnd;
    });
  }

  bool get _isPunchedIn {
    final start = _punchedInAt;
    final end = _punchedShiftEnd;
    final now = DateTime.now().toUtc();
    return start != null &&
        end != null &&
        start.isBefore(now) &&
        now.isBefore(end);
  }

  String get _elapsedPunchTime {
    final startedAt = _punchedInAt;
    if (startedAt == null) return '00:00:00';
    final elapsed = DateTime.now().toUtc().difference(startedAt);
    final hours = elapsed.inHours.toString().padLeft(2, '0');
    final minutes = (elapsed.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  Future<void> _punchIn() async {
    if (_punchBusy || _isPunchedIn) return;
    setState(() => _punchBusy = true);
    try {
      await context.read<AttendanceTrackingService>().punchIn();
      await _loadPunchState();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _punchBusy = false);
    }
  }

  Future<void> _punchOut() async {
    if (_punchBusy || !_isPunchedIn) return;
    setState(() => _punchBusy = true);
    try {
      await context.read<AttendanceTrackingService>().punchOut();
      if (mounted) {
        setState(() {
          _punchedInAt = null;
          _punchedShiftEnd = null;
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not punch out: $error')));
      }
    } finally {
      if (mounted) setState(() => _punchBusy = false);
    }
  }

  Future<void> _checkConnectivity() async {
    try {
      _onConnectivityChanged(await Connectivity().checkConnectivity());
    } catch (_) {
      _onConnectivityChanged(const [ConnectivityResult.none]);
    }
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final connected = results.any(
      (result) => result != ConnectivityResult.none,
    );
    if (mounted && connected != _hasNetwork) {
      setState(() => _hasNetwork = connected);
    }
    // Network recovery only updates the connection indicator.
  }

  Future<void> _loadQueuedSales() async {
    try {
      final queue = await _offlineQueue;
      final ownerId = await _ownerId;
      final sales =
          ownerId == null ? <QueuedSale>[] : await queue.recent(ownerId);
      if (mounted) setState(() => _queuedSales = sales);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Local sales storage could not be opened. Sales cannot be saved offline.',
            ),
          ),
        );
      }
    }
  }

  Future<List<SaleHistory>> _loadRecentSales() async {
    final ownerId = await _ownerId;
    if (ownerId == null) return const <SaleHistory>[];
    final queue = await _offlineQueue;
    final offlineMode =
        await _tokens.isOfflineSession() || await _tokens.isBackendDisabled();
    if (!offlineMode) {
      try {
        final remote = await _api.getSalesHistory();
        await queue.saveServerSales(
          ownerId,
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
    final local = await queue.recent(ownerId);
    return local.map(_saleHistoryFromLocal).toList(growable: false);
  }

  Future<SalesSummary> _loadLocalSummary() async {
    await _recentSales;
    final ownerId = await _ownerId;
    if (ownerId == null)
      return const SalesSummary(todayRevenue: 0, unitsSold: 0);
    final queue = await _offlineQueue;
    return queue.todaySummary(ownerId);
  }

  SaleHistory _saleHistoryFromLocal(QueuedSale sale) {
    final items = sale.items
        .map((item) {
          final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
          final price = (item['unitPrice'] as num?)?.toDouble() ?? 0;
          return SaleHistoryItem(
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

  Future<void> _syncQueuedSales() async {
    if (_syncing || !_hasNetwork || !mounted) {
      return;
    }
    if (await _tokens.isBackendDisabled()) return;
    _syncing = true;
    try {
      final queue = await _offlineQueue;
      final ownerId = await _ownerId;
      if (ownerId == null) return;
      final authenticatedOwner = await _tokens.authenticatedUserId();
      if (authenticatedOwner != ownerId) return;
      for (final sale in await queue.pending(ownerId)) {
        try {
          final serverTransactionId = await _api.recordSaleItems(
            items: _serverItems(sale.items),
            idempotencyKey: sale.idempotencyKey,
          );
          await queue.saveServerTransactionId(
            sale.idempotencyKey,
            serverTransactionId,
          );
          await queue.markSynced(sale.idempotencyKey);
        } on DioException catch (error) {
          await _recordSyncFailure(queue, sale.idempotencyKey, error);
        } catch (error) {
          await queue.recordFailure(sale.idempotencyKey, error.toString());
        }
      }
      await _loadQueuedSales();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Saved sales remain on this device. Sync could not run: $error',
            ),
          ),
        );
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncNow() async {
    if (!_hasNetwork) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No network connection. Sales stay saved locally.'),
        ),
      );
      return;
    }
    await _syncQueuedSales();
    if (!mounted) return;
    final pending =
        _queuedSales
            .where((sale) => sale.status == 'PENDING' && sale.syncEligible)
            .length;
    final selectedOwner = await _ownerId;
    final signedInOwner = await _tokens.authenticatedUserId();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pending == 0
              ? (_queuedSales.any((sale) => !sale.syncEligible)
                  ? 'Local-only sales are saved on this device. Export the CSV to share them.'
                  : 'All saved sales are synchronized.')
              : selectedOwner != signedInOwner
              ? '$pending sale(s) remain local. Sign in as the selected promoter to sync them, or export the CSV.'
              : '$pending sale(s) remain saved on this device. Check the service or connection, or export the CSV.',
        ),
      ),
    );
  }

  Future<void> _exportLocalSales({bool share = false}) async {
    try {
      final period = await showExportPeriodDialog(context);
      if (period == null) return;
      final ownerId = await _ownerId;
      if (ownerId == null) {
        throw StateError('No local sales account is selected.');
      }
      if (share) {
        await ReturnExportService.share(ownerId, period);
      } else {
        final saved = await ReturnExportService.download(ownerId, period);
        if (saved && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Export saved to the selected location.'),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not export sales: $error')),
        );
      }
    }
  }

  List<Map<String, Object>> _serverItems(List<Map<String, Object>> items) =>
      items
          .map(
            (item) => <String, Object>{
              'productId': item['productId']!,
              'quantity': item['quantity']!,
            },
          )
          .toList(growable: false);

  Future<String> _saveAndSyncSale(
    List<Map<String, Object>> items,
    String key,
  ) async {
    final queue = await _offlineQueue;
    final ownerId = await _ownerId;
    if (ownerId == null) {
      throw StateError(
        'This session could not be linked to the promoter account.',
      );
    }
    final syncEligible = items.every((item) => item['localOnly'] != true);
    await queue.enqueue(
      ownerId: ownerId,
      idempotencyKey: key,
      items: items,
      syncEligible: syncEligible,
    );
    if (!syncEligible) {
      await _loadQueuedSales();
      return 'LOCAL_ONLY';
    }
    if (await _tokens.isOfflineSession() || await _tokens.isBackendDisabled()) {
      await _loadQueuedSales();
      return 'PENDING';
    }
    if (!_hasNetwork) {
      await queue.recordFailure(key, 'Waiting for a network connection.');
      await _loadQueuedSales();
      return 'PENDING';
    }
    try {
      final serverTransactionId = await _api.recordSaleItems(
        items: _serverItems(items),
        idempotencyKey: key,
      );
      await queue.saveServerTransactionId(key, serverTransactionId);
      await queue.markSynced(key);
      await _loadQueuedSales();
      return 'SYNCED';
    } on DioException catch (error) {
      await _recordSyncFailure(queue, key, error);
      await _loadQueuedSales();
      final status = error.response?.statusCode;
      if (status == 409) return 'REQUIRES_REVIEW';
      if (status != null && status >= 400 && status < 500 && status != 401) {
        return 'REJECTED';
      }
      return 'PENDING';
    } catch (error) {
      await queue.recordFailure(key, error.toString());
      await _loadQueuedSales();
      return 'PENDING';
    }
  }

  Future<void> _recordSyncFailure(
    OfflineSalesQueue queue,
    String key,
    DioException error,
  ) async {
    final status = error.response?.statusCode;
    final message = _serverMessage(error);
    if (status == 409) {
      await queue.markForReview(key, message);
    } else if (status != null &&
        status >= 400 &&
        status < 500 &&
        status != 401) {
      await queue.markRejected(key, message);
    } else {
      await queue.recordFailure(key, message);
    }
  }

  String _serverMessage(DioException error) {
    final body = error.response?.data;
    if (body is Map<String, dynamic>) {
      final detail = body['detail'] ?? body['message'];
      if (detail is String && detail.isNotEmpty) return detail;
    }
    return error.message ?? 'Sale synchronization failed.';
  }

  bool get _hasUnsyncedSales =>
      _queuedSales.any((sale) => sale.status != 'SYNCED');

  Future<bool> _offlineModeEnabled() async =>
      await _tokens.isOfflineSession() || await _tokens.isBackendDisabled();

  void _refreshDashboard() {
    _summary = _loadLocalSummary();
    _profile = _loadProfile();
  }

  void _refresh() {
    _recentSales = _loadRecentSales();
    _refreshDashboard();
    _products = _refreshProductsFromServer();
  }

  Future<PromoterProfile> _loadProfile() async {
    final tokens = _tokens;
    final ownerId = await tokens.userId();
    final queue = await _offlineQueue;
    if ((await tokens.isOfflineSession() || await tokens.isBackendDisabled()) &&
        ownerId != null) {
      final saved = await queue.localProfile(ownerId);
      if (saved != null) return PromoterProfile.fromJson(saved);
    }
    try {
      final profile = await _api.getPromoterProfile();
      if (ownerId != null) {
        await queue.saveProfile(ownerId, profile.toJson());
      }
      return profile;
    } catch (_) {
      if (ownerId != null) {
        final saved = await queue.localProfile(ownerId);
        if (saved != null) return PromoterProfile.fromJson(saved);
      }
      rethrow;
    }
  }

  Future<PromoterProfile> _loadLocalProfile() async {
    final ownerId = await _ownerId;
    if (ownerId == null) throw StateError('No local promoter account.');
    final queue = await _offlineQueue;
    final saved = await queue.localProfile(ownerId);
    if (saved == null) throw StateError('No saved promoter profile.');
    return PromoterProfile.fromJson(saved);
  }

  Future<List<Product>> _loadLocalProducts() async {
    final ownerId = await _ownerId;
    if (ownerId == null) return const <Product>[];
    final queue = await _offlineQueue;
    final saved = await queue.products(ownerId);
    return saved.map(_productFromDatabase).toList();
  }

  Product _productFromDatabase(Map<String, Object?> product) =>
      Product.fromJson(<String, dynamic>{
        'id': product['product_id'],
        'name': product['name'],
        'sku': product['sku'],
        'sellingPrice': product['price'],
        'availableQuantity': product['available_quantity'],
        'localOnly': product['created_at'] != null,
      });

  Future<List<Product>> _refreshProductsFromServer() async {
    try {
      final tokens = _tokens;
      if (await tokens.isOfflineSession() || await tokens.isBackendDisabled()) {
        return await _loadLocalProducts();
      }
      final products = await _api.getProducts();
      final ownerId = await _ownerId;
      if (ownerId != null) {
        final queue = await _offlineQueue;
        await queue.saveProducts(
          ownerId,
          products
              .map(
                (product) => <String, Object>{
                  'id': product.id,
                  'name': product.name,
                  'sku': product.sku,
                  'sellingPrice': product.price,
                  'availableQuantity': product.availableQuantity,
                },
              )
              .toList(),
        );
      }
      final allProducts = await _loadLocalProducts();
      if (mounted) {
        setState(() {
          _products = Future.value(allProducts);
        });
      }
      return allProducts;
    } catch (_) {
      return await _loadLocalProducts();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales Entry'),
        actions: [
          IconButton(
            tooltip: 'Download sales & presence',
            onPressed: _exportLocalSales,
            icon: const Icon(Icons.file_download_outlined),
          ),
          IconButton(
            tooltip: 'Share sales & presence',
            onPressed: () => _exportLocalSales(share: true),
            icon: const Icon(Icons.share_outlined),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: () {
              setState(_refresh);
              unawaited(_syncQueuedSales());
            },
            icon: const KioskIcon('refresh', color: Colors.white),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: () => context.read<AuthCubit>().logout(),
            icon: const KioskIcon('logout', color: Colors.white),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(_refresh);
          await _syncQueuedSales();
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _LocationHeader(profile: _profile),
            const SizedBox(height: 12),
            _attendancePunchCard(),
            const SizedBox(height: 12),
            FutureBuilder<SalesSummary>(
              future: _summary,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _LoadError(onRetry: () => setState(_refresh));
                }
                if (!snapshot.hasData) {
                  return const SizedBox(
                    height: 180,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                return _SummarySection(summary: snapshot.data!);
              },
            ),
            const SizedBox(height: 12),
            _ActionButton(
              icon: const KioskIcon('plus', size: 22, color: Colors.white),
              label:
                  _cartItemCount == 0
                      ? 'Record Order'
                      : 'Record Order \u00B7 $_cartItemCount item${_cartItemCount == 1 ? '' : 's'}',
              onPressed: _showSaleSheet,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Recent sales',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: () => context.go('/history'),
                  child: const Text('Show more'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _recentSalesList(),
            if (!_hasNetwork || _hasUnsyncedSales) ...[
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Saved sales',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          FutureBuilder<bool>(
                            future: _offlineModeEnabled(),
                            builder: (context, snapshot) {
                              final offlineMode =
                                  snapshot.data ?? _isOfflineMode;
                              return Text(
                                offlineMode
                                    ? 'Offline mode'
                                    : _hasNetwork
                                    ? (_syncing ? 'Syncing' : 'Online')
                                    : 'Offline',
                              );
                            },
                          ),
                        ],
                      ),
                      if (_queuedSales.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                            'New sales will be saved on this device until connected.',
                          ),
                        ),
                      if (_hasUnsyncedSales)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 8),
                          child: Wrap(
                            spacing: 8,
                            children: [
                              if (_queuedSales.any(
                                (sale) =>
                                    sale.status == 'PENDING' &&
                                    sale.syncEligible,
                              ))
                                OutlinedButton.icon(
                                  onPressed: _syncing ? null : _syncNow,
                                  icon: const Icon(Icons.sync),
                                  label: const Text('Sync now'),
                                ),
                              OutlinedButton.icon(
                                onPressed: () => _exportLocalSales(share: true),
                                icon: const Icon(Icons.share_outlined),
                                label: const Text('Share sales & presence'),
                              ),
                            ],
                          ),
                        ),
                      if (_hasUnsyncedSales)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '${_queuedSales.where((sale) => sale.status != 'SYNCED').length} order(s) saved on this device.',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _recentSalesList() => FutureBuilder<List<SaleHistory>>(
    future: _recentSales,
    builder: (context, snapshot) {
      if (!snapshot.hasData && _queuedSales.isEmpty) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      final entries = <({DateTime date, Widget tile})>[];
      final currency = NumberFormat.currency(
        locale: 'en_IN',
        symbol: '\u20B9',
        decimalDigits: 2,
      );
      for (final sale in (snapshot.data ?? const <SaleHistory>[])) {
        final shortId =
            sale.transactionId
                .substring(
                  0,
                  sale.transactionId.length > 8 ? 8 : sale.transactionId.length,
                )
                .toUpperCase();
        final products = sale.items
            .map((item) => '${item.productName} \u00D7 ${item.quantity}')
            .join('\n');
        entries.add((
          date: sale.createdAt,
          tile: Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              isThreeLine: true,
              title: Text('#ORD-$shortId'),
              subtitle: Text(
                '$products\n${DateFormat('dd MMM yyyy, hh:mm a').format(sale.createdAt.toLocal())}',
              ),
              trailing: Text(
                currency.format(sale.totalAmount),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ));
      }
      entries.sort((a, b) => b.date.compareTo(a.date));
      final recent = entries.take(4).toList(growable: false);
      if (recent.isEmpty) {
        return const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('No sales recorded yet.'),
          ),
        );
      }
      return Column(
        children: recent.map((entry) => entry.tile).toList(growable: false),
      );
    },
  );

  int get _cartItemCount =>
      _cartQuantities.values.fold(0, (sum, quantity) => sum + quantity);

  Future<void> _showSaleSheet() async {
    List<Product> products;
    try {
      products = await _products;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No online or saved product list is available for an offline sale.',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No products are available to sell.')),
      );
      return;
    }
    final quantityControllers = {
      for (final product in products)
        product.id: TextEditingController(
          text: '${_cartQuantities[product.id] ?? 0}',
        ),
    };
    final selectedTotal = ValueNotifier<double>(0);
    void updateSelectedTotal() {
      selectedTotal.value = products.fold<double>(0, (sum, product) {
        final quantity =
            int.tryParse(quantityControllers[product.id]!.text) ?? 0;
        return sum + product.price * quantity;
      });
    }

    final saleIdempotencyKey = const Uuid().v4();
    var saving = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder:
          (sheetContext) => Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.of(sheetContext).viewInsets.bottom + 12,
            ),
            child: SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(sheetContext).size.height * 0.9,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Record a sale',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text('Choose quantities for this sale.'),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: products.length,
                        separatorBuilder:
                            (context, index) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final product = products[index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        product.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        '${product.availableQuantity} available',
                                        style:
                                            Theme.of(
                                              sheetContext,
                                            ).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 36,
                                    height: 40,
                                  ),
                                  tooltip: 'Decrease quantity',
                                  onPressed: () {
                                    final controller =
                                        quantityControllers[product.id]!;
                                    final quantity =
                                        int.tryParse(controller.text) ?? 0;
                                    controller.text =
                                        (quantity > 0 ? quantity - 1 : 0)
                                            .toString();
                                    _setCartQuantity(product.id, quantity - 1);
                                    updateSelectedTotal();
                                  },
                                  icon: const KioskIcon('minus'),
                                ),
                                SizedBox(
                                  width: 44,
                                  child: TextField(
                                    controller: quantityControllers[product.id],
                                    keyboardType: TextInputType.number,
                                    textAlign: TextAlign.center,
                                    decoration: const InputDecoration(
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                    ),
                                    onChanged: (value) {
                                      _setCartQuantity(
                                        product.id,
                                        int.tryParse(value) ?? 0,
                                      );
                                      updateSelectedTotal();
                                    },
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 36,
                                    height: 40,
                                  ),
                                  tooltip: 'Increase quantity',
                                  onPressed: () {
                                    final controller =
                                        quantityControllers[product.id]!;
                                    final quantity =
                                        int.tryParse(controller.text) ?? 0;
                                    controller.text = (quantity + 1).toString();
                                    _setCartQuantity(product.id, quantity + 1);
                                    updateSelectedTotal();
                                  },
                                  icon: const KioskIcon('plus'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    ValueListenableBuilder<double>(
                      valueListenable: selectedTotal,
                      builder:
                          (context, total, _) => Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              'Transaction total: ${NumberFormat.currency(locale: 'en_IN', symbol: '\u20B9', decimalDigits: 2).format(total)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                          ),
                    ),
                    FilledButton(
                      onPressed: () async {
                        if (saving) return;
                        final items = <Map<String, Object>>[];
                        for (final product in products) {
                          final quantity = int.tryParse(
                            quantityControllers[product.id]!.text,
                          );
                          if (quantity == null ||
                              quantity < 0 ||
                              quantity > product.availableQuantity) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                              SnackBar(
                                content: Text(
                                  _hasNetwork
                                      ? 'Enter 0 to ${product.availableQuantity} for ${product.name}.'
                                      : 'Enter a whole non-negative quantity for ${product.name}.',
                                ),
                              ),
                            );
                            return;
                          }
                          if (quantity > 0) {
                            items.add({
                              'productId': product.id,
                              'quantity': quantity,
                              'productName': product.name,
                              'sku': product.sku,
                              'unitPrice': product.price,
                              'localOnly': product.localOnly,
                            });
                          }
                        }
                        if (items.isEmpty) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Enter at least one product quantity.',
                              ),
                            ),
                          );
                          return;
                        }
                        if (items.length > 50) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'A sale can contain up to 50 products.',
                              ),
                            ),
                          );
                          return;
                        }
                        saving = true;
                        try {
                          final status = await _saveAndSyncSale(
                            items,
                            saleIdempotencyKey,
                          );
                          if (!mounted || !sheetContext.mounted) return;
                          Navigator.pop(sheetContext);
                          setState(_refresh);
                          _cartQuantities.clear();
                          setState(() {});
                          final message = switch (status) {
                            'SYNCED' => 'Sale recorded and synchronized.',
                            'LOCAL_ONLY' =>
                              'Sale saved. Export sales and presence for your administrator.',
                            'REQUIRES_REVIEW' =>
                              'Sale needs administrator review. Check its status in History.',
                            'REJECTED' =>
                              'Sale was rejected by the server. Check its status in History.',
                            'PENDING' =>
                              'Sync failed. The sale is saved on this device and will retry later.',
                            _ =>
                              'Sale status is unknown. Check History before trying again.',
                          };
                          final offlineMode =
                              await _tokens.isOfflineSession() ||
                              await _tokens.isBackendDisabled();
                          if (!(offlineMode &&
                              (status == 'LOCAL_ONLY' ||
                                  status == 'PENDING'))) {
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(SnackBar(content: Text(message)));
                          }
                        } catch (error) {
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                              SnackBar(content: Text(error.toString())),
                            );
                          }
                        } finally {
                          saving = false;
                        }
                      },
                      child: const Text('Save sale'),
                    ),
                  ],
                ),
              ),
            ),
          ),
    );
    for (final controller in quantityControllers.values) {
      controller.dispose();
    }
    selectedTotal.dispose();
  }

  void _setCartQuantity(String productId, int quantity) {
    if (!mounted) return;
    setState(() {
      if (quantity <= 0) {
        _cartQuantities.remove(productId);
      } else {
        _cartQuantities[productId] = quantity;
      }
    });
  }
}

class _LocationHeader extends StatefulWidget {
  const _LocationHeader({required this.profile});
  final Future<PromoterProfile> profile;

  @override
  State<_LocationHeader> createState() => _LocationHeaderState();
}

class _LocationHeaderState extends State<_LocationHeader> {
  Future<Position?>? _currentPosition;
  bool _findingCoordinates = false;

  @override
  void initState() {
    super.initState();
    _loadCurrentPositionFor(widget.profile);
  }

  @override
  void didUpdateWidget(covariant _LocationHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile != widget.profile) {
      _currentPosition = null;
      _loadCurrentPositionFor(widget.profile);
    }
  }

  void _loadCurrentPositionFor(Future<PromoterProfile> profileFuture) {
    profileFuture
        .then((profile) {
          if (mounted &&
              profileFuture == widget.profile &&
              profile.trackingAuthorized &&
              profile.hasLocationAndShift) {
            setState(() => _currentPosition = _readCurrentPosition());
          }
        })
        .catchError((_) {});
  }

  Future<Position?> _readCurrentPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    if (await Geolocator.checkPermission() != LocationPermission.always) {
      return null;
    }
    if (await Geolocator.getLocationAccuracy() !=
        LocationAccuracyStatus.precise) {
      return null;
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 8),
      ),
    );
  }

  Future<void> _findKioskCoordinates(String locationName) async {
    if (_findingCoordinates) return;
    setState(() => _findingCoordinates = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        await Geolocator.openLocationSettings();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Turn on location services, then try again.'),
            ),
          );
        }
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever ||
          permission == LocationPermission.denied) {
        await Geolocator.openAppSettings();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Allow location access in app settings, then try again.',
              ),
            ),
          );
        }
        return;
      }
      final cachedPosition = await Geolocator.getLastKnownPosition();
      Position position;
      var usedLastKnown = false;
      if (cachedPosition != null &&
          _isRecentPosition(cachedPosition, const Duration(minutes: 2))) {
        position = cachedPosition;
        usedLastKnown = true;
      } else {
        try {
          position = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 10),
            ),
          );
        } on TimeoutException {
          final fallback =
              cachedPosition ?? await Geolocator.getLastKnownPosition();
          if (fallback == null ||
              !_isRecentPosition(fallback, const Duration(minutes: 5))) {
            throw TimeoutException('No recent GPS fix is available.');
          }
          position = fallback;
          usedLastKnown = true;
        }
      }
      if (!mounted) return;
      final latitude = position.latitude.toStringAsFixed(6);
      final longitude = position.longitude.toStringAsFixed(6);
      await showDialog<void>(
        context: context,
        builder:
            (dialogContext) => AlertDialog(
              title: Text('$locationName coordinates'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    usedLastKnown
                        ? 'Using a recent saved GPS fix. Stand at the kiosk and refresh if you need a newer reading.'
                        : 'Stand at the kiosk before saving these coordinates in the admin app.',
                  ),
                  const SizedBox(height: 16),
                  SelectableText('Latitude: $latitude'),
                  const SizedBox(height: 8),
                  SelectableText('Longitude: $longitude'),
                  const SizedBox(height: 8),
                  Text(
                    'GPS accuracy: ${position.accuracy.toStringAsFixed(1)} m',
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Close'),
                ),
                FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: '$latitude, $longitude'),
                    );
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Coordinates copied to clipboard.'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy coordinates'),
                ),
              ],
            ),
      );
    } on TimeoutException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'GPS did not return a recent fix. Turn on location and try again near the kiosk.',
            ),
            action: SnackBarAction(
              label: 'Retry',
              onPressed: () => unawaited(_findKioskCoordinates(locationName)),
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not get kiosk coordinates: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _findingCoordinates = false);
    }
  }

  bool _isRecentPosition(Position position, Duration maxAge) =>
      DateTime.now().difference(position.timestamp).abs() <= maxAge &&
      position.accuracy <= 100;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: FutureBuilder<PromoterProfile>(
        future: widget.profile,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const _LocationRow(
              icon: 'location',
              label: 'Working location',
              value: 'Unavailable',
            );
          }
          if (!snapshot.hasData) {
            return const SizedBox(
              height: 36,
              child: Center(child: LinearProgressIndicator()),
            );
          }
          final profile = snapshot.data!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LocationRow(
                icon: 'location',
                label: 'Working location',
                value: profile.locationName ?? 'No kiosk assigned',
              ),
              const SizedBox(height: 10),

              _yourLocation(profile),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed:
                      _findingCoordinates
                          ? null
                          : () => _findKioskCoordinates(
                            profile.locationName ?? 'Kiosk',
                          ),
                  icon:
                      _findingCoordinates
                          ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                          : const Icon(Icons.my_location),
                  label: Text(
                    _findingCoordinates
                        ? 'Finding coordinates…'
                        : 'Find kiosk coordinates',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _yourLocation(PromoterProfile profile) {
    if (!profile.trackingAuthorized || !profile.hasLocationAndShift) {
      return const _LocationRow(
        icon: 'employee',
        label: 'Your location',
        value: 'Available during your assigned shift',
      );
    }
    final positionFuture = _currentPosition;
    if (positionFuture == null) {
      return const _LocationRow(
        icon: 'employee',
        label: 'Your location',
        value: 'Checking current location...',
      );
    }
    return FutureBuilder<Position?>(
      future: positionFuture,
      builder: (context, snapshot) {
        final value =
            snapshot.hasError
                ? 'Current location unavailable'
                : !snapshot.hasData
                ? 'Checking current location...'
                : snapshot.data == null
                ? 'Enable precise GPS access'
                : '${snapshot.data!.latitude.toStringAsFixed(5)}, '
                    '${snapshot.data!.longitude.toStringAsFixed(5)}';
        return _LocationRow(
          icon: 'employee',
          label: 'Your location',
          value: value,
        );
      },
    );
  }
}

class _LocationRow extends StatelessWidget {
  const _LocationRow({
    required this.icon,
    required this.label,
    required this.value,
  });
  final String icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: Color(0xFFDCEBFF),
          shape: BoxShape.circle,
        ),
        child: Center(child: KioskIcon(icon, size: 19)),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Color(0xFF13243A),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _SummarySection extends StatelessWidget {
  const _SummarySection({required this.summary});
  final SalesSummary summary;
  @override
  Widget build(BuildContext context) {
    final money = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '\u20B9',
      decimalDigits: 0,
    );
    return Card(
      color: const Color(0xFFDCEBFF),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: const BoxDecoration(
                color: Color(0xFFDCEBFF),
                shape: BoxShape.circle,
              ),
              child: const KioskIcon('cart', size: 27),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Today's Sales",
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    money.format(summary.todayRevenue),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${summary.unitsSold}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Text('Units', style: TextStyle(fontSize: 12)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final Widget icon;
  final String label;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: FilledButton.icon(
      onPressed: onPressed,
      icon: icon,
      label: Text(label),
    ),
  );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          const Icon(Icons.cloud_off_outlined, size: 32),
          const SizedBox(height: 8),
          const Text('Could not reach the service. Check your connection.'),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}
