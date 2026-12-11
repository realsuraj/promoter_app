class SalesSummary {
  const SalesSummary({required this.todayRevenue, required this.unitsSold});

  final double todayRevenue;
  final int unitsSold;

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
  });

  final String id;
  final String name;
  final String sku;
  final double price;
  final int availableQuantity;
  final String? imageUrl;
  final bool localOnly;

  factory Product.fromJson(Map<String, dynamic> json) => Product(
    id: json['id'].toString(),
    name: json['name'] as String,
    sku: json['sku'] as String,
    price: (json['sellingPrice'] as num).toDouble(),
    availableQuantity: (json['availableQuantity'] as num?)?.toInt() ?? 0,
    imageUrl: json['imageUrl'] as String?,
    localOnly: json['localOnly'] as bool? ?? false,
  );
}
