import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/offline_access_service.dart';
import '../../sales/presentation/products_revision.dart';

Future<bool> importAccessFileForOwner(
  BuildContext context, {
  required String ownerId,
}) async {
  final selection = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['kiosk'],
  );
  if (!context.mounted) return false;
  if (selection == null || selection.isEmpty) return false;

  final file = selection.single;
  final size = await file.length();
  if (size != null && size > 10 * 1024 * 1024) {
    throw StateError('Choose an access file smaller than 10 MB.');
  }
  final bytes = await file.readAsBytes();
  if (!context.mounted) return false;
  if (bytes.isEmpty) throw StateError('The selected file could not be read.');
  if (bytes.length > 10 * 1024 * 1024) {
    throw StateError('Choose an access file smaller than 10 MB.');
  }

  final password = await _askForPassword(context);
  if (!context.mounted) return false;
  if (password == null) return false;
  if (password.isEmpty) throw StateError('Enter the access-file password.');

  await context.read<OfflineAccessService>().importFile(
    bytes,
    password,
    expectedOwnerId: ownerId,
  );
  context.read<ProductsRevisionCubit>().increment();
  return true;
}

Future<String?> _askForPassword(BuildContext context) async {
  final controller = TextEditingController();
  try {
    return await showDialog<String>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Import access file'),
            content: TextField(
              controller: controller,
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'File password',
                border: OutlineInputBorder(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, controller.text),
                child: const Text('Import'),
              ),
            ],
          ),
    );
  } finally {
    controller.dispose();
  }
}
