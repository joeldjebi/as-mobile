import 'package:adjame_smart/cart.dart';
import 'package:adjame_smart/screens/cart_screen.dart';
import 'package:adjame_smart/screens/deals_screen.dart';
import 'package:adjame_smart/theme.dart';
import 'package:adjame_smart/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget app(Widget child) => MaterialApp(
  theme: buildTheme(),
  home: MediaQuery(
    data: const MediaQueryData(size: Size(390, 844)),
    child: child,
  ),
);

String inHours(int h) =>
    DateTime.now().add(Duration(hours: h)).toUtc().toIso8601String();

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('Fourchette et statuts du marchandage', () {
    expect(dealRange(6500), (3250, 6499));
    final late = {'status': 'PENDING', 'expiresAt': inHours(-1)};
    expect(dealIsLive(late), isFalse);
    expect(dealStatus(late), 'EXPIRED');
    final pending = {'status': 'PENDING', 'expiresAt': inHours(5)};
    expect(dealStatus(pending), 'PENDING');
    expect(pendingDealsCount([pending, late]), 1);
    expect(dealBadge(pending, shop: true).$1, 'À répondre');
    final counter = {
      'status': 'COUNTERED',
      'counterPrice': 5950,
      'expiresAt': inHours(5),
    };
    expect(dealBadge(counter).$1, 'La boutique propose ${formatMoney(5950)}');
  });

  test('Panier : ligne au prix négocié distincte et quantité plafonnée', () {
    Cart.instance.items.clear();
    Cart.instance.add(
      CartItem(
        productId: 'p1',
        name: 'Pagne wax',
        price: 6500,
        shopId: 's1',
        shopName: 'Awa Pagnes',
      ),
    );
    Cart.instance.add(
      CartItem(
        productId: 'p1',
        name: 'Pagne wax',
        price: 5950,
        shopId: 's1',
        shopName: 'Awa Pagnes',
        qty: 2,
        dealId: 'd1',
        listPrice: 6500,
        dealQty: 2,
        dealExpiresAt: inHours(20),
      ),
    );
    expect(Cart.instance.items.length, 2);
    final deal = Cart.instance.items.last;
    Cart.instance.setQty(deal, 5);
    expect(deal.qty, 2);
    expect(Cart.instance.total, 6500 + 2 * 5950);
    final copy = CartItem.fromJson(deal.toJson());
    expect(copy.dealId, 'd1');
    expect(copy.listPrice, 6500);
    expect(copy.dealExpired, isFalse);
  });

  testWidgets('Panier : prix négocié affiché, prix affiché barré', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    Cart.instance.items.clear();
    Cart.instance.add(
      CartItem(
        productId: 'p1',
        name: 'Pagne wax',
        price: 5950,
        shopId: 's1',
        shopName: 'Awa Pagnes',
        qty: 2,
        dealId: 'd1',
        listPrice: 6500,
        dealQty: 2,
        dealExpiresAt: inHours(20),
      ),
    );
    await t.pumpWidget(app(CartScreen(onBrowse: () {})));
    await t.pump();
    expect(find.text('Prix négocié'), findsOneWidget);
    expect(find.textContaining('${formatMoney(5950)} l’unité'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Fiche produit : contre-proposition de la boutique', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    await t.pumpWidget(
      app(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: DealPanel(
              deal: {
                'id': 'd1',
                'productId': 'p1',
                'status': 'COUNTERED',
                'qty': 1,
                'price': 4500,
                'listPrice': 6500,
                'counterPrice': 5950,
                'expiresAt': inHours(20),
              },
              product: const {'id': 'p1', 'name': 'Pagne wax'},
              onChanged: () {},
              onPropose: () {},
              onAdded: () {},
            ),
          ),
        ),
      ),
    );
    expect(
      find.text('La boutique propose ${formatMoney(5950)}'),
      findsOneWidget,
    );
    expect(find.text('Accepter ${formatMoney(5950)}'), findsOneWidget);
    expect(find.text('Refuser'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
