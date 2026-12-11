import '../../sales/data/offline_sales_queue.dart';
import 'access_file_codec.dart';
import '../../../core/network/api_client.dart';

class OfflineAccessService {
  OfflineAccessService({required Future<OfflineSalesQueue> queue})
    : _queue = queue;
  Future<OfflineSalesQueue>? _queue;

  Future<OfflineSalesQueue> _openQueue() async {
    final pending = _queue ??= OfflineSalesQueue.open();
    try {
      return await pending;
    } catch (_) {
      _queue = null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> importFile(
    List<int> bytes,
    String password, {
    String? expectedOwnerId,
  }) async {
    final package = await AccessFileCodec.unlock(bytes, password);
    final profile = package['profile'] as Map;
    if (expectedOwnerId != null && profile['id'] != expectedOwnerId) {
      throw StateError('This access file belongs to a different candidate.');
    }
    await (await _openQueue()).importAccessPackage(package);
    return package;
  }

  Future<bool> hasAccess(String ownerId, String accessId) async {
    final grant = await (await _openQueue()).readSnapshot(
      ownerId,
      'access_grant',
    );
    return grant is Map && grant['accessId'] == accessId;
  }

  Future<void> cacheOnlineProfile(ApiClient api, String ownerId) async {
    final queue = await _openQueue();
    final profile = await api.getPromoterProfile();
    await queue.saveProfile(ownerId, profile.toJson());
    final products = await api.getProducts();
    await queue.saveProducts(
      ownerId,
      products
          .map(
            (product) => <String, Object>{
              'id': product.id,
              'name': product.name,
              'sku': product.sku,
              'sellingPrice': product.price,
              'availableQuantity': product.availableQuantity,
              'imageUrl': product.imageUrl ?? '',
            },
          )
          .toList(),
    );
  }
}
