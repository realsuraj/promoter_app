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
import '../../../core/widgets/loacker_brand.dart';
import '../../../core/widgets/loacker_dashboard.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../attendance/data/attendance_tracking_service.dart';
import '../data/offline_sales_queue.dart';
import '../data/return_export_service.dart';
import 'export_period_dialog.dart';
import '../../authentication/presentation/bloc/auth_cubit.dart';
import '../domain/models.dart';
import '../domain/promoter_models.dart';
import 'products_revision.dart';

class _ProductThumbnail extends StatelessWidget {
  const _ProductThumbnail({this.imageUrl});
  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(imageUrl ?? '');
    if (uri == null ||
        !uri.hasAuthority ||
        !['http', 'https'].contains(uri.scheme)) {
      return const SizedBox(
        width: 56,
        height: 56,
        child: Icon(Icons.inventory_2_outlined),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(
        uri.toString(),
        width: 56,
        height: 56,
        fit: BoxFit.cover,
        errorBuilder:
            (_, _, _) => const SizedBox(
              width: 56,
              height: 56,
              child: Icon(Icons.broken_image_outlined),
            ),
      ),
    );
  }
}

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
  bool _punchBusy = false;
  final Map<String, int> _cartQuantities = <String, int>{};

  @override
  void initState() {
    super.initState();
    _api = context.read<ApiClient>();
    _tokens = context.read<TokenStore>();
    unawaited(_loadPunchState());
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

  Widget _attendancePunchCard({double tileHeight = 104}) {
    final punchedIn = _isPunchedIn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: LoackerPunchTile(
                height: tileHeight,
                filled: true,
                icon: Icons.location_on_outlined,
                label: _punchBusy && !punchedIn ? 'Please wait...' : 'Punch In',
                subtitle: '(Start Shift)',
                subtitleWidget:
                    punchedIn
                        ? Semantics(
                          label: 'Time on shift',
                          child: _PunchElapsedTime(
                            startedAt: _punchedInAt!,
                            shiftEnd: _punchedShiftEnd!,
                            onShiftExpired: () {
                              if (mounted) setState(() {});
                            },
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'Roboto',
                            ),
                          ),
                        )
                        : null,
                onPressed: _punchBusy || punchedIn ? null : _punchIn,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: LoackerPunchTile(
                height: tileHeight,
                filled: false,
                icon: Icons.logout_outlined,
                label: _punchBusy && punchedIn ? 'Please wait...' : 'Punch Out',
                subtitle: '(End Shift)',
                onPressed: _punchBusy || !punchedIn ? null : _punchOut,
              ),
            ),
          ],
        ),
      ],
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

  Future<void> _exportLocalData(ExportDataType type) async {
    try {
      final label = type == ExportDataType.sales ? 'sales' : 'presence';
      final period = await showExportPeriodDialog(context, exportLabel: label);
      if (period == null) return;
      final ownerId = await _ownerId;
      if (ownerId == null) {
        throw StateError('No local account is selected.');
      }
      final saved = await ReturnExportService.download(ownerId, period, type);
      if (saved && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$label export saved to the selected location.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not export ${type.name}: $error')),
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
        'imageUrl': product['image_url'],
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
                  'imageUrl': product.imageUrl ?? '',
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
    return LoackerPage(
      title: 'Sales',
      actions: [
        IconButton(
          tooltip: 'Export sales',
          onPressed: () => _exportLocalData(ExportDataType.sales),
          icon: const Icon(Icons.file_download_outlined),
        ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: () {
            setState(_refresh);
            unawaited(_syncQueuedSales());
          },
          icon: const KioskIcon('refresh', color: Colors.white),
        ),
        PopupMenuButton<String>(
          tooltip: 'More options',
          onSelected: (action) {
            switch (action) {
              case 'details':
                _showSalesDetails();
              case 'presence':
                _exportLocalData(ExportDataType.presence);
              case 'logout':
                context.read<AuthCubit>().logout();
            }
          },
          itemBuilder:
              (_) => const [
                PopupMenuItem(
                  value: 'details',
                  child: Text('Saved sales & recent sales'),
                ),
                PopupMenuItem(
                  value: 'presence',
                  child: Text('Export presence'),
                ),
                PopupMenuItem(value: 'logout', child: Text('Sign out')),
              ],
        ),
      ],
      child: RefreshIndicator(
        onRefresh: () async {
          setState(_refresh);
          await _syncQueuedSales();
        },
        child: LoackerHomeLayout(
          headerBuilder:
              (compact) => _LocationHeader(profile: _profile, compact: compact),
          punchBuilder:
              (height, compact) => _attendancePunchCard(tileHeight: height),
          summary: FutureBuilder<SalesSummary>(
            future: _summary,
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return _LoadError(onRetry: () => setState(_refresh));
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              return _SummarySection(summary: snapshot.data!);
            },
          ),
          action: _ActionButton(
            icon: const KioskIcon('plus', size: 22, color: Colors.white),
            label:
                _cartItemCount == 0
                    ? 'Record Order'
                    : 'Record Order \u00B7 $_cartItemCount item' +
                        (_cartItemCount == 1 ? '' : 's'),
            onPressed: _showSaleSheet,
          ),
          details: _homeSalesDetails(),
        ),
      ),
    );
  }

  Widget _homeSalesDetails() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'Recent orders',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: () => context.go('/history'),
            child: const Text('See more'),
          ),
        ],
      ),
      const SizedBox(height: 4),
      _recentSalesList(),
      const SizedBox(height: 16),
      LoackerCard(
        key: const ValueKey('home-exports'),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final buttons = [
              OutlinedButton.icon(
                onPressed: () => _exportLocalData(ExportDataType.sales),
                icon: const Icon(Icons.point_of_sale_outlined, size: 20),
                label: const Text('Export sales'),
              ),
              OutlinedButton.icon(
                onPressed: () => _exportLocalData(ExportDataType.presence),
                icon: const Icon(Icons.location_on_outlined, size: 20),
                label: const Text('Export presence'),
              ),
            ];
            return OutlinedButtonTheme(
              data: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(
                  foregroundColor: loackerAccent,
                  side: const BorderSide(color: loackerAccent),
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
              ),
              child:
                  bounds.maxWidth >= 380
                      ? Row(
                        children: [
                          Expanded(child: buttons[0]),
                          const SizedBox(width: 12),
                          Expanded(child: buttons[1]),
                        ],
                      )
                      : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          buttons[0],
                          const SizedBox(height: 10),
                          buttons[1],
                        ],
                      ),
            );
          },
        ),
      ),
    ],
  );

  Future<void> _showSalesDetails() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder:
        (sheetContext) => StatefulBuilder(
          builder:
              (_, updateSheet) => ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * .82,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Recent sales',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Navigator.of(sheetContext).pop();
                              context.go('/history');
                            },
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
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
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
                                              ? (_syncing
                                                  ? 'Syncing'
                                                  : 'Online')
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
                                    padding: const EdgeInsets.only(
                                      top: 8,
                                      bottom: 8,
                                    ),
                                    child: Wrap(
                                      spacing: 8,
                                      children: [
                                        if (_queuedSales.any(
                                          (sale) =>
                                              sale.status == 'PENDING' &&
                                              sale.syncEligible,
                                        ))
                                          OutlinedButton.icon(
                                            onPressed:
                                                _syncing
                                                    ? null
                                                    : () async {
                                                      await _syncNow();
                                                      if (sheetContext.mounted)
                                                        updateSheet(() {});
                                                    },
                                            icon: const Icon(Icons.sync),
                                            label: const Text('Sync now'),
                                          ),
                                        OutlinedButton.icon(
                                          onPressed:
                                              () => _exportLocalData(
                                                ExportDataType.sales,
                                              ),
                                          icon: const Icon(
                                            Icons.point_of_sale_outlined,
                                          ),
                                          label: const Text('Export sales'),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed:
                                              () => _exportLocalData(
                                                ExportDataType.presence,
                                              ),
                                          icon: const Icon(
                                            Icons.location_on_outlined,
                                          ),
                                          label: const Text('Export presence'),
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
              ),
        ),
  );

  Widget _recentSalesList() => FutureBuilder<List<SaleHistory>>(
    future: _recentSales,
    builder: (context, snapshot) {
      if (!snapshot.hasData && _queuedSales.isEmpty) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      final recent = List<SaleHistory>.of(
        snapshot.data ?? const <SaleHistory>[],
      )..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final tiles = <Widget>[];
      final currency = NumberFormat.currency(
        locale: 'en_IN',
        symbol: '\u20B9',
        decimalDigits: 2,
      );
      for (final sale in recent.take(5)) {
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
        tiles.add(
          Padding(
            key: ValueKey('recent-order-${sale.transactionId}'),
            padding: const EdgeInsets.only(bottom: 8),
            child: LoackerCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 6,
                    children: [
                      Text(
                        '#ORD-$shortId',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        currency.format(sale.totalAmount),
                        style: const TextStyle(
                          color: loackerAccent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(products),
                  const SizedBox(height: 8),
                  Text(
                    DateFormat(
                      'dd MMM yyyy, hh:mm a',
                    ).format(sale.createdAt.toLocal()),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.blueGrey,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      if (tiles.isEmpty) {
        return const LoackerCard(child: Text('No sales recorded yet.'));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: tiles,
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

    var inventoryDialogOpen = false;
    Future<void> showInventoryUnavailable(
      BuildContext sheetContext,
      Product product,
    ) async {
      if (inventoryDialogOpen || !sheetContext.mounted) return;
      inventoryDialogOpen = true;
      FocusScope.of(sheetContext).unfocus();
      try {
        final clear = await showDialog<bool>(
          context: sheetContext,
          builder:
              (dialogContext) => AlertDialog(
                icon: const Icon(
                  Icons.inventory_2_outlined,
                  color: loackerAccent,
                ),
                title: Text(
                  product.availableQuantity <= 0
                      ? 'Product not in inventory'
                      : 'Quantity not available',
                ),
                content: Text(
                  product.availableQuantity <= 0
                      ? '${product.name} is not available in inventory. Clear its quantity or close this popup.'
                      : 'Only ${product.availableQuantity} units of ${product.name} are available. Clear its quantity or close this popup to adjust it.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('Close'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('Clear'),
                  ),
                ],
              ),
        );
        if (clear == true && mounted && sheetContext.mounted) {
          quantityControllers[product.id]!.text = '0';
          _setCartQuantity(product.id, 0);
          updateSelectedTotal();
        }
      } finally {
        inventoryDialogOpen = false;
      }
    }

    final saleIdempotencyKey = const Uuid().v4();
    var saving = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder:
          (sheetContext) => _SaleSheetLifecycle(
            controllers: quantityControllers.values.toList(growable: false),
            selectedTotal: selectedTotal,
            child: Padding(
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
                                  _ProductThumbnail(imageUrl: product.imageUrl),
                                  const SizedBox(width: 12),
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
                                      _setCartQuantity(
                                        product.id,
                                        quantity - 1,
                                      );
                                      updateSelectedTotal();
                                    },
                                    icon: const KioskIcon('minus'),
                                  ),
                                  SizedBox(
                                    width: 44,
                                    child: TextField(
                                      controller:
                                          quantityControllers[product.id],
                                      keyboardType: TextInputType.number,
                                      inputFormatters: [
                                        FilteringTextInputFormatter.digitsOnly,
                                      ],
                                      textAlign: TextAlign.center,
                                      decoration: const InputDecoration(
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(
                                          vertical: 10,
                                        ),
                                      ),
                                      onChanged: (value) {
                                        final quantity =
                                            int.tryParse(value) ?? 0;
                                        _setCartQuantity(product.id, quantity);
                                        updateSelectedTotal();
                                        if (quantity >
                                            product.availableQuantity) {
                                          unawaited(
                                            showInventoryUnavailable(
                                              sheetContext,
                                              product,
                                            ),
                                          );
                                        }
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
                                      if (quantity + 1 >
                                          product.availableQuantity) {
                                        unawaited(
                                          showInventoryUnavailable(
                                            sheetContext,
                                            product,
                                          ),
                                        );
                                        return;
                                      }
                                      controller.text =
                                          (quantity + 1).toString();
                                      _setCartQuantity(
                                        product.id,
                                        quantity + 1,
                                      );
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
                            if (quantity != null &&
                                quantity > 0 &&
                                quantity > product.availableQuantity) {
                              await showInventoryUnavailable(
                                sheetContext,
                                product,
                              );
                              return;
                            }
                            if (quantity == null || quantity < 0) {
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
                                'Sale saved. Export sales and presence separately for your administrator.',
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
          ),
    );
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

class _SaleSheetLifecycle extends StatefulWidget {
  const _SaleSheetLifecycle({
    required this.controllers,
    required this.selectedTotal,
    required this.child,
  });

  final List<TextEditingController> controllers;
  final ValueNotifier<double> selectedTotal;
  final Widget child;

  @override
  State<_SaleSheetLifecycle> createState() => _SaleSheetLifecycleState();
}

class _SaleSheetLifecycleState extends State<_SaleSheetLifecycle> {
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    widget.selectedTotal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _PunchElapsedTime extends StatefulWidget {
  const _PunchElapsedTime({
    required this.startedAt,
    required this.shiftEnd,
    required this.onShiftExpired,
    required this.style,
  });

  final DateTime startedAt;
  final DateTime shiftEnd;
  final VoidCallback onShiftExpired;
  final TextStyle style;

  @override
  State<_PunchElapsedTime> createState() => _PunchElapsedTimeState();
}

class _PunchElapsedTimeState extends State<_PunchElapsedTime> {
  Timer? _timer;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didUpdateWidget(covariant _PunchElapsedTime oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startedAt != widget.startedAt ||
        oldWidget.shiftEnd != widget.shiftEnd) {
      _expired = false;
    }
  }

  void _tick() {
    final now = DateTime.now().toUtc();
    if (!now.isBefore(widget.shiftEnd)) {
      _timer?.cancel();
      if (!_expired) {
        _expired = true;
        widget.onShiftExpired();
      }
      return;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().toUtc().difference(widget.startedAt);
    final hours = elapsed.inHours.toString().padLeft(2, '0');
    final minutes = (elapsed.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return Text('$hours:$minutes:$seconds', style: widget.style);
  }
}

class _LocationHeader extends StatefulWidget {
  const _LocationHeader({required this.profile, this.compact = false});
  final Future<PromoterProfile> profile;
  final bool compact;

  @override
  State<_LocationHeader> createState() => _LocationHeaderState();
}

class _LocationHeaderState extends State<_LocationHeader> {
  Future<Position?>? _currentPosition;
  Map<String, dynamic>? _targetLocation;
  bool _findingCoordinates = false;

  @override
  void initState() {
    super.initState();
    _loadCurrentPositionFor(widget.profile);
    unawaited(_loadTargetLocation());
  }

  Future<void> _loadTargetLocation() async {
    try {
      final tokens = context.read<TokenStore>();
      final profile = await widget.profile;
      final ownerId = await tokens.userId();
      if (ownerId == null) return;
      final target = await (await OfflineSalesQueue.open()).readSnapshot(
        ownerId,
        'target_location',
      );
      if (!mounted ||
          target is! Map ||
          target['locationId'] != profile.locationId) {
        return;
      }
      setState(() => _targetLocation = Map<String, dynamic>.from(target));
    } catch (_) {}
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

  Future<void> _findKioskCoordinates(PromoterProfile profile) async {
    final locationName = profile.locationName ?? 'Kiosk';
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
      if (position.accuracy > 100) {
        throw StateError(
          'GPS accuracy is too low to set kiosk coordinates. Try again outdoors.',
        );
      }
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
                        : profile.hasGeofence
                        ? 'Coordinates at your current location.'
                        : 'Stand at the kiosk. You can save this as the target location for this device.',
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
                if (!profile.hasGeofence)
                  FilledButton.icon(
                    onPressed: () async {
                      if (profile.locationId == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Ask your administrator to assign a kiosk before setting its location.',
                            ),
                          ),
                        );
                        return;
                      }
                      try {
                        final tokens = context.read<TokenStore>();
                        final ownerId = await tokens.userId();
                        if (ownerId == null) {
                          throw StateError('Sign in before setting the kiosk.');
                        }
                        final queue = await OfflineSalesQueue.open();
                        final targetLocation = <String, Object?>{
                          'locationId': profile.locationId,
                          'locationName': locationName,
                          'latitude': position.latitude,
                          'longitude': position.longitude,
                          'accuracyMeters': position.accuracy,
                          'capturedAtUtc':
                              position.timestamp.toUtc().toIso8601String(),
                          'allowedDistanceMeters': profile.geofenceRadiusMeters,
                          'accessId': await tokens.importedAccessId(),
                          'source': 'PROMOTER_DEVICE_GPS',
                        };
                        await queue.saveSnapshot(
                          ownerId,
                          'target_location',
                          targetLocation,
                        );
                        if (mounted) {
                          setState(
                            () =>
                                _targetLocation = Map<String, dynamic>.from(
                                  targetLocation,
                                ),
                          );
                        }
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop();
                        }
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Kiosk target location saved on this device. You can now punch in.',
                              ),
                            ),
                          );
                        }
                      } catch (error) {
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            SnackBar(content: Text(error.toString())),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.my_location),
                    label: const Text('Set kiosk location'),
                  ),
              ],
            ),
      );
    } on TimeoutException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.location_off_outlined,
                    color: loackerAccent,
                    size: 22,
                  ),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Location unavailable',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'GPS did not return a recent fix. Turn on location and try again near the kiosk.',
                      ),
                    ],
                  ),
                ),
              ],
            ),
            action: SnackBarAction(
              label: 'Retry',
              onPressed: () => unawaited(_findKioskCoordinates(profile)),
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
  Widget build(BuildContext context) => FutureBuilder<PromoterProfile>(
    future: widget.profile,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Card(
          child: Padding(
            padding: EdgeInsets.all(14),
            child: LoackerLocationRow(
              icon: Icons.location_on_outlined,
              label: 'Working location',
              value: 'Unavailable',
            ),
          ),
        );
      }
      if (!snapshot.hasData) {
        return const SizedBox(
          height: 150,
          child: Center(child: LinearProgressIndicator()),
        );
      }
      final profile = snapshot.data!;
      final targetSet =
          !profile.hasGeofence &&
          _targetLocation?['locationId'] == profile.locationId;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoackerGreeting(
            name: profile.fullName,
            kiosk: profile.locationName ?? 'Kiosk',
            compact: widget.compact,
          ),
          Card(
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE4DEDC)),
            ),
            child: Padding(
              padding: EdgeInsets.all(widget.compact ? 8 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LoackerLocationRow(
                    icon: Icons.location_on_outlined,
                    label: 'Working Location',
                    value: profile.locationName ?? 'No kiosk assigned',
                    trailing: IconButton(
                      tooltip:
                          _findingCoordinates
                              ? 'Finding coordinates...'
                              : profile.hasGeofence
                              ? 'Find kiosk coordinates'
                              : targetSet
                              ? 'Update kiosk coordinates'
                              : 'Set kiosk coordinates',
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: const EdgeInsets.all(6),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed:
                          _findingCoordinates
                              ? null
                              : () => _findKioskCoordinates(profile),
                      icon:
                          _findingCoordinates
                              ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                              : const Icon(
                                Icons.my_location,
                                size: 20,
                                color: loackerRed,
                              ),
                    ),
                  ),
                  SizedBox(height: widget.compact ? 6 : 13),
                  LoackerLocationRow(
                    icon: Icons.calendar_today_outlined,
                    label: 'Shift',
                    value: _shiftLabel(profile),
                  ),
                  SizedBox(height: widget.compact ? 6 : 12),
                  _yourLocation(profile),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  String _shiftLabel(PromoterProfile profile) {
    String? formatTime(String? input) {
      if (input == null) return null;
      final parts = input.split(':');
      final hour = int.tryParse(parts.first);
      final minute = parts.length > 1 ? int.tryParse(parts[1]) : null;
      if (hour == null || minute == null) return input;
      return DateFormat('hh:mm a').format(DateTime(2000, 1, 1, hour, minute));
    }

    final start = formatTime(profile.shiftStartsAt);
    final end = formatTime(profile.shiftEndsAt);
    if (start == null || end == null) {
      return profile.shiftName ?? 'No shift assigned';
    }
    return '$start \u2013 $end';
  }

  Widget _yourLocation(PromoterProfile profile) {
    if (!profile.trackingAuthorized || !profile.hasLocationAndShift) {
      return LoackerLocationStatus(
        compact: widget.compact,
        label: 'Available during your assigned shift',
      );
    }
    if (_currentPosition == null) {
      return LoackerLocationStatus(
        compact: widget.compact,
        label: 'Checking current location...',
      );
    }
    return FutureBuilder<Position?>(
      future: _currentPosition,
      builder: (context, snapshot) {
        final position = snapshot.data;
        if (snapshot.hasError) {
          return LoackerLocationStatus(
            compact: widget.compact,
            label: 'Current location unavailable',
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return LoackerLocationStatus(
            compact: widget.compact,
            label: 'Checking current location...',
          );
        }
        if (position == null) {
          return LoackerLocationStatus(
            compact: widget.compact,
            label: 'Enable precise GPS access',
          );
        }
        final targetMatches =
            _targetLocation?['locationId'] == profile.locationId;
        final latitude =
            profile.latitude ??
            (targetMatches
                ? (_targetLocation?['latitude'] as num?)?.toDouble()
                : null);
        final longitude =
            profile.longitude ??
            (targetMatches
                ? (_targetLocation?['longitude'] as num?)?.toDouble()
                : null);
        final coordinates =
            '${position.latitude.toStringAsFixed(5)}, '
            '${position.longitude.toStringAsFixed(5)}';
        if (latitude == null || longitude == null) {
          return LoackerLocationStatus(
            compact: widget.compact,
            label: coordinates,
          );
        }
        final inRange =
            Geolocator.distanceBetween(
              latitude,
              longitude,
              position.latitude,
              position.longitude,
            ) <=
            profile.geofenceRadiusMeters;
        return Tooltip(
          message: coordinates,
          child: LoackerLocationStatus(
            compact: widget.compact,
            label: inRange ? 'You are in range' : 'You are out of range',
            inRange: inRange,
          ),
        );
      },
    );
  }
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
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxHeight < 76;
        return Card(
          color: const Color(0xFFFFE7E0),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: compact ? 8 : 12,
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  child: const KioskIcon('cart', size: 34, color: loackerRed),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Today's Sales",
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        money.format(summary.todayRevenue),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 22 : 25,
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
      },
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
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_outlined, size: 22),
          const SizedBox(width: 10),
          const Expanded(
            child: Tooltip(
              message: 'Could not reach the service. Check your connection.',
              child: Text(
                'Could not reach the service. Check your connection.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Try again',
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
    ),
  );
}
