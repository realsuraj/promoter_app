import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/security/token_store.dart';
import 'bloc/auth_cubit.dart';

class EmployeeScreen extends StatelessWidget {
  const EmployeeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.read<TokenStore>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Employee'),
        actions: [
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AuthCubit>().logout(),
          ),
        ],
      ),
      body: FutureBuilder(
        future: Future.wait([tokens.lastLoginName(), tokens.role()]),
        builder: (context, snapshot) {
          if (!snapshot.hasData)
            return const Center(child: CircularProgressIndicator());
          final role = switch (snapshot.data![1]) {
            'PROMOTER_MANAGER' => 'Promoter Manager',
            'INVENTORY_MANAGER' => 'Inventory Manager',
            'FINANCE' => 'Finance',
            _ => snapshot.data![1],
          };
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  snapshot.data![0] ?? 'Employee',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: const Text('Role'),
                  subtitle: Text(role ?? 'Employee'),
                ),
                const ListTile(
                  leading: Icon(Icons.web),
                  title: Text('Operations workspace'),
                  subtitle: Text(
                    'Open the admin web application to manage your assigned operations.',
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
