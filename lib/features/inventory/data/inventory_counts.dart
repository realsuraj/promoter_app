import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../domain/inventory.dart';

class InventoryCount {
  const InventoryCount({
    required this.id,
    required this.locationId,
    required this.product,
    required this.balance,
    required this.quantity,
    this.review,
  });

  factory InventoryCount.fromRow(Map<String, Object?> row) => InventoryCount(
    id: row['id'] as String,
    locationId: row['location_id'] as String,
    product: InventoryProduct.fromJson(
      jsonDecode(row['product_json'] as String) as Map<String, dynamic>,
    ),
    balance: InventoryBalance.values.byName(row['balance'] as String),
    quantity: row['quantity'] as int,
    review: row['review'] as String?,
  );

  final String id;
  final String locationId;
  final InventoryProduct product;
  final InventoryBalance balance;
  final int quantity;
  final String? review;
}

class InventoryCounts {
  InventoryCounts(this._db);

  static Future<void> create(DatabaseExecutor db) => db.execute('''
    CREATE TABLE IF NOT EXISTS inventory_counts (
      id TEXT PRIMARY KEY,
      owner_id TEXT NOT NULL,
      location_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      product_json TEXT NOT NULL,
      balance TEXT NOT NULL,
      quantity INTEGER NOT NULL CHECK (quantity BETWEEN 0 AND 2147483647),
      review TEXT,
      UNIQUE (owner_id, location_id, product_id, balance)
    )
  ''');

  final Database _db;

  Future<List<InventoryCount>> entries(String owner) async =>
      (await _db.query(
        'inventory_counts',
        where: 'owner_id=?',
        whereArgs: [owner],
        orderBy: 'rowid',
      )).map(InventoryCount.fromRow).toList();

  Future<void> add(String owner, InventoryCount entry) async {
    try {
      await _insert(_db, owner, entry);
    } on DatabaseException catch (error) {
      if (error.isUniqueConstraintError()) throw _duplicateCount();
      rethrow;
    }
  }

  Future<void> addAll(String owner, List<InventoryCount> entries) async {
    try {
      await _db.transaction((transaction) async {
        for (final entry in entries) {
          await _insert(transaction, owner, entry);
        }
      });
    } on DatabaseException catch (error) {
      if (error.isUniqueConstraintError()) throw _duplicateCount();
      rethrow;
    }
  }

  StateError _duplicateCount() => StateError(
    'This balance already has a saved count waiting for sync or review.',
  );

  Future<int> _insert(
    DatabaseExecutor db,
    String owner,
    InventoryCount entry,
  ) => db.insert('inventory_counts', {
    'id': entry.id,
    'owner_id': owner,
    'location_id': entry.locationId,
    'product_id': entry.product.id,
    'product_json': jsonEncode(entry.product.toJson()),
    'balance': entry.balance.name,
    'quantity': entry.quantity,
  });

  Future<void> review(String owner, String id, String message) async {
    await _db.update(
      'inventory_counts',
      {'review': message},
      where: 'owner_id=? AND id=?',
      whereArgs: [owner, id],
    );
  }

  Future<void> remove(
    String owner,
    String id, {
    bool reviewOnly = false,
  }) async {
    await _db.delete(
      'inventory_counts',
      where:
          reviewOnly
              ? 'owner_id=? AND id=? AND review IS NOT NULL'
              : 'owner_id=? AND id=?',
      whereArgs: [owner, id],
    );
  }
}
