enum InventoryBalance {
  kiosk('KIOSK', 'Kiosk units'),
  boxes('BOXES', 'Cartons'),
  loose('PCS', 'Pcs');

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
      looseUnits = (json['pcs'] ?? json['looseUnits']) as int;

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
    'pcs': looseUnits,
  };
}

class InventorySnapshot {
  InventorySnapshot.fromJson(Map<String, dynamic> json)
    : locationId = json['locationId'] as String,
      locationName = json['locationName'] as String,
      locationCity = json['locationCity'] as String?,
      schedule = InventoryUpdateSchedule.fromJson(
        (json['schedule'] as Map<String, dynamic>?) ?? const {},
      ),
      products = (json['products'] as List<dynamic>)
          .map((row) => InventoryProduct.fromJson(row as Map<String, dynamic>))
          .toList(growable: false);

  final String locationId;
  final String locationName;
  final String? locationCity;
  final InventoryUpdateSchedule schedule;
  bool get canUpdate => schedule.allowsToday;
  final List<InventoryProduct> products;

  Map<String, Object?> toJson() => {
    'locationId': locationId,
    'locationName': locationName,
    'locationCity': locationCity,
    'schedule': schedule.toJson(),
    'products': products.map((product) => product.toJson()).toList(),
  };
}

class InventoryUpdateSchedule {
  InventoryUpdateSchedule.fromJson(Map<String, dynamic> json)
    : frequency = json['frequency'] as String? ?? 'DAILY',
      weekday = json['weekday'] as int? ?? DateTime.monday,
      monthDay = json['monthDay'] as int? ?? 1;

  final String frequency;
  final int weekday;
  final int monthDay;

  DateTime get _today {
    final now = DateTime.now().toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    return DateTime.utc(now.year, now.month, now.day);
  }

  bool allows(DateTime date) => switch (frequency) {
    'WEEKLY' => date.weekday == weekday,
    'MONTHLY' =>
      date.day ==
          monthDay.clamp(1, DateTime.utc(date.year, date.month + 1, 0).day),
    _ => true,
  };

  bool get allowsToday => allows(_today);

  DateTime get nextUpdateDate {
    var date = _today;
    while (!allows(date)) {
      date = date.add(const Duration(days: 1));
    }
    return date;
  }

  Map<String, Object> toJson() => {
    'frequency': frequency,
    'weekday': weekday,
    'monthDay': monthDay,
  };
}
