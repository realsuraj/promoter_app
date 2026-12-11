import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../../../core/security/token_store.dart';
import '../../../core/widgets/kiosk_icon.dart';
import 'bloc/auth_cubit.dart';
import 'offline_access_dialog.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _showPassword = false;
  bool _backendDisabled = false;
  StreamSubscription<List<SharedMediaFile>>? _shareSubscription;
  bool _handlingSharedFile = false;

  @override
  void initState() {
    super.initState();
    _loadBackendSetting();
    _shareSubscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      _handleSharedFiles,
    );
    unawaited(
      ReceiveSharingIntent.instance
          .getInitialMedia()
          .then(_handleSharedFiles)
          .catchError((Object _) {}),
    );
  }

  Future<void> _loadBackendSetting() async {
    final disabled = await context.read<TokenStore>().isBackendDisabled();
    if (mounted) setState(() => _backendDisabled = disabled);
  }

  @override
  void dispose() {
    _shareSubscription?.cancel();
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _handleSharedFiles(List<SharedMediaFile> files) async {
    if (_handlingSharedFile || !mounted) return;
    final shared =
        files.where((file) {
          final name = file.path.toLowerCase();
          return name.endsWith('.csv');
        }).firstOrNull;
    if (shared == null) return;
    _handlingSharedFile = true;
    try {
      final bytes = await File(shared.path).readAsBytes();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder:
            (_) => OfflineAccessDialog(
              initialFile: Uint8List.fromList(bytes),
              initialFileName: shared.path.split(Platform.pathSeparator).last,
            ),
      );
      await ReceiveSharingIntent.instance.reset();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open the shared access file: $error'),
          ),
        );
      }
    } finally {
      _handlingSharedFile = false;
    }
  }

  static const _navy = Color(0xFF103661);
  static const _blue = Color(0xFF1157B1);
  static const _muted = Color(0xFF64748B);

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthCubit>().state;
    final loading = auth.isLoading;
    final error =
        auth.status == AuthStatus.failure ? _message(auth.error) : null;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final shortScreen = MediaQuery.sizeOf(context).height < 740;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: _navy,
        systemNavigationBarColor: const Color(0xFFF5F8FD),
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFFF5F8FD),
        body: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          child: Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: keyboardOpen || shortScreen ? 108 : 154,
                child: SvgPicture.asset(
                  'assets/backgrounds/login_header_wave.svg',
                  fit: BoxFit.fill,
                  excludeFromSemantics: true,
                ),
              ),
              if (!keyboardOpen)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  height: 40,
                  child: SvgPicture.asset(
                    'assets/backgrounds/login_footer_wave.svg',
                    fit: BoxFit.fill,
                    excludeFromSemantics: true,
                  ),
                ),
              SafeArea(
                child: Column(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final compact = constraints.maxHeight < 700;
                          final showIllustration =
                              !keyboardOpen && constraints.maxHeight >= 620;
                          return SingleChildScrollView(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: (constraints.maxHeight - 36).clamp(
                                  0.0,
                                  double.infinity,
                                ),
                              ),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 420,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (showIllustration) ...[
                                        Image.asset(
                                          'assets/illustrations/kiosk_store.png',
                                          height: compact ? 100 : 152,
                                          fit: BoxFit.contain,
                                          excludeFromSemantics: true,
                                        ),
                                        SizedBox(height: compact ? 8 : 16),
                                      ],
                                      Text(
                                        'Welcome back',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: keyboardOpen ? 24 : 28,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.6,
                                          color: _navy,
                                        ),
                                      ),
                                      if (!keyboardOpen &&
                                          constraints.maxHeight >= 500) ...[
                                        const SizedBox(height: 6),
                                        const Text(
                                          'Sign in to record orders and track your performance.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 14,
                                            height: 1.45,
                                            color: _muted,
                                          ),
                                        ),
                                      ],
                                      SizedBox(height: compact ? 18 : 24),
                                      _signInForm(loading, error),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _signInForm(bool loading, String? error) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: const Color(0xFFE3EAF4)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0A103661),
          blurRadius: 28,
          offset: Offset(0, 10),
        ),
      ],
    ),
    child: AutofillGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_backendDisabled) ...[
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Backend disabled'),
              subtitle: const Text('Enable it to sign in online.'),
              value: false,
              onChanged: (enabled) async {
                await context.read<TokenStore>().setBackendDisabled(!enabled);
                if (mounted) setState(() => _backendDisabled = !enabled);
              },
            ),
            const SizedBox(height: 12),
          ],
          _fieldLabel('Employee ID or mobile'),
          const SizedBox(height: 8),
          TextField(
            controller: _login,
            enabled: !loading,
            autofillHints: const [AutofillHints.username],
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: _inputDecoration(
              hint: 'Enter employee ID or mobile',
              icon: 'employee',
            ),
          ),
          const SizedBox(height: 18),
          _fieldLabel('Password'),
          const SizedBox(height: 8),
          TextField(
            controller: _password,
            enabled: !loading,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            obscureText: !_showPassword,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _submit(loading),
            decoration: _inputDecoration(
              hint: 'Enter password',
              icon: 'lock',
            ).copyWith(
              suffixIcon: IconButton(
                tooltip: _showPassword ? 'Hide password' : 'Show password',
                onPressed: () => setState(() => _showPassword = !_showPassword),
                icon: KioskIcon(
                  _showPassword ? 'eye_off' : 'eye',
                  size: 20,
                  color: _muted,
                ),
              ),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  error,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 22),
          SizedBox(
            height: 52,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _blue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: loading ? null : () => _submit(false),
              child:
                  loading
                      ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                          semanticsLabel: 'Signing in',
                        ),
                      )
                      : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text('Sign In'),
                          SizedBox(width: 10),
                          Icon(Icons.arrow_forward_rounded, size: 20),
                        ],
                      ),
            ),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: _muted),
            onPressed:
                loading
                    ? null
                    : () => showDialog<void>(
                      context: context,
                      builder: (_) => const OfflineAccessDialog(),
                    ),
            icon: const KioskIcon('offline', size: 18, color: _muted),
            label: const Text('Offline Access'),
          ),
        ],
      ),
    ),
  );

  Widget _fieldLabel(String label) => Text(
    label,
    style: const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: _navy,
    ),
  );
  InputDecoration _inputDecoration({
    required String hint,
    required String icon,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFDCE4EF)),
    );
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 13, color: _muted),
      filled: true,
      fillColor: const Color(0xFFF8FAFD),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      prefixIcon: Padding(
        padding: const EdgeInsets.all(14),
        child: KioskIcon(icon, size: 20, color: _muted),
      ),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: _blue, width: 1.5),
      ),
    );
  }

  Future<void> _submit(bool loading) async {
    if (loading) return;
    final login = _login.text.trim();
    if (login.isEmpty || _password.text.isEmpty) return;
    await context.read<AuthCubit>().login(login, _password.text);
  }

  String _message(Object? error) {
    if (error is DioException && error.response?.statusCode == 401)
      return 'Sign in details were not accepted.';
    if (error is DioException)
      return 'Could not reach the service. Check your connection and try again.';
    return 'Sign in failed. Please try again.';
  }
}
