import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/core/utils/csv_codec.dart';
import 'package:promoter_kiosk/features/sales/data/sales_csv_export.dart';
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

  test(
    'saves one sale per pack and reserves shared stock atomically',
    () async {
      final directory = await Directory.systemTemp.createTemp('kiosk-packs-');
      final queue = await OfflineSalesQueue.open(
        databaseFile: '${directory.path}/test.db',
      );
      addTearDown(() async {
        await queue.close();
        await directory.delete(recursive: true);
      });
      const owner = 'owner';
      final products = <Map<String, Object>>[
        for (final id in ['large', 'small'])
          {
            'id': id,
            'name': id,
            'sku': id,
            'sellingPrice': 199,
            'availableQuantity': 1,
            'totalQuantity': 2,
          },
        {
          'id': 'child',
          'name': 'Child',
          'sku': 'CHILD',
          'sellingPrice': 0,
          'availableQuantity': 3,
          'role': 'CHILD',
          'parentIds': ['large', 'small'],
        },
      ];
      final items = <Map<String, Object>>[
        for (final id in ['large', 'small'])
          {
            'productId': id,
            'quantity': 1,
            'unitPrice': 199,
            'children': [
              {'productId': 'child', 'quantity': 2},
            ],
          },
      ];
      await queue.saveProducts(owner, products);
      await expectLater(
        queue.enqueuePacks(
          ownerId: owner,
          items: items,
          useServerCatalog: true,
        ),
        throwsStateError,
      );
      expect(await queue.recent(owner), isEmpty);
      expect(
        (await queue.products(owner)).map((row) => row['available_quantity']),
        unorderedEquals([1, 1, 3]),
      );

      await queue.saveProducts(owner, [
        ...products.take(2),
        {...products.last, 'availableQuantity': 4},
      ]);
      await queue.enqueuePacks(
        ownerId: owner,
        items: items,
        useServerCatalog: true,
      );
      final pending = await queue.pending(owner);
      expect(pending.map((sale) => sale.idempotencyKey).toSet(), hasLength(2));
      expect(
        pending.map((sale) => sale.items.single['productId']),
        unorderedEquals(['large', 'small']),
      );
      expect(
        pending.map((sale) => sale.items.single['quantity']),
        everyElement(1),
      );
      expect(
        (await queue.products(owner)).map((row) => row['available_quantity']),
        everyElement(0),
      );
      for (final sale in pending) {
        await queue.markSynced(
          sale.idempotencyKey,
          serverTransactionId: 'SALE-${sale.items.single['productId']}',
        );
      }
      final rows = CsvCodec.decode(
        SalesCsvExport.encode(await queue.exportSnapshot(owner)),
      );
      final sales = rows.skip(1).where((row) => row.first == 'sales');
      expect(
        sales.map((row) => row[3]),
        unorderedEquals(pending.map((sale) => sale.idempotencyKey)),
      );
      expect(
        sales.map((row) => row[4]),
        unorderedEquals(['SALE-large', 'SALE-small']),
      );
    },
  );

  test('refresh replaces the cached items of a split order', () async {
    final directory = await Directory.systemTemp.createTemp('kiosk-split-');
    final queue = await OfflineSalesQueue.open(
      databaseFile: '${directory.path}/test.db',
    );
    addTearDown(() async {
      await queue.close();
      await directory.delete(recursive: true);
    });
    const owner = 'owner';
    final createdAt = DateTime.now().toUtc().toIso8601String();
    const large = {'productId': 'large', 'quantity': 1, 'unitPrice': 419};
    const small = {'productId': 'small', 'quantity': 1, 'unitPrice': 199};
    final original = {
      'transactionId': 'SALE-ORIGINAL',
      'createdAt': createdAt,
      'status': 'CONFIRMED',
      'items': [large, small],
    };
    await queue.saveServerSales(owner, [original]);
    await queue.saveServerSales(owner, [
      {
        ...original,
        'items': [large],
      },
      {
        ...original,
        'transactionId': 'SALE-SPLIT',
        'items': [small],
      },
    ]);
    final sales = await queue.recent(owner);
    expect(
      {for (final sale in sales) sale.serverTransactionId: sale.items.single},
      {'SALE-ORIGINAL': large, 'SALE-SPLIT': small},
    );
  });

  for (final version in [1, 3, 4, 7, 8, 12]) {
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
          if (version == 12) {
            await database.execute('''CREATE TABLE queued_location_events(
              event_id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, event_json TEXT NOT NULL,
              captured_at TEXT NOT NULL, status TEXT NOT NULL, server_status TEXT,
              created_at TEXT NOT NULL, attempt_count INTEGER NOT NULL DEFAULT 0, last_error TEXT
            )''');
            await database.execute('''CREATE TABLE local_presence(
              presence_id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, access_id TEXT NOT NULL,
              location_id TEXT NOT NULL, location_name TEXT NOT NULL, checked_in_at TEXT NOT NULL,
              checked_out_at TEXT
            )''');
            await database.execute('''INSERT INTO queued_location_events
              (event_id,owner_id,event_json,captured_at,status,server_status,created_at)
              VALUES('fix','owner','{"eventId":"fix","capturedAt":"2026-12-12T00:15:00Z"}',
                '2026-12-12T00:15:00Z','SYNCED','WITHIN_GEOFENCE','2026-12-12T00:15:00Z')
            ''');
            await database.execute('''INSERT INTO local_presence
              VALUES('punch','owner','access','location','Kiosk','2026-12-12T00:00:00Z',NULL)
            ''');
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
        if (version == 12) {
          expect(
            (await queue.locationEvents('owner')).single.serverStatus,
            'WITHIN_GEOFENCE',
          );
          await queue.saveProfile('owner', {
            'id': 'owner',
            'shiftStartsAt': '22:00',
            'shiftEndsAt': '06:00',
            'shiftTimezone': 'Asia/Kolkata',
            'locationId': 'location',
            'locationName': 'Kiosk',
          });
          final snapshot = await queue.exportSnapshot('owner');
          expect(
            (snapshot['attendanceDays'] as List).single['work_date'],
            '2026-12-11',
          );
          expect(
            (snapshot['presence'] as List).single['attendance_day_id'],
            'owner/2026-12-11',
          );
          expect(
            (snapshot['locationEvents'] as List).single['attendanceDayId'],
            'owner/2026-12-11',
          );
          expect(await database.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        } else {
          expect(await queue.presence('owner'), isEmpty);
        }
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

  test('CSV includes only sales and manual presence', () async {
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
    final csv = SalesCsvExport.encode(snapshot);
    final records = CsvCodec.decode(csv);
    expect(records.first, SalesCsvExport.columns);
    expect(records.skip(1).map((row) => row.first).toSet(), {
      'sales',
      'presence',
    });
    final sale = records.singleWhere((row) => row.first == 'sales');
    final saleRecord = Map.fromIterables(SalesCsvExport.columns, sale);
    final items = jsonDecode(saleRecord['items_json']!) as List;
    expect(items.single['productId'], 'historical');
    expect(items.single['productName'], "O'Brien; product\nnext");
    expect(items.single['unitPrice'], 12.5);
    final presence = records.singleWhere((row) => row.first == 'presence');
    final presenceRecord = Map.fromIterables(SalesCsvExport.columns, presence);
    expect(presenceRecord['access_id'], 'issued-access');
    expect(csv, isNot(contains('password_verifier')));
  });

  test(
    'active punch lookup scopes saved GPS fixes by owner and time',
    () async {
      final directory = await Directory.systemTemp.createTemp('kiosk-timer-');
      final queue = await OfflineSalesQueue.open(
        databaseFile: '${directory.path}/timer.db',
      );
      try {
        for (final (id, owner, timestamp) in [
          ('previous', 'owner', '2026-12-12T09:14:59.900Z'),
          ('current', 'owner', '2026-12-12T09:15:00Z'),
          ('other', 'other-owner', '2026-12-12T09:15:01.000Z'),
        ]) {
          await queue.enqueueLocationEvent(
            ownerId: owner,
            event: {'eventId': id, 'capturedAt': timestamp},
          );
        }
        final fixes = await queue.locationEvents(
          'owner',
          capturedSince: DateTime.utc(2026, 12, 12, 9, 15),
        );
        expect(fixes.map((event) => event.eventId), ['current']);
      } finally {
        await queue.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test('GPS IN/OUT survives database reopen and presence CSV export', () async {
    final directory = await Directory.systemTemp.createTemp('kiosk-gps-');
    final filename = '${directory.path}/gps.db';
    var queue = await OfflineSalesQueue.open(databaseFile: filename);
    try {
      await queue.saveProfile('owner', {
        'id': 'owner',
        'shiftStartsAt': '09:00',
        'shiftEndsAt': '17:00',
        'shiftTimezone': 'UTC',
      });
      for (final status in ['IN', 'OUT']) {
        await queue.enqueueLocationEvent(
          ownerId: 'owner',
          event: {
            'eventId': 'event-$status',
            'capturedAt':
                status == 'IN'
                    ? '2026-12-12T09:00:00.000Z'
                    : '2026-12-12T09:15:00.000Z',
            'latitude': 19.076,
            'longitude': 72.8777,
            'accuracyMeters': 5.0,
            'presenceStatus': status,
            'distanceMeters': status == 'IN' ? 3.0 : 150.0,
            'accessId': 'grant',
            'deviceId': 'phone',
            'sequence': status == 'IN' ? 1 : 2,
          },
        );
      }
      await queue.close();
      queue = await OfflineSalesQueue.open(databaseFile: filename);
      final events = await queue.locationEvents('owner');
      expect(events.map((event) => event.presenceStatus), ['OUT', 'IN']);
      expect(events.every((event) => event.status == 'PENDING'), isTrue);
      expect(await queue.locationEvents('other-owner'), isEmpty);
      await queue.markLocationEventsProcessed({'event-IN': 'WITHIN_GEOFENCE'});
      expect((await queue.locationEvents('owner')).last.presenceStatus, 'IN');
      final csv = CsvCodec.decode(
        SalesCsvExport.encode(await queue.exportSnapshot('owner')),
      );
      final rows =
          csv.skip(1).map((row) => Map.fromIterables(csv.first, row)).toList();
      expect(rows.first['record_type'], 'attendance_day');
      expect(rows.first['interval_minutes'], '15');
      final intervals = rows.where((row) => row['record_type'] == 'interval');
      expect(intervals, hasLength(32));
      expect(intervals.first['interval_start_utc'], '2026-12-12T09:00:00.000Z');
      expect(intervals.last['interval_end_utc'], '2026-12-12T17:00:00.000Z');
      final fixes = rows.where((row) => row['record_type'] == 'location_event');
      expect(fixes.map((row) => row['interval_start_utc']), [
        '2026-12-12T09:00:00.000Z',
        '2026-12-12T09:15:00.000Z',
      ]);
      expect(rows.map((row) => row['attendance_day_id']).toSet(), {
        'owner/2026-12-12',
      });
      expect(fixes.map((row) => row['presence_status']), ['IN', 'OUT']);
      expect(rows.last['distance_meters'], '150.0');
    } finally {
      await queue.close();
      await directory.delete(recursive: true);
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
