import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../sales/domain/promoter_models.dart';

Future<PromoterProfile?> showEditProfileDialog(
  BuildContext context,
  Map profile,
  Future<PromoterProfile> Function({
    required String fullName,
    required String mobile,
    required String email,
  })
  save,
) {
  final form = GlobalKey<FormState>();
  var name = '';
  var mobile = '';
  var email = '';
  var saving = false;
  String? error;
  return showDialog<PromoterProfile>(
    context: context,
    barrierDismissible: false,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, setState) => PopScope(
                canPop: !saving,
                child: AlertDialog(
                  title: const Text('Edit profile'),
                  scrollable: true,
                  content: Form(
                    key: form,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextFormField(
                          initialValue: profile['fullName']?.toString(),
                          decoration: const InputDecoration(
                            labelText: 'Full name',
                          ),
                          enabled: !saving,
                          textCapitalization: TextCapitalization.words,
                          maxLength: 160,
                          validator:
                              (value) =>
                                  (value ?? '').trim().isEmpty
                                      ? 'Enter your full name.'
                                      : null,
                          onSaved: (value) => name = (value ?? '').trim(),
                        ),
                        TextFormField(
                          initialValue: profile['mobile']?.toString(),
                          decoration: const InputDecoration(
                            labelText: 'Mobile',
                          ),
                          enabled: !saving,
                          keyboardType: TextInputType.phone,
                          maxLength: 40,
                          onSaved: (value) => mobile = (value ?? '').trim(),
                        ),
                        TextFormField(
                          initialValue: profile['email']?.toString(),
                          decoration: const InputDecoration(labelText: 'Email'),
                          enabled: !saving,
                          keyboardType: TextInputType.emailAddress,
                          maxLength: 160,
                          validator: (value) {
                            final address = (value ?? '').trim();
                            return address.isEmpty ||
                                    RegExp(
                                      r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                    ).hasMatch(address)
                                ? null
                                : 'Enter a valid email address.';
                          },
                          onSaved: (value) => email = (value ?? '').trim(),
                        ),
                        if (error != null)
                          Text(
                            error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: saving ? null : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed:
                          saving
                              ? null
                              : () async {
                                if (!form.currentState!.validate()) return;
                                form.currentState!.save();
                                setState(() {
                                  saving = true;
                                  error = null;
                                });
                                try {
                                  final updated = await save(
                                    fullName: name,
                                    mobile: mobile,
                                    email: email,
                                  );
                                  if (context.mounted)
                                    Navigator.pop(context, updated);
                                } catch (failure) {
                                  if (!context.mounted) return;
                                  final data =
                                      failure is DioException
                                          ? failure.response?.data
                                          : null;
                                  final message =
                                      data is Map ? data['message'] : null;
                                  setState(() {
                                    saving = false;
                                    error =
                                        message is String && message.isNotEmpty
                                            ? message
                                            : 'Could not save your profile. Try again.';
                                  });
                                }
                              },
                      child: Text(saving ? 'Saving…' : 'Save'),
                    ),
                  ],
                ),
              ),
        ),
  );
}
