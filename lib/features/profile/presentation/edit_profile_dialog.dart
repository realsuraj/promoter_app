import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../sales/domain/promoter_models.dart';
import '../../../core/widgets/loacker_page.dart';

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
                child: Dialog(
                  insetPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 24,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
                    child: Form(
                      key: form,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.center,
                            child: Container(
                              width: 42,
                              height: 4,
                              decoration: BoxDecoration(
                                color: const Color(0xFFE8E1E2),
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: loackerBlush,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Icon(
                                  Icons.person_outline_rounded,
                                  color: loackerAccent,
                                  size: 27,
                                ),
                              ),
                              const SizedBox(width: 13),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Edit profile',
                                      style: TextStyle(
                                        fontSize: 21,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -.4,
                                      ),
                                    ),
                                    SizedBox(height: 3),
                                    Text(
                                      'Update your contact details',
                                      style: TextStyle(
                                        color: Color(0xFF77717A),
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Close',
                                onPressed:
                                    saving
                                        ? null
                                        : () => Navigator.pop(context),
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          _ProfileInput(
                            initialValue: profile['fullName']?.toString() ?? '',
                            label: 'Full name',
                            icon: Icons.person_outline_rounded,
                            enabled: !saving,
                            capitalization: TextCapitalization.words,
                            maxLength: 160,
                            validator:
                                (value) =>
                                    (value ?? '').trim().isEmpty
                                        ? 'Enter your full name.'
                                        : null,
                            onSaved: (value) => name = (value ?? '').trim(),
                          ),
                          const SizedBox(height: 13),
                          _ProfileInput(
                            initialValue: profile['mobile']?.toString() ?? '',
                            label: 'Mobile number',
                            icon: Icons.phone_outlined,
                            enabled: !saving,
                            keyboardType: TextInputType.phone,
                            maxLength: 40,
                            onSaved: (value) => mobile = (value ?? '').trim(),
                          ),
                          const SizedBox(height: 13),
                          _ProfileInput(
                            initialValue: profile['email']?.toString() ?? '',
                            label: 'Email address',
                            icon: Icons.mail_outline_rounded,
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
                          if (error != null) ...[
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF0F0),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 22),
                          FilledButton(
                            onPressed:
                                saving
                                    ? null
                                    : () async {
                                      if (!form.currentState!.validate())
                                        return;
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
                                            data is Map
                                                ? data['message']
                                                : null;
                                        setState(() {
                                          saving = false;
                                          error =
                                              message is String &&
                                                      message.isNotEmpty
                                                  ? message
                                                  : 'Could not save your profile. Try again.';
                                        });
                                      }
                                    },
                            style: FilledButton.styleFrom(
                              backgroundColor: loackerAccent,
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(52),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child:
                                saving
                                    ? const SizedBox.square(
                                      dimension: 21,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                    : const Text(
                                      'Save changes',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        ),
  );
}

class _ProfileInput extends StatelessWidget {
  const _ProfileInput({
    required this.initialValue,
    required this.label,
    required this.icon,
    required this.enabled,
    this.capitalization = TextCapitalization.none,
    this.keyboardType,
    this.maxLength,
    this.validator,
    this.onSaved,
  });

  final String initialValue;
  final String label;
  final IconData icon;
  final bool enabled;
  final TextCapitalization capitalization;
  final TextInputType? keyboardType;
  final int? maxLength;
  final String? Function(String?)? validator;
  final void Function(String?)? onSaved;

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: initialValue,
    enabled: enabled,
    textCapitalization: capitalization,
    keyboardType: keyboardType,
    maxLength: maxLength,
    validator: validator,
    onSaved: onSaved,
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, color: loackerAccent, size: 21),
      filled: true,
      fillColor: const Color(0xFFFAF8F8),
      counterText: '',
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: Color(0xFFE9E3E4)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: Color(0xFFE9E3E4)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: loackerAccent, width: 1.5),
      ),
    ),
  );
}
