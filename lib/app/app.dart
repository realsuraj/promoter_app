// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../core/widgets/loacker_brand.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../core/network/api_client.dart';
import '../core/security/token_store.dart';
import '../core/updates/app_update_dialog.dart';
import '../core/updates/app_version.dart';
import '../core/updates/github_app_updates.dart';
import '../features/attendance/data/attendance_tracking_service.dart';
import '../features/authentication/data/offline_access_service.dart';
import '../features/authentication/data/repositories/auth_repository_impl.dart';
import '../features/authentication/presentation/bloc/auth_cubit.dart';
import '../features/authentication/presentation/login_screen.dart';
import '../features/authentication/presentation/offline_access_dialog.dart';
import '../features/authentication/presentation/password_change_screen.dart';
import '../features/sales/presentation/sales_screen.dart';
import '../features/sales/presentation/sales_history_screen.dart';
import '../features/sales/presentation/products_screen.dart';
import '../features/inventory/presentation/inventory_screen.dart';
import '../features/profile/presentation/profile_screen.dart';
import '../features/navigation/promoter_navigation.dart';
import '../features/trackers/tracker_screen.dart';
import '../features/authentication/presentation/employee_screen.dart';

const _navy = Color(0xFF192134);
const _blue = Color(0xFFC91622);
const _lightBlue = Color(0xFFFFE5E0);
const _text = Color(0xFF192134);
const _border = Color(0xFFEADBD5);

class PromoterApp extends StatefulWidget {
  const PromoterApp({super.key});
  @override
  State<PromoterApp> createState() => _PromoterAppState();
}

class _PromoterAppState extends State<PromoterApp> {
  late final GoRouter _router;
  late final _UpdateBackButtonDispatcher _backButtonDispatcher;
  late final AuthCubit _authCubit;
  late final StreamSubscription<AuthState> _authSubscription;
  StreamSubscription<List<SharedMediaFile>>? _shareSubscription;
  Timer? _updateCheckTimer;
  SharedMediaFile? _pendingSharedFile;
  bool _handlingSharedFile = false;
  late final GitHubAppUpdates? _updates;
  late final Future<AppVersion?> _installedVersion;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  AppLifecycleListener? _updateLifecycle;
  DateTime? _lastUpdateCheck;
  ({AndroidAppRelease release, AppVersion? installed})? _pendingUpdate;
  bool _reportedInstalledUpdate = false;
  bool _checkingForUpdate = false;
  bool _manualVersionCheck = false;

  @override
  void initState() {
    super.initState();
    _updates = Platform.isAndroid ? GitHubAppUpdates() : null;
    _installedVersion = AppVersion.installed();
    _backButtonDispatcher = _UpdateBackButtonDispatcher(
      () => _pendingUpdate != null,
    );
    _authCubit = AuthCubit(
      AuthRepositoryImpl(
        api: context.read<ApiClient>(),
        tokens: context.read<TokenStore>(),
        offlineAccess: context.read<OfflineAccessService>(),
        attendance: context.read<AttendanceTrackingService>(),
      ),
    );
    final tokens = context.read<TokenStore>();
    unawaited(_authCubit.restoreSession());
    _router = GoRouter(
      initialLocation: '/',
      redirect: (context, state) async {
        final auth = _authCubit.state;
        final location = state.matchedLocation;
        if (auth.isLoading && location == '/login') return null;
        if (auth.status == AuthStatus.initial || auth.isLoading) {
          return location == '/' ? null : '/';
        }
        if (!auth.isAuthenticated) {
          return location == '/login' ? null : '/login';
        }
        final offlineSession = await tokens.isOfflineSession();
        if (offlineSession && location == '/login') return '/sales';
        if (auth.requiresPasswordChange) {
          return location == '/change-password' ? null : '/change-password';
        }
        final role = await tokens.role();
        if (const {
          'PROMOTER_MANAGER',
          'INVENTORY_MANAGER',
          'ASM',
          'HO',
          'BRAND_MANAGER',
          'ADMIN',
          'SUPER_ADMIN',
        }.contains(role)) {
          return location == '/trackers' ? null : '/trackers';
        }
        if (role != 'PROMOTER')
          return location == '/employee' ? null : '/employee';
        if (location == '/trackers' || location == '/employee') return '/sales';
        if (location == '/change-password' ||
            location == '/' ||
            location == '/login') {
          return '/sales';
        }
        return null;
      },
      routes: [
        GoRoute(path: '/', builder: (context, state) => const LoackerSplash()),
        GoRoute(
          path: '/login',
          builder: (context, state) => const LoginScreen(),
        ),
        GoRoute(
          path: '/change-password',
          builder: (context, state) => const PasswordChangeScreen(),
        ),
        GoRoute(
          path: '/trackers',
          builder: (context, state) => const TrackerScreen(),
        ),
        GoRoute(
          path: '/employee',
          builder: (context, state) => const EmployeeScreen(),
        ),
        StatefulShellRoute.indexedStack(
          builder:
              (context, state, navigationShell) =>
                  PromoterNavigation(navigationShell: navigationShell),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/sales',
                  builder: (context, state) => const SalesScreen(),
                ),
                GoRoute(
                  path: '/history',
                  builder: (context, state) => const SalesHistoryScreen(),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/inventory',
                  builder: (context, state) => const InventoryScreen(),
                  routes: [
                    GoRoute(
                      path: 'products',
                      builder: (context, state) => const ProductsScreen(),
                    ),
                    GoRoute(
                      path: 'edit',
                      builder:
                          (context, state) => InventoryScreen(
                            productId: state.uri.queryParameters['product'],
                          ),
                    ),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/back-office',
                  builder:
                      (context, state) =>
                          const InventoryScreen(backOffice: true),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/profile',
                  builder:
                      (context, state) => ProfileScreen(
                        installedVersion: _installedVersion,
                        onCheckForUpdates:
                            _updates == null
                                ? null
                                : () => _checkForUpdates(manual: true),
                      ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    _authSubscription = _authCubit.stream.listen((_) {
      _router.refresh();
      unawaited(_processPendingSharedFile());
    });
    _shareSubscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      _handleSharedFiles,
    );
    unawaited(
      ReceiveSharingIntent.instance
          .getInitialMedia()
          .then(_handleSharedFiles)
          .catchError((Object _) {}),
    );
    if (_updates != null) {
      _updateLifecycle = AppLifecycleListener(onResume: _checkForUpdates);
      _updateCheckTimer = Timer.periodic(const Duration(minutes: 30), (_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          _checkForUpdates();
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdates());
    }
  }

  @override
  void dispose() {
    _updateLifecycle?.dispose();
    _updateCheckTimer?.cancel();
    _updates?.close();
    _authSubscription.cancel();
    _shareSubscription?.cancel();
    _authCubit.close();
    _router.dispose();
    super.dispose();
  }

  Future<void> _checkForUpdates({bool manual = false}) async {
    final updates = _updates;
    if (!mounted || updates == null || _pendingUpdate != null) return;
    if (manual) _manualVersionCheck = true;
    if (_checkingForUpdate) return;
    final now = DateTime.now();
    final lastCheck = _lastUpdateCheck;
    if (!manual &&
        lastCheck != null &&
        now.difference(lastCheck) < const Duration(minutes: 30)) {
      return;
    }
    _lastUpdateCheck = now;
    _checkingForUpdate = true;
    AppVersion? installed;
    try {
      if (!_reportedInstalledUpdate) {
        _reportedInstalledUpdate = true;
        await _reportInstalledUpdate(updates);
      }
      installed = await _installedVersion;
      final build = int.tryParse(installed?.build ?? '');
      if (build == null) {
        throw StateError('Installed Android build is unavailable');
      }
      final release = await updates.check(build);
      if (!mounted) return;
      if (release.build > build) {
        setState(
          () => _pendingUpdate = (release: release, installed: installed),
        );
      } else {
        if (_manualVersionCheck) {
          await _showVersionStatus(
            installed: installed,
            latest: release.appVersion,
          );
        }
      }
    } catch (_) {
      if (mounted && _manualVersionCheck) {
        await _showVersionStatus(
          installed: installed ?? await _installedVersion,
        );
      }
    } finally {
      _checkingForUpdate = false;
      _manualVersionCheck = false;
    }
  }

  Future<void> _showVersionStatus({
    AppVersion? installed,
    AppVersion? latest,
  }) async {
    if (!mounted) return;
    final dialogContext = _router.routerDelegate.navigatorKey.currentContext;
    if (dialogContext == null) return;
    await showDialog<void>(
      context: dialogContext,
      builder:
          (context) => AlertDialog(
            title: const Text('App updates'),
            content: Text(
              'Installed version: ${installed?.label ?? 'Unavailable'}\n'
              'Latest Android version: ${latest?.label ?? 'Could not check'}\n\n'
              '${latest == null ? 'Try checking again.' : 'No newer update is available.'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
    );
  }

  Future<void> _reportInstalledUpdate(GitHubAppUpdates updates) async {
    final version = await updates.takeInstalledUpdate();
    if (mounted && version != null) {
      _messenger.currentState?.showSnackBar(
        SnackBar(content: Text('Updated to version $version.')),
      );
    }
  }

  void _handleSharedFiles(List<SharedMediaFile> files) {
    if (!mounted || _pendingSharedFile != null || _handlingSharedFile) return;
    final shared =
        files.where((file) {
          final path = file.path.toLowerCase();
          return path.endsWith('.csv');
        }).firstOrNull;
    if (shared == null) return;
    _pendingSharedFile = shared;
    unawaited(_processPendingSharedFile());
  }

  Future<void> _processPendingSharedFile() async {
    final auth = _authCubit.state;
    final shared = _pendingSharedFile;
    if (!mounted ||
        shared == null ||
        _handlingSharedFile ||
        auth.isLoading ||
        auth.status == AuthStatus.initial) {
      return;
    }
    final dialogContext = _router.routerDelegate.navigatorKey.currentContext;
    if (dialogContext == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_processPendingSharedFile());
      });
      return;
    }

    _handlingSharedFile = true;
    _pendingSharedFile = null;
    try {
      if (auth.isAuthenticated) {
        await showDialog<void>(
          context: dialogContext,
          builder:
              (dialogContext) => AlertDialog(
                title: const Text('Already logged in'),
                content: const Text(
                  'You are already logged in. Sign out before using a shared access file.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('OK'),
                  ),
                ],
              ),
        );
      } else {
        final bytes = await File(shared.path).readAsBytes();
        if (!mounted) return;
        await showDialog<void>(
          context: dialogContext,
          barrierDismissible: false,
          builder:
              (_) => OfflineAccessDialog(
                initialFile: Uint8List.fromList(bytes),
                initialFileName: shared.path.split(Platform.pathSeparator).last,
              ),
        );
      }
      await ReceiveSharingIntent.instance.reset();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(dialogContext).showSnackBar(
          SnackBar(
            content: Text('Could not open the shared access file: $error'),
          ),
        );
      }
    } finally {
      _handlingSharedFile = false;
    }
  }

  @override
  Widget build(BuildContext context) => BlocProvider.value(
    value: _authCubit,
    child: MaterialApp.router(
      title: 'UDI Emp',
      scaffoldMessengerKey: _messenger,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Roboto',
        scaffoldBackgroundColor: Colors.white,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _blue,
          primary: _blue,
          surface: Colors.white,
        ).copyWith(onSurface: _text),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFFFFF7F5),
          elevation: 4,
          insetPadding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _border),
          ),
          contentTextStyle: const TextStyle(
            color: _text,
            fontFamily: 'Roboto',
            fontSize: 14,
            height: 1.4,
          ),
          actionTextColor: _blue,
          showCloseIcon: true,
          closeIconColor: _blue,
        ),
        textTheme: const TextTheme(
          titleLarge: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            color: _text,
          ),
          titleMedium: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: _text,
          ),
          bodyLarge: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w400,
            color: _text,
          ),
          bodyMedium: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: _text,
          ),
          bodySmall: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w400,
            color: Color(0xFF64748B),
          ),
          labelLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ).apply(fontFamily: 'Roboto'),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFC91622),
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w600,
            fontFamily: 'Roboto',
          ),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 2,
          shadowColor: const Color(0x180B3970),
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _border),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _blue, width: 1.5),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _blue, width: 1.5),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: _blue,
            foregroundColor: Colors.white,
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontWeight: FontWeight.w500,
              fontSize: 16,
              fontFamily: 'Roboto',
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: _blue,
            shape: const StadiumBorder(),
            side: const BorderSide(color: _blue),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Colors.white,
          indicatorColor: _lightBlue,
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 12,
              fontWeight:
                  states.contains(WidgetState.selected)
                      ? FontWeight.w700
                      : FontWeight.w500,
              color: states.contains(WidgetState.selected) ? _navy : _text,
            ),
          ),
        ),
      ),
      routeInformationProvider: _router.routeInformationProvider,
      routeInformationParser: _router.routeInformationParser,
      routerDelegate: _router.routerDelegate,
      backButtonDispatcher: _backButtonDispatcher,
      builder:
          (context, child) => AppUpdateOverlay(
            child: child!,
            dialog: switch (_pendingUpdate) {
              final update? => AppUpdateDialog(
                updates: _updates!,
                release: update.release,
                installedVersion: update.installed,
              ),
              null => null,
            },
          ),
    ),
  );
}

class _UpdateBackButtonDispatcher extends RootBackButtonDispatcher {
  _UpdateBackButtonDispatcher(this.updateRequired);

  final bool Function() updateRequired;

  @override
  Future<bool> didPopRoute() async =>
      updateRequired() || await super.didPopRoute();
}
