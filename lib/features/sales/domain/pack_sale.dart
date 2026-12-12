import 'models.dart';

class PackSale {
  static Map<String, int> inventoryQuantities(Iterable<dynamic> items) {
    final quantities = <String, int>{};
    void add(Map item) {
      final quantity = item['quantity'];
      final id = item['productId'];
      if (id is! String ||
          quantity is! int ||
          quantity < 1 ||
          quantity > 1000000) {
        throw StateError('Enter a valid whole product quantity.');
      }
      quantities[id] = (quantities[id] ?? 0) + quantity;
    }

    for (final raw in items) {
      final item = raw as Map;
      add(item);
      for (final child in item['children'] as List? ?? const []) {
        add(child as Map);
      }
    }
    return quantities;
  }

  static void validate(List<Map<String, Object>> items, List<Product> catalog) {
    if (items.isEmpty || items.length > 50)
      throw StateError('Choose 1 to 50 parent products.');
    final seen = <String>{};
    for (final item in items) {
      final matches = catalog.where(
        (product) => product.id == item['productId'],
      );
      if (matches.isEmpty ||
          matches.first.isChild ||
          !seen.add(matches.first.id)) {
        throw StateError('Choose each parent product only once.');
      }
      final parent = matches.first;
      if (parent.price <= 0 || parent.price != item['unitPrice']) {
        throw StateError('Use the price from your administrator catalog.');
      }
      final packs = item['quantity'];
      if (packs is! int || packs < 1 || packs > 1000000)
        throw StateError('Enter a valid pack quantity.');
      final children = item['children'] as List? ?? const [];
      final allowed =
          catalog
              .where(
                (product) =>
                    product.isChild && product.parentIds.contains(parent.id),
              )
              .toList();
      final selected = <String>{};
      var count = 0;
      for (final raw in children) {
        final child = raw as Map;
        final id = child['productId'];
        final quantity = child['quantity'];
        if (!allowed.any((product) => product.id == id) ||
            !selected.add(id as String) ||
            quantity is! int ||
            quantity < 1) {
          throw StateError('Choose only children linked to ${parent.name}.');
        }
        count += quantity;
      }
      if (allowed.isNotEmpty && count != parent.totalQuantity * packs) {
        throw StateError(
          'Choose exactly ${parent.totalQuantity * packs} pieces for ${parent.name}.',
        );
      }
    }
    inventoryQuantities(items);
  }
}
