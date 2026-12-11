import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'bloc/auth_cubit.dart';

class OfflineAccessDialog extends StatefulWidget {
  const OfflineAccessDialog({
    super.key,
    this.initialFile,
    this.initialFileName,
  });
  final Uint8List? initialFile;
  final String? initialFileName;
  @override
  State<OfflineAccessDialog> createState() => _OfflineAccessDialogState();
}

class _OfflineAccessDialogState extends State<OfflineAccessDialog> {
  final _password = TextEditingController();
  Uint8List? _file;
  String? _filename;
  String? _error;
  bool _working = false;
  bool _showPassword = false;

  @override
  void initState() {
    super.initState();
    _file = widget.initialFile;
    _filename = widget.initialFileName;
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final selection = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );
      if (selection.isEmpty) return;
      final selected = selection.single;
      final size = await selected.length();
      if (size != null && size > 10 * 1024 * 1024)
        throw StateError('Choose an access file smaller than 10 MB.');
      final bytes = await selected.readAsBytes();
      if (bytes.length > 10 * 1024 * 1024)
        throw StateError('Choose an access file smaller than 10 MB.');
      if (bytes.isEmpty)
        throw StateError('The selected file could not be read.');
      if (mounted)
        setState(() {
          _file = bytes;
          _filename = selected.name;
          _password.clear();
        });
    } catch (error) {
      if (mounted)
        setState(
          () => _error = error.toString().replaceFirst('Bad state: ', ''),
        );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _submit() async {
    if (_working) return;
    if (_file == null || _password.text.isEmpty) {
      setState(
        () =>
            _error =
                'Import your administrator’s candidate CSV and enter its password.',
      );
      return;
    }
    final auth = context.read<AuthCubit>();
    setState(() {
      _working = true;
      _error = null;
    });
    await auth.loginWithAccessFile(_file!, _password.text);
    if (!mounted) return;
    if (auth.state.isAuthenticated) {
      if (ModalRoute.of(context)?.isCurrent == true)
        Navigator.of(context).pop();
    } else {
      setState(() {
        _working = false;
        _error = auth.state.error.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    title: const Text('Offline Access'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Use the candidate CSV and password supplied by your administrator.',
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
              ),
              onPressed: _working ? null : _pick,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text(
                'Import candidate CSV',
                textAlign: TextAlign.center,
              ),
            ),
            if (_filename != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _filename!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              controller: _password,
              enabled: !_working,
              obscureText: !_showPassword,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'File password',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip:
                      _showPassword
                          ? 'Hide file password'
                          : 'Show file password',
                  onPressed:
                      () => setState(() => _showPassword = !_showPassword),
                  icon: Icon(
                    _showPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _working ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _working ? null : _submit,
        child:
            _working
                ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
                : const Text('Continue offline'),
      ),
    ],
  );
}
