import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:async';

import '../core/network/api_client.dart';
import '../core/security/token_store.dart';
import '../features/attendance/data/attendance_tracking_service.dart';
import '../features/authentication/data/offline_access_service.dart';
import '../features/inventory/data/inventory_sync.dart';
import '../features/sales/data/offline_sales_queue.dart';
import '../features/sales/data/sales_orders.dart';
import '../features/sales/presentation/products_revision.dart';

class AppDependencies {
  AppDependencies()
    : tokenStore = TokenStore(const FlutterSecureStorage()),
      productsRevision = ProductsRevisionCubit() {
    apiClient = ApiClient(tokenStore);
    offlineQueue = OfflineSalesQueue.open();
    inventorySync = InventorySync(
      queue: offlineQueue,
      api: apiClient,
      tokens: tokenStore,
      onKioskStockChanged: productsRevision.increment,
    );
    salesOrders = SalesOrders(
      queue: offlineQueue,
      api: apiClient,
      tokens: tokenStore,
    );
    offlineAccessService = OfflineAccessService(queue: offlineQueue);
    attendanceTrackingService = AttendanceTrackingService(
      api: apiClient,
      tokens: tokenStore,
      queue: offlineQueue,
    );
  }

  final TokenStore tokenStore;
  late final ApiClient apiClient;
  late final Future<OfflineSalesQueue> offlineQueue;
  late final InventorySync inventorySync;
  late final SalesOrders salesOrders;
  late final OfflineAccessService offlineAccessService;
  late final AttendanceTrackingService attendanceTrackingService;
  final ProductsRevisionCubit productsRevision;

  void dispose() {
    unawaited(attendanceTrackingService.stop(stopNative: false));
    unawaited(inventorySync.close());
    unawaited(productsRevision.close());
    unawaited(
      offlineQueue.then((queue) => queue.close()).catchError((Object _) {}),
    );
  }
}
