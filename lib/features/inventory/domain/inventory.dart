enum InventoryBalance {
  kiosk('KIOSK', 'Kiosk units'),
  boxes('BOXES', 'Sealed boxes'),
  loose('LOOSE_UNITS', 'Loose units');

  const InventoryBalance(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

class InventoryProduct {
  InventoryProduct.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      sku = json['sku'] as String,
      isMini = json['role'] == 'CHILD',
      unitsPerBox = json['unitsPerBox'] as int?,
      kioskStock = json['kioskStock'] as int,
      boxes = json['boxes'] as int,
      looseUnits = json['looseUnits'] as int;

  final String id;
  final String name;
  final String sku;
  final bool isMini;
  final int? unitsPerBox;
  final int kioskStock;
  final int boxes;
  final int looseUnits;

  String get unit => isMini ? 'minis' : 'units';
  bool get hasBackOfficeStock => unitsPerBox != null || isMini;

  int count(InventoryBalance balance) => switch (balance) {
    InventoryBalance.kiosk => kioskStock,
    InventoryBalance.boxes => boxes,
    InventoryBalance.loose => looseUnits,
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'sku': sku,
    'role': isMini ? 'CHILD' : 'PARENT',
    'unitsPerBox': unitsPerBox,
    'kioskStock': kioskStock,
    'boxes': boxes,
    'looseUnits': looseUnits,
  };
}

class InventorySnapshot {
  InventorySnapshot.fromJson(Map<String, dynamic> json)
    : locationId = json['locationId'] as String,
      locationName = json['locationName'] as String,
      mondayOnly = json['mondayOnly'] as bool,
      canUpdate = json['canUpdate'] as bool,
      products = (json['products'] as List<dynamic>)
          .map((row) => InventoryProduct.fromJson(row as Map<String, dynamic>))
          .toList(growable: false);

  final String locationId;
  final String locationName;
  final bool mondayOnly;
  final bool canUpdate;
  final List<InventoryProduct> products;

  Map<String, Object?> toJson() => {
    'locationId': locationId,
    'locationName': locationName,
    'mondayOnly': mondayOnly,
    'canUpdate': canUpdate,
    'products': products.map((product) => product.toJson()).toList(),
  };

  bool canCountAt(DateTime now) =>
      !mondayOnly ||
      now.toUtc().add(const Duration(hours: 5, minutes: 30)).weekday ==
          DateTime.monday;
}
