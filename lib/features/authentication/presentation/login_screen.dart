import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../../../core/security/token_store.dart';
import '../../../core/widgets/kiosk_icon.dart';
import '../../../core/widgets/loacker_brand.dart';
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

  static const _blue = Color(0xFFC91622);
  static const _muted = Color(0xFF64748B);

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthCubit>().state;
    final error =
        auth.status == AuthStatus.failure ? _message(auth.error) : null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: const Color(0xFFA90615),
        systemNavigationBarColor: const Color(0xFFF6E1C4),
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: loackerPaper,
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFA90615), Color(0xFFF6E1C4)],
            ),
          ),
          child: GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            child: SafeArea(
              child: ColoredBox(
                color: loackerPaper,
                child: LoackerLoginLayout(
                  form: _signInForm(
                    auth.isLoading,
                    error,
                    compact:
                        MediaQuery.sizeOf(context).height -
                            MediaQuery.viewInsetsOf(context).bottom <
                        700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _signInForm(
    bool loading,
    String? error, {
    required bool compact,
  }) => AutofillGroup(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _login,
          enabled: !loading,
          autofillHints: const [AutofillHints.username],
          textInputAction: TextInputAction.next,
          autocorrect: false,
          decoration: _inputDecoration(
            hint: 'Employee ID or mobile',
            icon: 'employee',
          ),
        ),
        SizedBox(height: compact ? 8 : 14),
        TextField(
          controller: _password,
          enabled: !loading,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          obscureText: !_showPassword,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _submit(loading),
          decoration: _inputDecoration(hint: 'Password', icon: 'lock').copyWith(
            suffixIcon: IconButton(
              tooltip: _showPassword ? 'Hide password' : 'Show password',
              onPressed: () => setState(() => _showPassword = !_showPassword),
              icon: KioskIcon(
                _showPassword ? 'eye_off' : 'eye',
                size: 19,
                color: _muted,
              ),
            ),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ],
        SizedBox(height: compact ? 14 : 26),
        SizedBox(
          height: 48,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: loackerRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              textStyle: const TextStyle(
                fontFamily: 'Roboto',
                fontSize: 17,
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
                    : const Stack(
                      alignment: Alignment.center,
                      children: [
                        Center(child: Text('Login')),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Icon(Icons.arrow_forward_rounded, size: 22),
                        ),
                      ],
                    ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: loackerRed,
                  textStyle: const TextStyle(
                    fontFamily: 'Roboto',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed:
                    loading
                        ? null
                        : () => showDialog<void>(
                          context: context,
                          builder: (_) => const OfflineAccessDialog(),
                        ),
                icon: const KioskIcon('offline', size: 17, color: loackerRed),
                label: const Text('Offline Access'),
              ),
            ),
            if (_backendDisabled)
              IconButton(
                tooltip: 'Backend disabled',
                icon: const Icon(Icons.info_outline, size: 18, color: _muted),
                onPressed: loading ? null : _showBackendSetting,
              ),
          ],
        ),
      ],
    ),
  );

  Future<void> _showBackendSetting() => showDialog<void>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          title: const Text('Backend disabled'),
          content: const Text('Enable it to sign in online.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () async {
                await context.read<TokenStore>().setBackendDisabled(false);
                if (mounted) setState(() => _backendDisabled = false);
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              },
              child: const Text('Enable'),
            ),
          ],
        ),
  );

  InputDecoration _inputDecoration({
    required String hint,
    required String icon,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFFDCE4EF)),
    );
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 13, color: _muted),
      filled: true,
      fillColor: const Color(0xFFFCFCFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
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
