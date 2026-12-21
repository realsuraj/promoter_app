import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/network/api_client.dart';
import 'core/security/token_store.dart';
import 'features/attendance/data/attendance_tracking_service.dart';
import 'features/authentication/data/offline_access_service.dart';
import 'features/inventory/data/inventory_sync.dart';
import 'features/sales/data/sales_orders.dart';
import 'features/sales/presentation/products_revision.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final file in [
      'LICENSE',
      'NOTICE-SOURCES.txt',
      'NOTICE-4-72-Clausula-Licencia-Abierta.txt',
      'NOTICE-pc_rebuild_7-distribution-notices.txt',
      'NOTICE-Posti-postal-code-terms.txt',
      'NOTICE-Unicode-3.0.txt',
    ]) {
      yield LicenseEntryWithLineBreaks([
        'Country State City data',
      ], await rootBundle.loadString('assets/india_locations/$file'));
    }
  });
  final dependencies = AppDependencies();
  runApp(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<TokenStore>.value(value: dependencies.tokenStore),
        RepositoryProvider<ApiClient>.value(value: dependencies.apiClient),
        RepositoryProvider<SalesOrders>.value(value: dependencies.salesOrders),
        RepositoryProvider<InventorySync>.value(
          value: dependencies.inventorySync,
        ),
        RepositoryProvider<OfflineAccessService>.value(
          value: dependencies.offlineAccessService,
        ),
        RepositoryProvider<AttendanceTrackingService>.value(
          value: dependencies.attendanceTrackingService,
        ),
        RepositoryProvider<ProductsRevisionCubit>.value(
          value: dependencies.productsRevision,
        ),
      ],
      child: _DependenciesLifecycle(
        dependencies: dependencies,
        child: const PromoterApp(),
      ),
    ),
  );
}

class _DependenciesLifecycle extends StatefulWidget {
  const _DependenciesLifecycle({
    required this.dependencies,
    required this.child,
  });
  final AppDependencies dependencies;
  final Widget child;
  @override
  State<_DependenciesLifecycle> createState() => _DependenciesLifecycleState();
}

class _DependenciesLifecycleState extends State<_DependenciesLifecycle> {
  @override
  void dispose() {
    widget.dependencies.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
