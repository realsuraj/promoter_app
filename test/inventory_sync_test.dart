import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/inventory/data/inventory_counts.dart';
import 'package:promoter_kiosk/features/inventory/data/inventory_sync.dart';
import 'package:promoter_kiosk/features/inventory/domain/inventory.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Tokens extends TokenStore {
  _Tokens() : super(const FlutterSecureStorage());
  String owner = 'promoter';

  @override
  Future<bool> isOfflineSession() async => false;

  @override
  Future<String?> userId() async => owner;
}

class _Api extends ApiClient {
  _Api(super.tokens);
  bool offline = false;
  bool loseReply = false;
  bool conflicting = false;
  final attempts = <String>[];
  final accepted = <String>{};
  int stock = 20;

  @override
  Future<InventorySnapshot> getInventory({String? ownerId}) async {
    if (offline) throw DioException(requestOptions: RequestOptions());
    return InventorySnapshot.fromJson({
      'locationId': 'loc',
      'locationName': 'Kiosk',
      'mondayOnly': false,
      'canUpdate': true,
      'products': [
        {
          'id': 'mini',
          'name': 'Cocoa',
          'sku': 'SKU',
          'role': 'CHILD',
          'unitsPerBox': 430,
          'kioskStock': 4,
          'boxes': 1,
          'looseUnits': stock,
        },
      ],
    });
  }

  @override
  Future<void> saveInventoryCount({
    String? ownerId,
    required String submissionId,
    required String locationId,
    required InventoryProduct product,
    required InventoryBalance balance,
    required int count,
  }) async {
    expect(ownerId, 'promoter');
    expect(locationId, 'loc');
    attempts.add(submissionId);
    if (offline) throw DioException(requestOptions: RequestOptions());
    if (conflicting) {
      final options = RequestOptions();
      throw DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: 409,
          data: {'message': 'Stock changed. Recount the loose units.'},
        ),
      );
    }
    if (accepted.add(submissionId)) stock = count;
    if (loseReply) throw DioException(requestOptions: RequestOptions());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory temp;
  late String path;
  late OfflineSalesQueue storage;
  late InventorySync sync;
  late _Tokens tokens;
  late _Api api;

  Future<void> open() async {
    storage = await OfflineSalesQueue.open(databaseFile: path);
    sync = InventorySync(
      queue: Future.value(storage),
      api: api,
      tokens: tokens,
      onKioskStockChanged: () {},
    );
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('promoter-inventory-');
    path = '${temp.path}/app.db';
    tokens = _Tokens();
    api = _Api(tokens);
    await open();
    await sync.synchronize();
  });

  tearDown(() async {
    await sync.close();
    await storage.close();
    await temp.delete(recursive: true);
  });

  Future<void> saveCount() async {
    final snapshot = (await sync.read()).snapshot!;
    await sync.stage(
      'promoter',
      snapshot,
      InventoryCount(
        id: 'same-request',
        locationId: snapshot.locationId,
        product: snapshot.products.single,
        balance: InventoryBalance.loose,
        quantity: 14,
      ),
    );
  }

  test('upgrading SQLite from version 17 keeps saved app data', () async {
    await storage.saveSnapshot('promoter', 'retained', {'value': 42});
    await sync.close();
    await storage.close();
    final db = await databaseFactory.openDatabase(path);
    await db.execute('DROP TABLE inventory_counts');
    await db.setVersion(17);
    await db.close();

    await open();
    expect(await storage.readSnapshot('promoter', 'retained'), {'value': 42});
    await saveCount();
    expect((await sync.read()).entries.single.quantity, 14);
  });

  test(
    'reopens the SQLite queue and retries an accepted count with the same key',
    () async {
      api.offline = true;
      await saveCount();
      await sync.synchronize();
      expect((await sync.read()).entries.single.quantity, 14);
      expect((await sync.read()).snapshot!.products.single.looseUnits, 20);
      await sync.close();
      await storage.close();
      await open();
      expect((await sync.read()).entries.single.id, 'same-request');

      tokens.owner = 'another-promoter';
      await sync.synchronize(pendingOnly: true);
      expect((await sync.read()).entries, isEmpty);
      expect(api.attempts, ['same-request']);

      tokens.owner = 'promoter';
      api.offline = false;
      api.loseReply = true;
      await sync.synchronize();
      expect((await sync.read()).entries, hasLength(1));
      api.loseReply = false;
      await sync.synchronize();
      expect((await sync.read()).entries, isEmpty);
      expect((await sync.read()).snapshot!.products.single.looseUnits, 14);
      expect(api.attempts, ['same-request', 'same-request', 'same-request']);
      expect(api.accepted, {'same-request'});
    },
  );

  test('requires review when the server rejects a stale count', () async {
    await saveCount();
    api.conflicting = true;
    api.stock = 9;
    await sync.synchronize();
    final state = await sync.read();
    expect(state.snapshot!.products.single.looseUnits, 9);
    expect(
      state.entries.single.review,
      'Stock changed. Recount the loose units.',
    );
    await sync.synchronize();
    expect(api.attempts, ['same-request']);
    await sync.discardReview('same-request');
    expect((await sync.read()).entries, isEmpty);
  });
}
