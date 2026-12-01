import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Article du panier (copie des infos utiles : le panier reste lisible hors ligne)
class CartItem {
  final String productId;
  final String? variantId;
  final String name;
  final String? variantLabel;
  final String? photo;
  final int price;
  final String shopId;
  final String shopName;

  /// Part payée à la commande (définie par la boutique), le reste à la livraison
  final int prepayPercent;

  /// Prix négocié avec la boutique : offre acceptée ([price] = prix convenu), prix affiché d'origine,
  /// quantité maximale au prix convenu et fin de la réservation (ISO)
  final String? dealId;
  final int? listPrice;
  final int? dealQty;
  final String? dealExpiresAt;
  int qty;
  CartItem({
    required this.productId,
    this.variantId,
    required this.name,
    this.variantLabel,
    this.photo,
    required this.price,
    required this.shopId,
    required this.shopName,
    this.qty = 1,
    this.prepayPercent = 100,
    this.dealId,
    this.listPrice,
    this.dealQty,
    this.dealExpiresAt,
  });

  bool get negotiated => dealId != null;

  /// Réservation du prix négocié terminée (le serveur le refusera à la commande)
  bool get dealExpired =>
      dealExpiresAt != null &&
      (DateTime.tryParse(dealExpiresAt!)?.isBefore(DateTime.now()) ?? false);

  int get subtotal => price * qty;

  /// Montant à payer à la commande (arrondi au franc)
  int get dueNow => prepayPercent >= 100
      ? subtotal
      : (subtotal * prepayPercent / 100).round();
  int get dueOnDelivery => subtotal - dueNow;

  /// Une ligne au prix négocié reste distincte de la même référence au prix affiché
  String get key => '$productId:${variantId ?? ''}:${dealId ?? ''}';
  Map<String, dynamic> toJson() => {
    'productId': productId,
    'variantId': variantId,
    'name': name,
    'variantLabel': variantLabel,
    'photo': photo,
    'price': price,
    'shopId': shopId,
    'shopName': shopName,
    'qty': qty,
    'prepayPercent': prepayPercent,
    if (dealId != null) ...{
      'dealId': dealId,
      'listPrice': listPrice,
      'dealQty': dealQty,
      'dealExpiresAt': dealExpiresAt,
    },
  };
  factory CartItem.fromJson(Map<String, dynamic> j) => CartItem(
    productId: j['productId'],
    variantId: j['variantId'],
    name: j['name'],
    variantLabel: j['variantLabel'],
    photo: j['photo'],
    price: (j['price'] as num).toInt(),
    shopId: j['shopId'],
    shopName: j['shopName'],
    qty: (j['qty'] as num).toInt(),
    prepayPercent: (j['prepayPercent'] as num?)?.toInt() ?? 100,
    dealId: j['dealId'] as String?,
    listPrice: (j['listPrice'] as num?)?.toInt(),
    dealQty: (j['dealQty'] as num?)?.toInt(),
    dealExpiresAt: j['dealExpiresAt'] as String?,
  );
}

/// Panier : accessible sans compte, gardé sur le téléphone ; la connexion est demandée à la commande
class Cart extends ChangeNotifier {
  Cart._();
  static final instance = Cart._();
  final List<CartItem> items = [];

  int get count => items.fold(0, (t, i) => t + i.qty);
  int get total => items.fold(0, (t, i) => t + i.qty * i.price);
  int get dueNow => items.fold(0, (t, i) => t + i.dueNow);
  int get dueOnDelivery => items.fold(0, (t, i) => t + i.dueOnDelivery);

  /// Articles groupés par boutique (une livraison VITE par boutique)
  Map<String, List<CartItem>> get byShop {
    final m = <String, List<CartItem>>{};
    for (final i in items) {
      m.putIfAbsent(i.shopId, () => []).add(i);
    }
    return m;
  }

  Future<void> load() async {
    final raw = (await SharedPreferences.getInstance()).getString('cart');
    if (raw == null) return;
    try {
      items
        ..clear()
        ..addAll(
          (jsonDecode(raw) as List).map(
            (e) => CartItem.fromJson(Map<String, dynamic>.from(e)),
          ),
        );
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save() async {
    (await SharedPreferences.getInstance()).setString(
      'cart',
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  void add(CartItem item) {
    final found = items.where((i) => i.key == item.key).firstOrNull;
    if (found != null) {
      found.qty = _cap(found, found.qty + item.qty);
    } else {
      items.add(item);
    }
    _save();
  }

  void setQty(CartItem item, int qty) {
    if (qty <= 0) {
      items.remove(item);
    } else {
      item.qty = _cap(item, qty);
    }
    _save();
  }

  /// Prix négocié : quantité limitée à celle convenue avec la boutique
  int _cap(CartItem i, int qty) =>
      i.dealQty != null && qty > i.dealQty! ? i.dealQty! : qty;

  bool hasDeal(String dealId) => items.any((i) => i.dealId == dealId);

  void clear() {
    items.clear();
    _save();
  }
}
