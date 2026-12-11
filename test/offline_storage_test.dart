import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/data/sales_sql_export.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_screen.dart';
import 'package:promoter_kiosk/features/sales/presentation/products_revision.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Tokens extends TokenStore {
  _Tokens() : super(const FlutterSecureStorage());
  @override
  Future<String?> userId() async => 'owner';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  for (final version in [1, 3, 4, 7, 8]) {
    test('upgrades schema $version without losing legacy data', () async {
      final directory = await Directory.systemTemp.createTemp(
        'kiosk-migration-',
      );
      final filename = '${directory.path}/test.db';
      final old = await openDatabase(
        filename,
        version: version,
        onCreate: (database, _) async {
          await database.execute('''CREATE TABLE queued_sales (
          idempotency_key TEXT PRIMARY KEY, items_json TEXT NOT NULL,
          status TEXT NOT NULL, created_at TEXT NOT NULL,
          attempt_count INTEGER NOT NULL DEFAULT 0, last_error TEXT
        )''');
          await database.insert('queued_sales', {
            'idempotency_key': 'saved-sale',
            'items_json': '[]',
            'status': 'PENDING',
            'created_at': '2026-12-11T00:00:00Z',
          });
          await database.execute('''CREATE TABLE cached_products (
          owner_id TEXT, product_id TEXT, name TEXT, sku TEXT, price REAL,
          available_quantity INTEGER, PRIMARY KEY(owner_id,product_id))''');
          await database.insert('cached_products', {
            'owner_id': 'owner',
            'product_id': 'product',
            'name': 'Saved product',
            'sku': 'SKU',
            'price': 12.5,
            'available_quantity': 4,
          });
          await database.execute('''CREATE TABLE cached_offline_access (
          owner_id TEXT PRIMARY KEY, login_name TEXT, profile_json TEXT,
          location_id TEXT, location_name TEXT, password_salt TEXT,
          password_verifier TEXT, cached_at TEXT)''');
          await database.insert('cached_offline_access', {
            'owner_id': 'owner',
            'login_name': 'Saved name',
            'profile_json': '{"fullName":"Saved name"}',
            'location_id': 'location',
            'location_name': 'Kiosk',
            'password_salt': 'private',
            'password_verifier': 'private',
            'cached_at': '2026-12-11T00:00:00Z',
          });
          if (version >= 4) {
            await database.execute('''CREATE TABLE local_profiles (
            owner_id TEXT PRIMARY KEY, login_name TEXT, profile_json TEXT,
            location_id TEXT, location_name TEXT, password_salt TEXT,
            password_verifier TEXT, saved_at TEXT)''');
          }
        },
      );
      await old.close();
      final queue = await OfflineSalesQueue.open(databaseFile: filename);
      try {
        expect((await queue.products('owner')).single['name'], 'Saved product');
        expect((await queue.localProfile('owner'))!['fullName'], 'Saved name');
        expect((await queue.offlineLocations()).single['name'], 'Kiosk');
        final database = await openDatabase(filename);
        expect(
          Sqflite.firstIntValue(
            await database.rawQuery('SELECT COUNT(*) FROM queued_sales'),
          ),
          1,
        );
        expect(await queue.presence('owner'), isEmpty);
      } finally {
        await queue.close();
        await directory.delete(recursive: true);
      }
    });
  }

  testWidgets('leaving Products keeps shared storage open', (tester) async {
    late Directory directory;
    late OfflineSalesQueue queue;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('kiosk-lifetime-');
      await databaseFactory.setDatabasesPath(directory.path);
      queue = await OfflineSalesQueue.open();
    });
    try {
      await tester.pumpWidget(
        RepositoryProvider<TokenStore>.value(
          value: _Tokens(),
          child: RepositoryProvider<ProductsRevisionCubit>.value(
            value: ProductsRevisionCubit(),
            child: const MaterialApp(home: ProductsScreen()),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      expect(await tester.runAsync(queue.offlineLocations), isEmpty);
    } finally {
      await tester.runAsync(() async {
        await queue.close();
        await directory.delete(recursive: true);
      });
    }
  });

  test('ZIP includes only sales and manual presence', () async {
    final snapshot = <String, Object?>{
      'ownerId': 'owner',
      'profile': {'id': 'owner', 'fullName': "O'Brien; नमस्ते"},
      'products': <Map<String, Object?>>[],
      'localProducts': <Map<String, Object?>>[],
      'sales': [
        {
          'saleId': 'sale',
          'accessId': 'issued-access',
          'serverTransactionId': null,
          'createdAtUtc': '2026-12-11T01:00:00Z',
          'status': 'PENDING',
          'items': [
            {
              'productId': 'historical',
              'productName': "O'Brien; product\nnext",
              'sku': 'OLD',
              'quantity': 2,
              'unitPrice': 12.5,
            },
          ],
        },
      ],
      'presence': [
        {
          'presence_id': 'presence',
          'access_id': 'issued-access',
          'location_id': 'location',
          'location_name': 'Kiosk',
          'checked_in_at': '2026-12-11T01:00:00Z',
          'checked_out_at': null,
        },
      ],
      'locationEvents': <Map<String, Object?>>[],
    };
    final archive = ZipDecoder().decodeBytes(SalesSqlExport.zip(snapshot));
    expect(archive.files.map((file) => file.name).toSet(), {
      'sales.sql',
      'presence.sql',
    });
    final database = await openDatabase(inMemoryDatabasePath);
    try {
      for (final file in archive.files) {
        final sql = utf8.decode(file.content as List<int>);
        final boundary = sql.indexOf(';');
        await database.execute(sql.substring(0, boundary));
        await database.execute(sql.substring(boundary + 1));
        expect(sql, isNot(contains('password_verifier')));
      }
      final sale = (await database.query('kiosk_export_sales')).single;
      final items = jsonDecode(sale['items_json']! as String) as List;
      expect(items.single['productId'], 'historical');
      expect(items.single['productName'], "O'Brien; product\nnext");
      expect(items.single['unitPrice'], 12.5);
      expect(
        (await database.query('kiosk_export_presence')).single['access_id'],
        'issued-access',
      );
    } finally {
      await database.close();
    }
  });

  test(
    'export includes more than 10000 sales and stays account scoped',
    () async {
      final directory = await Directory.systemTemp.createTemp('kiosk-export-');
      final filename = '${directory.path}/test.db';
      final queue = await OfflineSalesQueue.open(databaseFile: filename);
      try {
        final database = await openDatabase(filename);
        final batch = database.batch();
        for (var index = 0; index < 10002; index++) {
          batch.insert('queued_sales', {
            'idempotency_key': 'sale-$index',
            'owner_id': index == 10001 ? 'other' : 'owner',
            'items_json': '[]',
            'status': 'PENDING',
            'created_at': '2026-12-11T00:00:00Z',
          });
        }
        await batch.commit(noResult: true);
        final snapshot = await queue.exportSnapshot('owner');
        expect(snapshot['sales'] as List, hasLength(10001));
      } finally {
        await queue.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
