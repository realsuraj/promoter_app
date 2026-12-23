import 'dart:convert';

class SalesSummary {
  const SalesSummary({
    required this.todayRevenue,
    required this.unitsSold,
    this.incentiveAmount,
  });

  final double todayRevenue;
  final int unitsSold;
  final double? incentiveAmount;

  factory SalesSummary.fromJson(Map<String, dynamic> json) => SalesSummary(
    todayRevenue: (json['todayRevenue'] as num?)?.toDouble() ?? 0,
    unitsSold: (json['unitsSold'] as num?)?.toInt() ?? 0,
  );
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.sku,
    required this.price,
    required this.availableQuantity,
    this.imageUrl,
    this.localOnly = false,
    this.role = 'PARENT',
    this.totalQuantity = 1,
    this.parentIds = const [],
  });

  final String id;
  final String name;
  final String sku;
  final double price;
  final int availableQuantity;
  final String? imageUrl;
  final bool localOnly;
  final String role;
  final int totalQuantity;
  final List<String> parentIds;
  bool get isChild => role == 'CHILD';

  factory Product.fromJson(Map<String, dynamic> json) => Product(
    id: json['id'].toString(),
    name: json['name'] as String,
    sku: json['sku'] as String,
    price: (json['sellingPrice'] as num).toDouble(),
    availableQuantity: (json['availableQuantity'] as num?)?.toInt() ?? 0,
    imageUrl: json['imageUrl'] as String?,
    localOnly: json['localOnly'] as bool? ?? false,
    role: json['role'] as String? ?? 'PARENT',
    totalQuantity: (json['totalQuantity'] as num?)?.toInt() ?? 1,
    parentIds: (json['parentIds'] as List? ?? const []).cast<String>(),
  );

  factory Product.fromDatabase(Map<String, Object?> row) {
    final metadata = jsonDecode(row['metadata_json'] as String? ?? '{}') as Map;
    return Product.fromJson({
      ...Map<String, dynamic>.from(metadata),
      'id': row['product_id'],
      'name': row['name'],
      'sku': row['sku'],
      'sellingPrice': row['price'],
      'availableQuantity': row['available_quantity'],
      'imageUrl': row['image_url'],
    });
  }

  Map<String, Object> toCatalogJson() => {
    'id': id,
    'name': name,
    'sku': sku,
    'sellingPrice': price,
    'availableQuantity': availableQuantity,
    'imageUrl': imageUrl ?? '',
    'role': role,
    'totalQuantity': totalQuantity,
    'parentIds': parentIds,
  };
}
