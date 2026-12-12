import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import '../../../core/utils/csv_codec.dart';

class AccessFileCodec {
  static Future<Map<String, dynamic>> unlock(
    List<int> bytes,
    String password,
  ) async {
    if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
      throw StateError(
        'Choose an administrator access file smaller than 10 MB.',
      );
    }
    try {
      final records = CsvCodec.decode(utf8.decode(bytes));
      const columns = [
        'format',
        'version',
        'kdf',
        'iterations',
        'salt',
        'nonce',
        'ciphertext',
      ];
      if (records.length != 2 ||
          records.first.length != columns.length ||
          records.first.join(',') != columns.join(',') ||
          records.last.length != columns.length) {
        throw StateError(
          'Choose the CSV access file supplied by your administrator.',
        );
      }
      final envelope = Map<String, dynamic>.fromIterables(
        columns,
        records.last,
      );
      envelope['version'] = int.tryParse(envelope['version'] as String);
      envelope['iterations'] = int.tryParse(envelope['iterations'] as String);
      if (envelope['format'] != 'kiosk-access' ||
          envelope['version'] != 1 ||
          envelope['kdf'] != 'PBKDF2-SHA256' ||
          envelope['iterations'] != 210000) {
        throw StateError('This is not a supported administrator access CSV.');
      }
      final salt = base64Decode(envelope['salt'] as String);
      final nonce = base64Decode(envelope['nonce'] as String);
      final encrypted = base64Decode(envelope['ciphertext'] as String);
      if (salt.length != 16 || nonce.length != 12 || encrypted.length < 16) {
        throw StateError(
          'The access file is damaged. Ask your administrator for a new file.',
        );
      }
      final key = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 210000,
        bits: 256,
      ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
      final plaintext = await AesGcm.with256bits().decrypt(
        SecretBox(
          encrypted.sublist(0, encrypted.length - 16),
          nonce: nonce,
          mac: Mac(encrypted.sublist(encrypted.length - 16)),
        ),
        secretKey: key,
      );
      final decoded = jsonDecode(utf8.decode(plaintext));
      if (decoded is! Map)
        throw StateError('The access file has invalid contents.');
      final package = Map<String, dynamic>.from(decoded);
      validate(package);
      return package;
    } on SecretBoxAuthenticationError {
      throw StateError(
        'The password is incorrect or the access file has been changed.',
      );
    } on FormatException {
      throw StateError(
        'Choose the CSV access file supplied by your administrator.',
      );
    } on TypeError {
      throw StateError(
        'The access file is incomplete. Ask your administrator for a new file.',
      );
    }
  }

  static void validate(Map<String, dynamic> package) {
    if (package['format'] != 'kiosk-candidate-access' ||
        package['version'] != 1) {
      throw StateError('The access file has an unsupported format.');
    }
    _text(package['accessId'], 36);
    if (package['issuedAtUtc'] is! String ||
        DateTime.tryParse(package['issuedAtUtc'] as String) == null) {
      throw StateError('The access file has an invalid issue date.');
    }
    final profile = package['profile'];
    if (profile is! Map)
      throw StateError('The access file has no candidate profile.');
    for (final field in [
      'id',
      'employeeCode',
      'fullName',
      'locationId',
      'locationName',
    ]) {
      _text(profile[field], field == 'id' ? 36 : 160);
    }
    final products = package['products'];
    if (products is! List || products.isEmpty || products.length > 5000) {
      throw StateError(
        'The administrator must assign products in the access file.',
      );
    }
    final productIds = <String>{};
    final skus = <String>{};
    for (final product in products) {
      if (product is! Map)
        throw StateError('The access file contains an invalid product.');
      _text(product['id'], 36);
      _text(product['sku'], 80);
      _text(product['name'], 160);
      final imageUrl = product['imageUrl'];
      if (imageUrl != null && imageUrl is! String) {
        throw StateError('The access file contains an invalid product image.');
      }
      final price = product['sellingPrice'];
      final stock = product['availableQuantity'];
      final role = product['role'] ?? 'PARENT';
      final totalQuantity = product['totalQuantity'] ?? 1;
      final parentIds = product['parentIds'] ?? const [];
      if (!['PARENT', 'CHILD'].contains(role) ||
          totalQuantity is! int ||
          totalQuantity < 1 ||
          totalQuantity > 1000000 ||
          parentIds is! List ||
          parentIds.any((id) => id is! String) ||
          parentIds.toSet().length != parentIds.length ||
          (role == 'CHILD' && parentIds.isEmpty) ||
          (role == 'PARENT' && parentIds.isNotEmpty)) {
        throw StateError(
          'The access file has invalid parent/child product data.',
        );
      }
      if (price is! num ||
          !price.isFinite ||
          price < 0 ||
          price > 9999999999.99 ||
          stock is! int ||
          stock < 0 ||
          !productIds.add(product['id'] as String) ||
          !skus.add((product['sku'] as String).toLowerCase())) {
        throw StateError('The access file has invalid or duplicate products.');
      }
    }
    for (final product in products) {
      for (final id in (product as Map)['parentIds'] as List? ?? const []) {
        if (!products.any(
          (parent) =>
              parent is Map &&
              parent['id'] == id &&
              (parent['role'] ?? 'PARENT') == 'PARENT',
        )) {
          throw StateError(
            'A child product is missing its assigned parent. Import a complete access file.',
          );
        }
      }
    }
    final acknowledged = package['acknowledgedSales'];
    if (acknowledged is! List ||
        acknowledged.any(
          (item) =>
              item is! Map ||
              item['saleId'] is! String ||
              ![
                'CONFIRMED',
                'REJECTED',
                'REQUIRES_REVIEW',
              ].contains(item['status']),
        )) {
      throw StateError('The access file has invalid sales acknowledgements.');
    }
  }

  static void _text(Object? value, int maximum) {
    if (value is! String || value.trim().isEmpty || value.length > maximum) {
      throw StateError('The administrator access file is incomplete.');
    }
  }
}
