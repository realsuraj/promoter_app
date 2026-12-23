import 'dart:async';

import 'package:dio/dio.dart';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../sales/data/offline_sales_queue.dart';
import '../domain/inventory.dart';
import 'inventory_counts.dart';

typedef InventoryState =
    ({
      InventorySnapshot? snapshot,
      List<InventoryCount> entries,
      Map<String, String> imageUrls,
      bool online,
      String? error,
    });

class InventorySync {
  InventorySync({
    required this.queue,
    required this.api,
    required this.tokens,
    required this.onKioskStockChanged,
  });

  static const _snapshotKey = 'inventory_balances';
  final Future<OfflineSalesQueue> queue;
  final ApiClient api;
  final TokenStore tokens;
  final void Function() onKioskStockChanged;
  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;
  Future<void>? _running;
  String? _onlineOwner;
  String? _errorOwner;
  String? _error;

  Future<String?> _owner() async {
    if (await tokens.isOfflineSession()) return null;
    return tokens.userId();
  }

  Future<InventoryState> read() async {
    final owner = await _owner();
    if (owner == null) {
      return (
        snapshot: null,
        entries: const <InventoryCount>[],
        imageUrls: const <String, String>{},
        online: false,
        error: 'Sign in online to view and submit inventory counts.',
      );
    }
    final storage = await queue;
    final cached = await storage.readSnapshot(owner, _snapshotKey);
    final catalog =
        cached == null
            ? const <Map<String, Object?>>[]
            : await storage.products(owner);
    return (
      snapshot:
          cached is Map<String, dynamic>
              ? InventorySnapshot.fromJson(cached)
              : null,
      entries: await storage.inventoryCounts.entries(owner),
      imageUrls: {
        for (final row in catalog)
          if (row['image_url'] case final String url)
            row['product_id'] as String: url,
      },
      online: _onlineOwner == owner,
      error: _errorOwner == owner ? _error : null,
    );
  }

  Future<void> stage(String owner, InventoryCount entry) =>
      stageCounts(owner, [entry]);

  Future<void> stageCounts(String owner, List<InventoryCount> entries) async {
    if (entries.isEmpty) return;
    if (await _owner() != owner)
      throw StateError('Your session changed. Reopen inventory.');
    final storage = await queue;
    final cached = await storage.readSnapshot(owner, _snapshotKey);
    if (cached is Map<String, dynamic> &&
        !InventorySnapshot.fromJson(cached).canUpdate) {
      throw StateError(
        'Inventory updates are locked until the next scheduled date.',
      );
    }
    if (entries.any((entry) => entry.balance == InventoryBalance.kiosk) &&
        (await storage.pending(owner)).isNotEmpty) {
      throw StateError('Sync pending sales before counting kiosk stock.');
    }
    if (entries.length == 1) {
      await storage.inventoryCounts.add(owner, entries.single);
    } else {
      await storage.inventoryCounts.addAll(owner, entries);
    }
    _notify();
  }

  Future<void> discardReview(String id) async {
    final owner = await _owner();
    if (owner == null) return;
    await (await queue).inventoryCounts.remove(owner, id, reviewOnly: true);
    _notify();
  }

  Future<void> synchronize({bool pendingOnly = false}) async {
    final running = _running;
    if (running != null) {
      await running;
      if (!pendingOnly) await synchronize(pendingOnly: true);
      return;
    }
    await (_running = _run(pendingOnly).whenComplete(() => _running = null));
  }

  Future<void> _run(bool pendingOnly) async {
    final owner = await _owner();
    if (owner == null || _changes.isClosed) return;
    final storage = await queue;
    final entries =
        (await storage.inventoryCounts.entries(
          owner,
        )).where((entry) => entry.review == null).toList();
    if (pendingOnly && entries.isEmpty) return;
    await _sync(owner, storage, entries);
  }

  Future<void> _sync(
    String owner,
    OfflineSalesQueue storage,
    List<InventoryCount> entries,
  ) async {
    final accepted = <InventoryCount>[];
    try {
      for (final entry in entries) {
        if (await _owner() != owner) return;
        if (entry.balance == InventoryBalance.kiosk &&
            (await storage.pending(owner)).isNotEmpty)
          continue;
        try {
          await api.saveInventoryCount(
            ownerId: owner,
            submissionId: entry.id,
            locationId: entry.locationId,
            product: entry.product,
            balance: entry.balance,
            count: entry.quantity,
          );
          accepted.add(entry);
        } on DioException catch (error) {
          if (!{400, 403, 404, 409, 422}.contains(error.response?.statusCode))
            rethrow;
          await storage.inventoryCounts.review(
            owner,
            entry.id,
            inventoryError(error),
          );
        }
      }
      if (await _owner() != owner) return;
      final snapshot = await api.getInventory(ownerId: owner);
      if (await _owner() != owner) return;
      // Keep acknowledged entries until the confirmed snapshot is stored. A retry
      // after a disconnect uses the same server idempotency key.
      await storage.saveSnapshot(owner, _snapshotKey, snapshot.toJson());
      for (final entry in accepted) {
        await storage.inventoryCounts.remove(owner, entry.id);
      }
      _onlineOwner = owner;
      _errorOwner = null;
      if (accepted.any((entry) => entry.balance == InventoryBalance.kiosk)) {
        await _refreshSalesCatalog(owner, storage);
      }
    } catch (error) {
      _onlineOwner = null;
      _errorOwner = owner;
      _error = inventoryError(error);
    } finally {
      _notify();
    }
  }

  Future<void> _refreshSalesCatalog(
    String owner,
    OfflineSalesQueue storage,
  ) async {
    try {
      if (await _owner() != owner) return;
      final products = await api.getProducts();
      if (await _owner() != owner) return;
      await storage.saveProducts(
        owner,
        products.map((product) => product.toCatalogJson()).toList(),
      );
      if (!_changes.isClosed) onKioskStockChanged();
    } catch (_) {
      // Sales can reload its catalog independently on the next online refresh.
    }
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void markOffline() {
    _onlineOwner = null;
    _notify();
  }

  Future<void> close() => _changes.close();
}

String inventoryError(Object error) {
  if (error is StateError) return error.message;
  if (error is DioException) {
    final body = error.response?.data;
    if (body is Map && body['message'] is String)
      return body['message'] as String;
    return 'Could not reach inventory. Check your connection and retry.';
  }
  return 'Could not open inventory. Try again.';
}
