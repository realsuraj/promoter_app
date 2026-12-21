import 'dart:async';
import '../../inventory/data/inventory_counts.dart';
import 'dart:convert';

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../domain/models.dart';
import '../domain/promoter_models.dart';
import '../../attendance/domain/local_attendance_day.dart';
import '../domain/pack_sale.dart';

class QueuedSale {
  const QueuedSale({
    required this.idempotencyKey,
    required this.items,
    required this.status,
    required this.createdAt,
    required this.attemptCount,
    this.serverTransactionId,
    this.syncEligible = true,
    this.lastError,
    this.accessId,
  });

  final String idempotencyKey;
  final List<Map<String, Object>> items;
  final String status;
  final DateTime createdAt;
  final int attemptCount;
  final String? serverTransactionId;
  final bool syncEligible;
  final String? lastError;
  final String? accessId;

  SaleHistory toHistory() {
    final historyItems = items
        .map((item) {
          final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
          final price = (item['unitPrice'] as num?)?.toDouble() ?? 0;
          return SaleHistoryItem.fromJson({
            ...item,
            'productName': item['productName']?.toString(),
            'sku': item['sku']?.toString(),
            'totalAmount': quantity * price,
          });
        })
        .toList(growable: false);
    return SaleHistory(
      transactionId: serverTransactionId ?? idempotencyKey,
      createdAt: createdAt.toLocal(),
      totalAmount: historyItems.fold(
        0.0,
        (sum, item) => sum + item.totalAmount,
      ),
      status: status,
      items: historyItems,
    );
  }

  factory QueuedSale.fromRow(Map<String, Object?> row) {
    final decoded = jsonDecode(row['items_json']! as String) as List<dynamic>;
    return QueuedSale(
      idempotencyKey: row['idempotency_key']! as String,
      items: decoded
          .map((item) {
            final value = item as Map<String, dynamic>;
            return Map<String, Object>.from(value);
          })
          .toList(growable: false),
      status: row['status']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
      attemptCount: row['attempt_count']! as int,
      serverTransactionId: row['server_transaction_id'] as String?,
      syncEligible: (row['sync_eligible'] as int? ?? 1) == 1,
      lastError: row['last_error'] as String?,
      accessId: row['access_id'] as String?,
    );
  }
}

class QueuedLocationEvent {
  const QueuedLocationEvent({
    required this.eventId,
    required this.event,
    required this.status,
    required this.serverStatus,
  });
  final String eventId;
  final Map<String, Object?> event;
  final String status;
  final String? serverStatus;

  String get presenceStatus {
    final local = event['presenceStatus'];
    if (local == 'IN' || local == 'OUT') return local! as String;
    return switch (serverStatus) {
      'WITHIN_GEOFENCE' => 'IN',
      'OUTSIDE_GEOFENCE' => 'OUT',
      _ => 'UNKNOWN',
    };
  }

  factory QueuedLocationEvent.fromRow(Map<String, Object?> row) =>
      QueuedLocationEvent(
        eventId: row['event_id']! as String,
        event: {
          ...Map<String, Object?>.from(
            jsonDecode(row['event_json']! as String) as Map,
          ),
          if (row['attendance_day_id'] != null)
            'attendanceDayId': row['attendance_day_id'],
        },
        status: row['status']! as String,
        serverStatus: row['server_status'] as String?,
      );
}

class OfflineAccessAccount {
  const OfflineAccessAccount({
    required this.ownerId,
    required this.loginName,
    required this.profile,
    required this.locationId,
    required this.locationName,
    required this.passwordSalt,
    required this.passwordVerifier,
  });

  final String ownerId;
  final String loginName;
  final Map<String, dynamic> profile;
  final String locationId;
  final String locationName;
  final String passwordSalt;
  final String passwordVerifier;

  String get displayName => profile['fullName'] as String? ?? loginName;
}

class OfflineSalesQueue {
  OfflineSalesQueue._(this._database);

  final Database _database;
  final _ordersChanged = StreamController<void>.broadcast();
  Stream<void> get ordersChanged => _ordersChanged.stream;
  String get databasePath => _database.path;
  InventoryCounts get inventoryCounts => InventoryCounts(_database);

  static Future<OfflineSalesQueue> open({String? databaseFile}) async {
    final databasePath = await getDatabasesPath();
    final database = await openDatabase(
      databaseFile ?? path.join(databasePath, 'promoter_sales_queue.db'),
      version: 19,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE queued_sales (
            idempotency_key TEXT PRIMARY KEY,
            owner_id TEXT NOT NULL,
            items_json TEXT NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('PENDING', 'SYNCED', 'REJECTED', 'REQUIRES_REVIEW')),
            created_at TEXT NOT NULL,
            attempt_count INTEGER NOT NULL DEFAULT 0,
            last_error TEXT,
            sync_eligible INTEGER NOT NULL DEFAULT 1,
            server_transaction_id TEXT,
            access_id TEXT
          )
        ''');
        await db.execute(
          'CREATE INDEX queued_sales_status_created_idx ON queued_sales(status, created_at)',
        );
        await db.execute('''
          CREATE UNIQUE INDEX queued_sales_owner_server_id_idx
          ON queued_sales(owner_id, server_transaction_id)
          WHERE server_transaction_id IS NOT NULL
        ''');
        await db.execute('''
          CREATE TABLE catalog_products (
            owner_id TEXT NOT NULL,
            product_id TEXT NOT NULL,
            name TEXT NOT NULL,
            sku TEXT NOT NULL,
            price REAL NOT NULL,
            available_quantity INTEGER NOT NULL,
            image_url TEXT,
            metadata_json TEXT NOT NULL DEFAULT '{}',
            PRIMARY KEY (owner_id, product_id)
          )
        ''');
        await _createLocationEventTables(db);
        await _indexLocationCaptureTime(db);
        await _createOfflineAccessTable(db);
        await _createLocalProductsTable(db);
        await _createSnapshotsTable(db);
        await _createPresenceTable(db);
        await InventoryCounts.create(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 17) await _upgradeSchema(db);
        await InventoryCounts.create(db);
        await _indexLocationCaptureTime(db);
      },
    );
    return OfflineSalesQueue._(database);
  }

  static Future<void> _upgradeSchema(DatabaseExecutor db) async {
    final columns =
        (await db.rawQuery(
          'PRAGMA table_info(queued_sales)',
        )).map((row) => row['name'] as String).toSet();
    for (final entry
        in {
          'owner_id': 'TEXT',
          'sync_eligible': 'INTEGER NOT NULL DEFAULT 1',
          'server_transaction_id': 'TEXT',
          'access_id': 'TEXT',
        }.entries) {
      if (!columns.contains(entry.key)) {
        await db.execute(
          'ALTER TABLE queued_sales ADD COLUMN ${entry.key} ${entry.value}',
        );
      }
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS catalog_products (
        owner_id TEXT NOT NULL, product_id TEXT NOT NULL, name TEXT NOT NULL,
        sku TEXT NOT NULL, price REAL NOT NULL, available_quantity INTEGER NOT NULL,
        image_url TEXT,
        PRIMARY KEY (owner_id, product_id)
      )
    ''');
    final catalogColumns =
        (await db.rawQuery(
          'PRAGMA table_info(catalog_products)',
        )).map((row) => row['name'] as String).toSet();
    if (!catalogColumns.contains('image_url')) {
      await db.execute(
        'ALTER TABLE catalog_products ADD COLUMN image_url TEXT',
      );
    }
    if (!catalogColumns.contains('metadata_json')) {
      await db.execute(
        "ALTER TABLE catalog_products ADD COLUMN metadata_json TEXT NOT NULL DEFAULT '{}'",
      );
    }
    await _createLocationEventTables(db);
    await _upgradeAttendanceEvents(db);
    await _createOfflineAccessTable(db);
    await _createLocalProductsTable(db);
    await _createSnapshotsTable(db);
    await _createPresenceTable(db);
    final tables =
        (await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        )).map((row) => row['name'] as String).toSet();
    if (tables.contains('cached_products')) {
      await db.execute('''
        INSERT OR IGNORE INTO catalog_products
        (owner_id, product_id, name, sku, price, available_quantity)
        SELECT owner_id, product_id, name, sku, price, available_quantity FROM cached_products
      ''');
      await db.execute('DROP TABLE cached_products');
    }
    for (final legacy in ['cached_offline_access', 'legacy_local_profiles']) {
      if (!tables.contains(legacy)) continue;
      final legacyColumns =
          (await db.rawQuery(
            'PRAGMA table_info($legacy)',
          )).map((row) => row['name'] as String).toSet();
      final savedAt =
          legacyColumns.contains('saved_at') ? 'saved_at' : 'cached_at';
      await db.execute('''
        INSERT OR IGNORE INTO local_profiles
        (owner_id, login_name, profile_json, location_id, location_name,
         password_salt, password_verifier, saved_at)
        SELECT owner_id, login_name, profile_json, location_id, location_name,
               password_salt, password_verifier, $savedAt FROM $legacy
      ''');
      await db.execute('DROP TABLE $legacy');
    }
    await _createOfflineAccessTable(db);
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS queued_sales_owner_server_id_idx
      ON queued_sales(owner_id, server_transaction_id)
      WHERE server_transaction_id IS NOT NULL
    ''');
  }

  Future<bool> enqueue({
    required String ownerId,
    required String idempotencyKey,
    required List<Map<String, Object>> items,
    bool syncEligible = true,
    bool useServerCatalog = false,
  }) async {
    final eligibility = await _enqueueSales(
      ownerId: ownerId,
      sales: {idempotencyKey: (items: items, syncEligible: syncEligible)},
      useServerCatalog: useServerCatalog,
    );
    return eligibility.single;
  }

  Future<void> enqueuePacks({
    required String ownerId,
    required List<Map<String, Object>> items,
    required bool useServerCatalog,
  }) async {
    if (items.isEmpty || items.any((item) => item['quantity'] != 1)) {
      throw StateError('Choose one pack per sale.');
    }
    await _enqueueSales(
      ownerId: ownerId,
      sales: {
        for (final item in items)
          const Uuid().v4(): (
            items: [item],
            syncEligible: item['localOnly'] != true,
          ),
      },
      useServerCatalog: useServerCatalog,
    );
  }

  Future<List<bool>> _enqueueSales({
    required String ownerId,
    required Map<String, ({List<Map<String, Object>> items, bool syncEligible})>
    sales,
    required bool useServerCatalog,
  }) async {
    final eligibility = await _database.transaction((transaction) async {
      final grants = await transaction.query(
        'local_snapshots',
        where: 'owner_id = ? AND data_key = ?',
        whereArgs: [ownerId, 'access_grant'],
      );
      if (grants.isEmpty && sales.values.any((sale) => !sale.syncEligible)) {
        throw StateError(
          'Import your administrator access file before recording sales.',
        );
      }
      final hasServerCatalog =
          useServerCatalog &&
          (await transaction.query(
            'local_snapshots',
            where: 'owner_id = ? AND data_key = ?',
            whereArgs: [ownerId, 'server_catalog'],
          )).isNotEmpty;
      final grant =
          grants.isEmpty
              ? null
              : jsonDecode(grants.single['value_json']! as String) as Map;
      final items = [for (final sale in sales.values) ...sale.items];
      if (items.isEmpty) throw StateError('Select at least one product.');
      final assigned = await transaction.query(
        'catalog_products',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
      );
      PackSale.validate(items, assigned.map(Product.fromDatabase).toList());
      for (final entry in PackSale.inventoryQuantities(items).entries) {
        final changed = await transaction.rawUpdate(
          'UPDATE catalog_products SET available_quantity=available_quantity-? WHERE owner_id=? AND product_id=? AND available_quantity>=?',
          [entry.value, ownerId, entry.key, entry.value],
        );
        if (changed != 1)
          throw StateError('Assigned stock changed. Refresh and try again.');
      }
      final createdAt = DateTime.now().toUtc().toIso8601String();
      final eligibility = <bool>[];
      for (final entry in sales.entries) {
        final sale = entry.value;
        final eligible =
            sale.syncEligible && (grant == null || hasServerCatalog);
        await transaction.insert('queued_sales', {
          'idempotency_key': entry.key,
          'owner_id': ownerId,
          'items_json': jsonEncode(sale.items),
          'sync_eligible': eligible ? 1 : 0,
          'access_id': eligible ? null : grant?['accessId'],
          'status': 'PENDING',
          'created_at': createdAt,
        });
        eligibility.add(eligible);
      }
      return eligibility;
    });
    _ordersChanged.add(null);
    return eligibility;
  }

  Future<void> importAccessPackage(Map<String, dynamic> package) async {
    final profile = Map<String, dynamic>.from(package['profile'] as Map);
    final ownerId = profile['id']! as String;
    await _database.transaction((transaction) async {
      await transaction.delete(
        'local_snapshots',
        where: 'owner_id = ? AND data_key = ?',
        whereArgs: [ownerId, 'server_catalog'],
      );
      for (final raw in package['acknowledgedSales'] as List) {
        final acknowledged = raw as Map;
        final status = switch (acknowledged['status']) {
          'CONFIRMED' => 'SYNCED',
          'REJECTED' => 'REJECTED',
          'REQUIRES_REVIEW' => 'REQUIRES_REVIEW',
          _ => null,
        };
        if (status != null)
          await transaction.update(
            'queued_sales',
            {'status': status, 'last_error': null},
            where: 'owner_id = ? AND idempotency_key = ?',
            whereArgs: [ownerId, acknowledged['saleId']],
          );
      }
      final reserved = <String, int>{};
      final pending = await transaction.query(
        'queued_sales',
        where: 'owner_id = ? AND status = ?',
        whereArgs: [ownerId, 'PENDING'],
      );
      for (final sale in pending) {
        final quantities = PackSale.inventoryQuantities(
          jsonDecode(sale['items_json']! as String) as List,
        );
        for (final entry in quantities.entries) {
          reserved[entry.key] = (reserved[entry.key] ?? 0) + entry.value;
        }
      }
      await transaction.delete(
        'catalog_products',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
      );
      for (final raw in package['products'] as List) {
        final product = raw as Map;
        final available =
            (product['availableQuantity']! as num).toInt() -
            (reserved[product['id']] ?? 0);
        await transaction.insert('catalog_products', {
          'owner_id': ownerId,
          'product_id': product['id'],
          'name': product['name'],
          'sku': product['sku'],
          'price': product['sellingPrice'],
          'available_quantity': available < 0 ? 0 : available,
          'image_url': product['imageUrl'],
          'metadata_json': jsonEncode(product),
        });
      }
      final savedAt = DateTime.now().toUtc().toIso8601String();
      for (final entry
          in <String, Object>{
            'promoter_profile': profile,
            'access_grant': {
              'accessId': package['accessId'],
              'issuedAtUtc': package['issuedAtUtc'],
            },
          }.entries) {
        await transaction.insert('local_snapshots', {
          'owner_id': ownerId,
          'data_key': entry.key,
          'value_json': jsonEncode(entry.value),
          'updated_at': savedAt,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await transaction.insert('local_profiles', {
        'owner_id': ownerId,
        'login_name': profile['employeeCode'],
        'profile_json': jsonEncode(profile),
        'location_id': profile['locationId'],
        'location_name': profile['locationName'],
        'password_salt': '',
        'password_verifier': '',
        'saved_at': savedAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _ordersChanged.add(null);
  }

  Future<List<Map<String, Object?>>> presence(String ownerId) =>
      _database.query(
        'local_presence',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
        orderBy: 'checked_in_at DESC',
      );

  Future<List<Map<String, Object?>>> pendingPunches(
    String ownerId,
    int afterRow,
  ) => _database.rawQuery(
    '''
        SELECT rowid AS local_row_id, presence_id, location_id, access_id, checked_in_at, checked_out_at
        FROM local_presence WHERE owner_id=? AND rowid>?
          AND (checked_out_at IS NULL OR checked_out_at>checked_in_at)
          AND (checkin_synced=0 OR (checked_out_at IS NOT NULL AND checkout_synced=0))
        ORDER BY rowid LIMIT 100
      ''',
    [ownerId, afterRow],
  );

  Future<void> markPunchesSynced(
    String ownerId,
    Map<String, String?> punches,
  ) async {
    final batch = _database.batch();
    for (final entry in punches.entries) {
      batch.rawUpdate(
        '''
        UPDATE local_presence SET checkin_synced=1,
          checkout_synced=CASE WHEN checked_out_at=? THEN 1 ELSE checkout_synced END
        WHERE owner_id=? AND presence_id=?
      ''',
        [entry.value, ownerId, entry.key],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, Object?>>> attendanceDays(String ownerId) => _database
      .query('attendance_days', where: 'owner_id = ?', whereArgs: [ownerId]);

  Future<void> linkLegacyAttendance(String ownerId) =>
      _database.transaction((db) => _linkLegacyAttendance(db, ownerId));

  Future<void> _linkLegacyAttendance(
    DatabaseExecutor db,
    String ownerId,
  ) async {
    for (final table in ['local_presence', 'queued_location_events']) {
      final isPunch = table == 'local_presence';
      final id = isPunch ? 'presence_id' : 'event_id';
      final rows = await db.query(
        table,
        where: 'owner_id=? AND attendance_day_id IS NULL',
        whereArgs: [ownerId],
        orderBy: isPunch ? 'checked_in_at' : 'captured_at',
      );
      for (final row in rows) {
        final event =
            isPunch
                ? <String, Object?>{'capturedAt': row['checked_in_at']}
                : Map<String, Object?>.from(
                  jsonDecode(row['event_json']! as String) as Map,
                );
        final day = await _linkDay(db, ownerId, event);
        if (day != null) {
          await db.update(
            table,
            {'attendance_day_id': day['id']},
            where: '$id=? AND owner_id=?',
            whereArgs: [row[id], ownerId],
          );
        }
      }
    }
  }

  Future<String?> openPresenceId(String ownerId) async {
    final rows = await _database.query(
      'local_presence',
      columns: ['presence_id'],
      where: 'owner_id = ? AND checked_out_at IS NULL',
      whereArgs: [ownerId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['presence_id']! as String;
  }

  Future<Set<String>> applyAttendanceResets(
    String ownerId,
    Map<String, DateTime> resets,
  ) => _database.transaction((db) async {
    await _linkLegacyAttendance(db, ownerId);
    final removed = <String>{};
    for (final reset in resets.entries) {
      final punches = await db.query(
        'local_presence',
        where: 'owner_id=? AND attendance_day_id=?',
        whereArgs: [ownerId, reset.key],
      );
      for (final punch in punches) {
        final at = DateTime.parse(punch['checked_in_at']! as String);
        if (at.isAfter(reset.value)) continue;
        final id = punch['presence_id']! as String;
        removed.add(id);
        await db.delete(
          'local_presence',
          where: 'owner_id=? AND presence_id=?',
          whereArgs: [ownerId, id],
        );
      }
      final fixes = await db.query(
        'queued_location_events',
        where: 'owner_id=? AND attendance_day_id=?',
        whereArgs: [ownerId, reset.key],
      );
      for (final fix in fixes) {
        final event = jsonDecode(fix['event_json']! as String) as Map;
        final at = DateTime.parse(
          (event['punchedAt'] ?? fix['captured_at']) as String,
        );
        if (at.isAfter(reset.value)) continue;
        await db.delete(
          'queued_location_events',
          where: 'owner_id=? AND event_id=?',
          whereArgs: [ownerId, fix['event_id']],
        );
      }
    }
    return removed;
  });

  Future<void> requireUnusedPunchDay(String ownerId, String dayId) =>
      _database.transaction((db) => _requireUnusedPunchDay(db, ownerId, dayId));

  Future<void> _requireUnusedPunchDay(
    DatabaseExecutor db,
    String ownerId,
    String dayId,
  ) async {
    await _linkLegacyAttendance(db, ownerId);
    final punches = await db.query(
      'local_presence',
      columns: ['presence_id'],
      where: 'owner_id = ? AND attendance_day_id = ?',
      whereArgs: [ownerId, dayId],
      limit: 1,
    );
    if (punches.isNotEmpty) {
      throw StateError('You already punched in for this work date.');
    }
  }

  Future<void> checkIn(
    String ownerId,
    String presenceId, {
    DateTime? at,
    Map<String, Object?>? locationEvent,
  }) async {
    await _database.transaction((transaction) async {
      final grants = await transaction.query(
        'local_snapshots',
        where: 'owner_id = ? AND data_key = ?',
        whereArgs: [ownerId, 'access_grant'],
      );
      final profiles = await transaction.query(
        'local_profiles',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
      );
      Map profile;
      if (profiles.isNotEmpty) {
        profile = {
          'locationId': profiles.single['location_id'],
          'locationName': profiles.single['location_name'],
        };
      } else {
        final profileSnapshots = await transaction.query(
          'local_snapshots',
          where: 'owner_id = ? AND data_key = ?',
          whereArgs: [ownerId, 'promoter_profile'],
          limit: 1,
        );
        if (profileSnapshots.isEmpty) {
          throw StateError('Import an administrator access file first.');
        }
        profile =
            jsonDecode(profileSnapshots.single['value_json']! as String) as Map;
      }
      final open = await transaction.query(
        'local_presence',
        where: 'owner_id = ? AND checked_out_at IS NULL',
        whereArgs: [ownerId],
      );
      if (open.isNotEmpty)
        throw StateError('Check out of your current presence record first.');
      final grant =
          grants.isEmpty
              ? null
              : jsonDecode(grants.single['value_json']! as String) as Map;
      final checkedIn = (at ?? DateTime.now()).toUtc().toIso8601String();
      final day = await _linkDay(
        transaction,
        ownerId,
        locationEvent ?? {'capturedAt': checkedIn},
      );
      if (day != null) {
        await _requireUnusedPunchDay(
          transaction,
          ownerId,
          day['id']! as String,
        );
      }
      await transaction.insert('local_presence', {
        'presence_id': presenceId,
        'owner_id': ownerId,
        'attendance_day_id': day?['id'],
        'access_id': grant?['accessId'],
        'location_id': profile['locationId'],
        'location_name': profile['locationName'],
        'checked_in_at': checkedIn,
      });
      if (locationEvent != null) {
        await _insertLocationEvent(
          transaction,
          ownerId,
          locationEvent,
          day?['id'],
          ConflictAlgorithm.abort,
        );
      }
    });
  }

  Future<void> checkOut(
    String ownerId,
    String presenceId, {
    DateTime? at,
  }) async {
    final changed = await _database.update(
      'local_presence',
      {'checked_out_at': (at ?? DateTime.now()).toUtc().toIso8601String()},
      where: 'owner_id = ? AND presence_id = ? AND checked_out_at IS NULL',
      whereArgs: [ownerId, presenceId],
    );
    if (changed != 1)
      throw StateError('This presence record is already checked out.');
  }

  Future<int> nextLocationSequence(String deviceId) async =>
      _database.transaction((transaction) async {
        final rows = await transaction.query(
          'location_sequence',
          where: 'device_id = ?',
          whereArgs: [deviceId],
        );
        final next =
            rows.isEmpty ? 1 : (rows.first['last_sequence']! as int) + 1;
        await transaction.insert('location_sequence', {
          'device_id': deviceId,
          'last_sequence': next,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        return next;
      });

  Future<void> enqueueLocationEvent({
    required String ownerId,
    required Map<String, Object?> event,
  }) async {
    await _database.transaction((transaction) async {
      final day = await _linkDay(transaction, ownerId, event);
      await _insertLocationEvent(
        transaction,
        ownerId,
        event,
        day?['id'],
        ConflictAlgorithm.ignore,
      );
    });
  }

  Future<void> _insertLocationEvent(
    DatabaseExecutor db,
    String ownerId,
    Map<String, Object?> event,
    Object? dayId,
    ConflictAlgorithm conflictAlgorithm,
  ) async {
    await db.insert('queued_location_events', {
      'event_id': event['eventId']! as String,
      'owner_id': ownerId,
      'attendance_day_id': dayId,
      'event_json': jsonEncode(event),
      'captured_at': event['capturedAt'],
      'status': 'PENDING',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: conflictAlgorithm);
  }

  Future<List<QueuedLocationEvent>> pendingLocationEvents(
    String ownerId, {
    int limit = 100,
  }) async {
    final rows = await _database.query(
      'queued_location_events',
      where: 'owner_id = ? AND status = ?',
      whereArgs: [ownerId, 'PENDING'],
      orderBy: 'last_error IS NOT NULL, attempt_count, captured_at',
      limit: limit,
    );
    return rows.map(QueuedLocationEvent.fromRow).toList(growable: false);
  }

  Future<void> discardDeletedLocationEvents(
    String ownerId,
    Iterable<String> ids,
  ) async {
    final batch = _database.batch();
    for (final id in ids) {
      batch.delete(
        'queued_location_events',
        where: 'owner_id=? AND event_id=?',
        whereArgs: [ownerId, id],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<DateTime?> latestLocationEventTime(String ownerId) async {
    final rows = await _database.query(
      'queued_location_events',
      columns: ['captured_at'],
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'captured_at DESC',
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : DateTime.tryParse(rows.first['captured_at']! as String)?.toUtc();
  }

  Future<List<QueuedLocationEvent>> locationEvents(
    String ownerId, {
    int limit = 10000,
    DateTime? capturedSince,
  }) async {
    final rows = await _database.query(
      'queued_location_events',
      where:
          capturedSince == null
              ? 'owner_id = ?'
              : 'owner_id = ? AND captured_at >= ?',
      whereArgs: [
        ownerId,
        // Android and Dart use different fractional precision in UTC strings.
        if (capturedSince != null)
          capturedSince
              .toUtc()
              .subtract(const Duration(seconds: 1))
              .toIso8601String(),
      ],
      orderBy: 'captured_at DESC',
      limit: limit,
    );
    final events = rows.map(QueuedLocationEvent.fromRow);
    if (capturedSince == null) return events.toList(growable: false);
    return events
        .where((fix) {
          final capturedAt = DateTime.tryParse('${fix.event['capturedAt']}');
          return capturedAt != null && !capturedAt.isBefore(capturedSince);
        })
        .toList(growable: false);
  }

  static Future<void> _indexLocationCaptureTime(
    DatabaseExecutor db,
  ) => db.execute(
    'CREATE INDEX IF NOT EXISTS queued_location_events_owner_capture_idx ON queued_location_events(owner_id, captured_at)',
  );

  Future<List<({int rowId, QueuedLocationEvent fix})>> syncedLocationPage(
    String ownerId,
    int afterRow,
  ) async {
    final rows = await _database.rawQuery(
      '''
      SELECT rowid AS local_row_id, * FROM queued_location_events
      WHERE owner_id = ? AND status = 'SYNCED' AND rowid > ?
      ORDER BY rowid LIMIT 100
    ''',
      [ownerId, afterRow],
    );
    return [
      for (final row in rows)
        (
          rowId: row['local_row_id']! as int,
          fix: QueuedLocationEvent.fromRow(row),
        ),
    ];
  }

  // Earlier builds treated a sequence collision as proof of delivery. Recheck
  // only the signed-in owner's affected IDs. The server deduplicates by event ID.
  Future<void> recoverUnconfirmedLocations(String owner) async {
    await _database.rawUpdate(
      """
      UPDATE queued_location_events SET status='PENDING',server_status=NULL,last_error=NULL
      WHERE owner_id=? AND status='SYNCED' AND server_status='DUPLICATE_SEQUENCE'
    """,
      [owner],
    );
  }

  Future<void> retryLocationSequence(
    String owner,
    QueuedLocationEvent item,
  ) async {
    final device = item.event['deviceId'];
    if (device is! String) return;
    final sequence = await nextLocationSequence(device);
    await _database.update(
      'queued_location_events',
      {
        'event_json': jsonEncode({...item.event, 'sequence': sequence}),
        'last_error': null,
      },
      where: "owner_id=? AND event_id=? AND status='PENDING'",
      whereArgs: [owner, item.eventId],
    );
  }

  Future<void> markLocationEventsProcessed(
    Map<String, String> statusById,
  ) async {
    await _database.transaction((transaction) async {
      for (final entry in statusById.entries) {
        await transaction.update(
          'queued_location_events',
          {
            'status': 'SYNCED',
            'server_status': entry.value,
            'last_error': null,
          },
          where: 'event_id = ?',
          whereArgs: [entry.key],
        );
      }
    });
  }

  Future<void> recordLocationSyncFailure(
    List<String> eventIds,
    String message,
  ) async {
    final batch = _database.batch();
    final safeMessage = message.substring(
      0,
      message.length > 1000 ? 1000 : message.length,
    );
    for (final id in eventIds) {
      batch.rawUpdate(
        '''UPDATE queued_location_events
        SET attempt_count = attempt_count + 1, last_error = ? WHERE event_id = ? AND status = 'PENDING' ''',
        [safeMessage, id],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<QueuedSale>> pending(String ownerId) async {
    final rows = await _database.query(
      'queued_sales',
      where: 'owner_id = ? AND status = ? AND sync_eligible = 1',
      whereArgs: [ownerId, 'PENDING'],
      orderBy: 'created_at',
    );
    return rows.map(QueuedSale.fromRow).toList(growable: false);
  }

  Future<List<QueuedSale>> recent(String ownerId, {int? limit = 30}) async {
    final rows = await _database.query(
      'queued_sales',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(QueuedSale.fromRow).toList(growable: false);
  }

  Future<SalesSummary> todaySummary(String ownerId) async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).toUtc();
    final end = DateTime(now.year, now.month, now.day + 1).toUtc();
    final rows = await _database.query(
      'queued_sales',
      columns: ['items_json', 'created_at'],
      where:
          'owner_id = ? AND status != ? AND created_at >= ? AND created_at < ?',
      whereArgs: [
        ownerId,
        'REJECTED',
        start.toIso8601String(),
        end.toIso8601String(),
      ],
    );
    var revenue = 0.0;
    var units = 0;
    for (final row in rows) {
      final createdAt = DateTime.parse(row['created_at']! as String).toLocal();
      if (createdAt.year != now.year ||
          createdAt.month != now.month ||
          createdAt.day != now.day) {
        continue;
      }
      final items = jsonDecode(row['items_json']! as String) as List<dynamic>;
      for (final rawItem in items) {
        final item = rawItem as Map<String, dynamic>;
        final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
        final price = (item['unitPrice'] as num?)?.toDouble() ?? 0;
        units += quantity;
        revenue += quantity * price;
      }
    }
    return SalesSummary(todayRevenue: revenue, unitsSold: units);
  }

  Future<void> saveServerSales(
    String ownerId,
    List<Map<String, Object?>> sales,
  ) async {
    await _database.transaction((transaction) async {
      for (final sale in sales) {
        final transactionId = sale['transactionId'] as String?;
        if (transactionId == null || transactionId.isEmpty) continue;
        final status = switch (sale['status']?.toString().toUpperCase()) {
          'REJECTED' => 'REJECTED',
          'REQUIRES_REVIEW' => 'REQUIRES_REVIEW',
          _ => 'SYNCED',
        };
        final serverDate = DateTime.parse(sale['createdAt']! as String).toUtc();
        final serverFields = {
          'created_at': serverDate.toIso8601String(),
          'status': status,
        };
        final items = (sale['items'] as List<dynamic>? ?? const [])
            .map((value) => Map<String, Object>.from(value as Map))
            .toList(growable: false);
        final alreadyStored = await transaction.query(
          'queued_sales',
          columns: ['idempotency_key'],
          where: 'owner_id = ? AND server_transaction_id = ?',
          whereArgs: [ownerId, transactionId],
          limit: 1,
        );
        if (alreadyStored.isNotEmpty) {
          // Refresh existing orders in case their items were corrected on the server.
          await transaction.update(
            'queued_sales',
            {
              ...serverFields,
              if (items.isNotEmpty) 'items_json': jsonEncode(items),
            },
            where: 'owner_id = ? AND server_transaction_id = ?',
            whereArgs: [ownerId, transactionId],
          );
          continue;
        }
        final unmatchedLocalSales = await transaction.query(
          'queued_sales',
          where:
              'owner_id = ? AND status = ? AND sync_eligible = 1 AND server_transaction_id IS NULL AND idempotency_key NOT LIKE ?',
          whereArgs: [ownerId, 'SYNCED', 'server:%'],
        );
        Map<String, Object?>? match;
        var nearestMatch = const Duration(days: 36500);
        for (final candidate in unmatchedLocalSales) {
          final candidateItems = (jsonDecode(candidate['items_json']! as String)
                  as List<dynamic>)
              .map((value) => Map<String, Object>.from(value as Map))
              .toList(growable: false);
          if (!_sameSaleItems(items, candidateItems)) continue;
          final candidateDate =
              DateTime.parse(candidate['created_at']! as String).toUtc();
          final difference = serverDate.difference(candidateDate).abs();
          if (difference < nearestMatch) {
            match = candidate;
            nearestMatch = difference;
          }
        }
        if (match != null) {
          await transaction.update(
            'queued_sales',
            {...serverFields, 'server_transaction_id': transactionId},
            where: 'idempotency_key = ?',
            whereArgs: [match['idempotency_key']],
          );
          continue;
        }
        await transaction.insert('queued_sales', {
          'idempotency_key': 'server:$transactionId',
          'owner_id': ownerId,
          'items_json': jsonEncode(items),
          ...serverFields,
          'attempt_count': 0,
          'sync_eligible': 0,
          'server_transaction_id': transactionId,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    _ordersChanged.add(null);
  }

  bool _sameSaleItems(
    List<Map<String, Object>> left,
    List<Map<String, Object>> right,
  ) {
    if (left.length != right.length) return false;
    String signature(Map<String, Object> item) {
      final children =
          (item['children'] as List? ?? const [])
              .map((child) => "${child['productId']}:${child['quantity']}")
              .toList()
            ..sort();
      return "${item['productId']}:${item['quantity']}:${item['unitPrice']}:$children";
    }

    final leftItems = left.map(signature).toList()..sort();
    final rightItems = right.map(signature).toList()..sort();
    for (var index = 0; index < leftItems.length; index++) {
      if (leftItems[index] != rightItems[index]) return false;
    }
    return true;
  }

  Future<void> saveSnapshot(
    String ownerId,
    String dataKey,
    Object value,
  ) async {
    await _database.insert('local_snapshots', {
      'owner_id': ownerId,
      'data_key': dataKey,
      'value_json': jsonEncode(value),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Object?> readSnapshot(String ownerId, String dataKey) async {
    final rows = await _database.query(
      'local_snapshots',
      columns: ['value_json'],
      where: 'owner_id = ? AND data_key = ?',
      whereArgs: [ownerId, dataKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first['value_json']! as String);
  }

  Future<void> saveProducts(
    String ownerId,
    List<Map<String, Object>> products,
  ) async {
    await _database.transaction((transaction) async {
      await transaction.delete(
        'catalog_products',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
      );
      final reserved = <String, int>{};
      final pending = await transaction.query(
        'queued_sales',
        where: 'owner_id=? AND status=?',
        whereArgs: [ownerId, 'PENDING'],
      );
      for (final sale in pending) {
        for (final entry
            in PackSale.inventoryQuantities(
              jsonDecode(sale['items_json']! as String) as List,
            ).entries) {
          reserved[entry.key] = (reserved[entry.key] ?? 0) + entry.value;
        }
      }
      final batch = transaction.batch();
      for (final product in products) {
        batch.insert('catalog_products', {
          'owner_id': ownerId,
          'product_id': product['id'],
          'name': product['name'],
          'sku': product['sku'],
          'price': product['sellingPrice'],
          'available_quantity': ((product['availableQuantity'] as num).toInt() -
                  (reserved[product['id']] ?? 0))
              .clamp(0, 2147483647),
          'image_url': product['imageUrl'],
          'metadata_json': jsonEncode(product),
        });
      }
      await batch.commit(noResult: true);
      await transaction.insert('local_snapshots', {
        'owner_id': ownerId,
        'data_key': 'server_catalog',
        'value_json': 'true',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _ordersChanged.add(null);
  }

  Future<List<Map<String, Object?>>> products(String ownerId) =>
      _database.query(
        'catalog_products',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
        orderBy: 'name',
      );

  Future<List<Map<String, Object?>>> localProducts(String ownerId) =>
      _database.query(
        'local_products',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
        orderBy: 'name COLLATE NOCASE',
      );

  Future<void> addLocalProduct({
    required String ownerId,
    required String productId,
    required String name,
    required String sku,
    required double price,
    required int availableQuantity,
  }) async {
    throw StateError('Products can only be created by an administrator.');
  }

  Future<bool> localSkuExists(String ownerId, String sku) async {
    final rows = await _database.query(
      'local_products',
      columns: ['product_id'],
      where: 'owner_id = ? AND LOWER(sku) = LOWER(?)',
      whereArgs: [ownerId, sku.trim()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<List<Map<String, String>>> offlineLocations() async {
    final rows = await _database.rawQuery('''
      SELECT location_id, location_name FROM local_profiles
      GROUP BY location_id, location_name
      ORDER BY location_name COLLATE NOCASE
    ''');
    return rows
        .map(
          (row) => <String, String>{
            'id': row['location_id']! as String,
            'name': row['location_name']! as String,
          },
        )
        .toList(growable: false);
  }

  Future<List<Map<String, Object?>>> cachedProductsForTesting() =>
      _database.rawQuery('''
        SELECT product_id, name, sku, MAX(price) AS price,
               MAX(available_quantity) AS available_quantity
        FROM catalog_products
        GROUP BY product_id, name, sku
        ORDER BY name COLLATE NOCASE
      ''');

  Future<Map<String, Object?>> exportSnapshot(String ownerId) => _database
      .transaction((transaction) => _exportSnapshot(transaction, ownerId));

  Future<Map<String, Object?>> _exportSnapshot(
    DatabaseExecutor database,
    String ownerId,
  ) async {
    await _linkLegacyAttendance(database, ownerId);
    final sales =
        (await database.query(
          'queued_sales',
          where: 'owner_id = ?',
          whereArgs: [ownerId],
          orderBy: 'created_at',
        )).map(QueuedSale.fromRow).toList();
    final locationRows = await database.query(
      'queued_location_events',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'captured_at',
    );
    final snapshots = await database.query(
      'local_snapshots',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'data_key',
    );
    final profileRows = await database.query(
      'local_profiles',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
    );
    final profileSnapshot = snapshots.where(
      (row) => row['data_key'] == 'promoter_profile',
    );
    final profile =
        profileSnapshot.isNotEmpty
            ? jsonDecode(profileSnapshot.first['value_json']! as String)
            : profileRows.isEmpty
            ? null
            : jsonDecode(profileRows.first['profile_json']! as String);
    final presenceRows = await database.query(
      'local_presence',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'checked_in_at',
    );
    return <String, Object?>{
      'attendanceDays': await database.query(
        'attendance_days',
        where: 'owner_id=?',
        whereArgs: [ownerId],
        orderBy: 'work_date',
      ),
      'ownerId': profile is Map ? profile['id'] ?? ownerId : ownerId,
      'presence': presenceRows,
      'exportedAtUtc': DateTime.now().toUtc().toIso8601String(),
      'profile': profile,
      'products': await database.query(
        'catalog_products',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
      ),
      'localProducts': await database.query(
        'local_products',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
      ),
      'sales': sales
          .map(
            (sale) => <String, Object?>{
              'saleId': sale.idempotencyKey,
              'accessId': sale.accessId,
              'serverTransactionId': sale.serverTransactionId,
              'createdAtUtc': sale.createdAt.toUtc().toIso8601String(),
              'status': sale.status,
              'items': sale.items,
              'attemptCount': sale.attemptCount,
              'lastError': sale.lastError,
            },
          )
          .toList(growable: false),
      'snapshots': snapshots
          .map(
            (row) => <String, Object?>{
              'key': row['data_key'],
              'updatedAtUtc': row['updated_at'],
              'value': jsonDecode(row['value_json']! as String),
            },
          )
          .toList(growable: false),
      'locationEvents': locationRows
          .map(
            (row) => <String, Object?>{
              'eventId': row['event_id'],
              'status': row['status'],
              'capturedAt': row['captured_at'],
              'attendanceDayId': row['attendance_day_id'],
              'serverStatus': row['server_status'],
              'event': jsonDecode(row['event_json']! as String),
            },
          )
          .toList(growable: false),
    };
  }

  Future<void> saveOfflineAccess({
    required String ownerId,
    required String loginName,
    required Map<String, dynamic> profile,
    required String locationId,
    required String locationName,
    required String passwordSalt,
    required String passwordVerifier,
  }) async {
    await saveSnapshot(ownerId, 'promoter_profile', profile);
    await _database.insert('local_profiles', {
      'owner_id': ownerId,
      'login_name': loginName.trim(),
      'profile_json': jsonEncode(profile),
      'location_id': locationId,
      'location_name': locationName,
      'password_salt': passwordSalt,
      'password_verifier': passwordVerifier,
      'saved_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> saveProfile(String ownerId, Map<String, dynamic> profile) async {
    await saveSnapshot(ownerId, 'promoter_profile', profile);
    final locationId = profile['locationId'] as String?;
    final locationName = profile['locationName'] as String?;
    if (locationId == null ||
        locationName == null ||
        locationId.isEmpty ||
        locationName.isEmpty) {
      await _database.delete(
        'local_profiles',
        where: 'owner_id = ?',
        whereArgs: [ownerId],
      );
      return;
    }
    await _database.update(
      'local_profiles',
      {
        'profile_json': jsonEncode(profile),
        'location_id': locationId,
        'location_name': locationName,
        'saved_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'owner_id = ?',
      whereArgs: [ownerId],
    );
  }

  Future<List<OfflineAccessAccount>> offlineAccessAccounts() async {
    final rows = await _database.rawQuery('''
      SELECT a.* FROM local_profiles a
      ORDER BY a.location_name COLLATE NOCASE, a.login_name COLLATE NOCASE
    ''');
    return rows.map(_offlineAccessAccount).toList(growable: false);
  }

  Future<OfflineAccessAccount?> offlineAccessAccount({
    required String loginName,
    required String locationId,
  }) async {
    final rows = await _database.query(
      'local_profiles',
      where: 'lower(login_name) = lower(?) AND location_id = ?',
      whereArgs: [loginName.trim(), locationId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _offlineAccessAccount(rows.first);
  }

  Future<Map<String, dynamic>?> localProfile(String ownerId) async {
    final snapshot = await readSnapshot(ownerId, 'promoter_profile');
    if (snapshot is Map) return Map<String, dynamic>.from(snapshot);
    final rows = await _database.query(
      'local_profiles',
      columns: ['profile_json'],
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(
      jsonDecode(rows.first['profile_json']! as String) as Map,
    );
  }

  OfflineAccessAccount _offlineAccessAccount(Map<String, Object?> row) =>
      OfflineAccessAccount(
        ownerId: row['owner_id']! as String,
        loginName: row['login_name']! as String,
        profile: Map<String, dynamic>.from(
          jsonDecode(row['profile_json']! as String) as Map,
        ),
        locationId: row['location_id']! as String,
        locationName: row['location_name']! as String,
        passwordSalt: row['password_salt']! as String,
        passwordVerifier: row['password_verifier']! as String,
      );

  Future<void> markSynced(
    String idempotencyKey, {
    String? serverTransactionId,
  }) async {
    await _database.transaction((transaction) async {
      if (serverTransactionId != null) {
        // History can cache a server copy before the upload response arrives.
        await transaction.delete(
          'queued_sales',
          where: '''
            idempotency_key = ? AND server_transaction_id = ?
            AND owner_id = (SELECT owner_id FROM queued_sales WHERE idempotency_key = ?)
          ''',
          whereArgs: [
            'server:$serverTransactionId',
            serverTransactionId,
            idempotencyKey,
          ],
        );
      }
      await transaction.update(
        'queued_sales',
        {
          'status': 'SYNCED',
          'last_error': null,
          if (serverTransactionId != null)
            'server_transaction_id': serverTransactionId,
        },
        where: 'idempotency_key = ?',
        whereArgs: [idempotencyKey],
      );
    });
    _ordersChanged.add(null);
  }

  Future<void> recordFailure(String idempotencyKey, String message) async {
    await _database.rawUpdate(
      '''
        UPDATE queued_sales SET attempt_count = attempt_count + 1, last_error = ?
        WHERE idempotency_key = ? AND status = 'PENDING'
      ''',
      [
        message.substring(0, message.length > 1000 ? 1000 : message.length),
        idempotencyKey,
      ],
    );
  }

  Future<void> markRejected(String idempotencyKey, String message) =>
      _markTerminal(idempotencyKey, 'REJECTED', message);

  Future<void> markForReview(String idempotencyKey, String message) =>
      _markTerminal(idempotencyKey, 'REQUIRES_REVIEW', message);

  Future<void> _markTerminal(String key, String status, String message) async {
    final changed = await _database.rawUpdate(
      '''
      UPDATE queued_sales SET status = ?, attempt_count = attempt_count + 1, last_error = ?
      WHERE idempotency_key = ? AND status = 'PENDING'
    ''',
      [
        status,
        message.substring(0, message.length > 1000 ? 1000 : message.length),
        key,
      ],
    );
    if (changed > 0) _ordersChanged.add(null);
  }

  Future<void> close() {
    unawaited(_ordersChanged.close());
    return _database.close();
  }

  static Future<void> _createPresenceTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS local_presence (
      presence_id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, access_id TEXT,
      location_id TEXT NOT NULL, location_name TEXT NOT NULL,
      checked_in_at TEXT NOT NULL, checked_out_at TEXT, attendance_day_id TEXT,
      checkin_synced INTEGER NOT NULL DEFAULT 0,
      checkout_synced INTEGER NOT NULL DEFAULT 0,
      FOREIGN KEY(owner_id,attendance_day_id) REFERENCES attendance_days(owner_id,id)
    )''');
    final columns = await db.rawQuery('PRAGMA table_info(local_presence)');
    final hasDay = columns.any(
      (column) => column['name'] == 'attendance_day_id',
    );
    final requiresGrant = columns.any(
      (column) => column['name'] == 'access_id' && column['notnull'] == 1,
    );
    if (!hasDay || requiresGrant) {
      final dayColumn = hasDay ? ',attendance_day_id' : '';
      await db.execute(
        'ALTER TABLE local_presence RENAME TO local_presence_legacy',
      );
      await _createPresenceTable(db);
      await db.execute('''INSERT INTO local_presence
        (presence_id,owner_id,access_id,location_id,location_name,checked_in_at,checked_out_at$dayColumn)
        SELECT presence_id,owner_id,access_id,location_id,location_name,checked_in_at,checked_out_at$dayColumn
        FROM local_presence_legacy''');
      await db.execute('DROP TABLE local_presence_legacy');
    } else {
      for (final field in ['checkout_synced', 'checkin_synced']) {
        if (!columns.any((column) => column['name'] == field)) {
          await db.execute(
            'ALTER TABLE local_presence ADD COLUMN $field INTEGER NOT NULL DEFAULT 0',
          );
        }
      }
      await db.execute(
        'UPDATE local_presence SET checkin_synced=1 WHERE checkout_synced=1 AND checkin_synced=0',
      );
    }
    await db.execute(
      '''CREATE UNIQUE INDEX IF NOT EXISTS local_presence_open_idx
      ON local_presence(owner_id) WHERE checked_out_at IS NULL''',
    );
  }

  static Future<void> _createLocationEventTables(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS attendance_days (
      owner_id TEXT NOT NULL,id TEXT NOT NULL,promoter_id TEXT NOT NULL,work_date TEXT NOT NULL,
      location_id TEXT,location_name TEXT,timezone TEXT NOT NULL,shift_start TEXT NOT NULL,shift_end TEXT NOT NULL,
      target_minutes INTEGER NOT NULL CHECK(target_minutes BETWEEN 1 AND 1440),
      presence_interval_minutes INTEGER NOT NULL DEFAULT 15 CHECK(presence_interval_minutes IN (1,5,10,15,30)),
      PRIMARY KEY(owner_id,id),UNIQUE(owner_id,promoter_id,work_date)
    )''');
    final dayColumns = await db.rawQuery('PRAGMA table_info(attendance_days)');
    if (!dayColumns.any((row) => row['name'] == 'presence_interval_minutes')) {
      await db.execute(
        '''ALTER TABLE attendance_days ADD COLUMN presence_interval_minutes
        INTEGER NOT NULL DEFAULT 15 CHECK(presence_interval_minutes IN (1,5,10,15,30))''',
      );
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS queued_location_events (
        event_id TEXT PRIMARY KEY,
        owner_id TEXT NOT NULL,
        event_json TEXT NOT NULL,
        captured_at TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('PENDING', 'SYNCED')),
        server_status TEXT,
        created_at TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        attendance_day_id TEXT,
        FOREIGN KEY(owner_id,attendance_day_id) REFERENCES attendance_days(owner_id,id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS queued_location_events_owner_status_idx ON queued_location_events(owner_id, status, captured_at)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS location_sequence (
        device_id TEXT PRIMARY KEY,
        last_sequence INTEGER NOT NULL CHECK (last_sequence >= 0)
      )
    ''');
  }

  static Future<void> _upgradeAttendanceEvents(DatabaseExecutor db) async {
    final columns =
        (await db.rawQuery(
          'PRAGMA table_info(queued_location_events)',
        )).map((r) => r['name']).toSet();
    if (columns.contains('attendance_day_id')) return;
    await db.execute(
      'ALTER TABLE queued_location_events RENAME TO queued_location_events_v12',
    );
    await _createLocationEventTables(db);
    await db.execute(
      '''INSERT INTO queued_location_events(event_id,owner_id,event_json,captured_at,status,server_status,created_at,attempt_count,last_error)
      SELECT event_id,owner_id,event_json,captured_at,status,server_status,created_at,attempt_count,last_error FROM queued_location_events_v12''',
    );
    await db.execute('DROP TABLE queued_location_events_v12');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS queued_location_events_owner_status_idx ON queued_location_events(owner_id,status,captured_at)',
    );
  }

  Future<Map<String, Object?>?> _linkDay(
    DatabaseExecutor db,
    String ownerId,
    Map<String, Object?> event,
  ) async {
    Map<String, Object?>? day;
    if (event['attendanceDay'] is Map)
      day = Map<String, Object?>.from(event['attendanceDay'] as Map);
    if (day == null) {
      final rows = await db.query(
        'local_snapshots',
        where: 'owner_id=? AND data_key=?',
        whereArgs: [ownerId, 'promoter_profile'],
      );
      if (rows.isEmpty) return null;
      final profile = PromoterProfile.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(rows.first['value_json']! as String) as Map,
        ),
      );
      final at = DateTime.tryParse(event['capturedAt']?.toString() ?? '');
      if (at == null) return null;
      day = LocalAttendanceDay.fromProfile(profile, at);
    }
    await db.insert('attendance_days', {
      'owner_id': ownerId,
      ...day,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return day;
  }

  static Future<void> _createOfflineAccessTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_profiles (
        owner_id TEXT PRIMARY KEY,
        login_name TEXT NOT NULL,
        profile_json TEXT NOT NULL,
        location_id TEXT NOT NULL,
        location_name TEXT NOT NULL,
        password_salt TEXT NOT NULL,
        password_verifier TEXT NOT NULL,
        saved_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS local_profiles_location_idx ON local_profiles(location_id, login_name)',
    );
  }

  static Future<void> _createLocalProductsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_products (
        owner_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        name TEXT NOT NULL,
        sku TEXT NOT NULL COLLATE NOCASE,
        price REAL NOT NULL CHECK (price >= 0),
        available_quantity INTEGER NOT NULL CHECK (available_quantity >= 0),
        created_at TEXT NOT NULL,
        PRIMARY KEY (owner_id, product_id),
        UNIQUE (owner_id, sku)
      )
    ''');
  }

  static Future<void> _createSnapshotsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_snapshots (
        owner_id TEXT NOT NULL,
        data_key TEXT NOT NULL,
        value_json TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (owner_id, data_key)
      )
    ''');
  }
}
