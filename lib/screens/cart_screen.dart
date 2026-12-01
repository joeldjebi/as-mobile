import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../cart.dart';
import '../theme.dart';
import '../widgets.dart';
import 'auth_screen.dart';
import 'orders_screen.dart';

/// Panier : articles groupés par boutique (une livraison VITE par boutique). La connexion est demandée ici, à la commande.
class CartScreen extends StatelessWidget {
  final VoidCallback onBrowse;
  const CartScreen({super.key, required this.onBrowse});

  Future<void> _checkout(BuildContext context) async {
    if (!await requireAuth(
      context,
      reason: 'Connectez-vous pour finaliser votre commande',
    ))
      return;
    if (!context.mounted) return;
    Navigator.push(
      context,
      CupertinoPageRoute(builder: (_) => const CheckoutScreen()),
    );
  }

  Future<void> _clear(BuildContext context) async {
    final ok = await showCupertinoModalPopup<bool>(
      context: context,
      builder: (c) => CupertinoActionSheet(
        message: const Text('Tous les articles seront retirés du panier.'),
        actions: [
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Vider le panier'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Annuler'),
        ),
      ),
    );
    if (ok == true) Cart.instance.clear();
  }

  Widget _line(CartItem i) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 62,
            height: 62,
            child: NetImage(i.photo, width: 62),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                i.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.subhead.copyWith(height: 1.25),
              ),
              if (i.variantLabel != null)
                Text(i.variantLabel!, style: AppText.caption),
              if (i.negotiated)
                Padding(
                  padding: const EdgeInsets.only(top: 3, bottom: 1),
                  child: Row(
                    children: [
                      const Pill(
                        'Prix négocié',
                        background: AppColors.primarySoft,
                        foreground: AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          i.dealExpired
                              ? 'Réservation terminée : refaites une offre'
                              : '${formatMoney(i.price)} l’unité${(i.dealQty ?? 1) > 1 ? ' · ${i.dealQty} max' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption,
                        ),
                      ),
                    ],
                  ),
                ),
              if (i.prepayPercent < 100)
                Text(
                  'Acompte ${i.prepayPercent} % à la commande',
                  style: AppText.caption.copyWith(
                    color: AppColors.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: formatMoney(i.price * i.qty),
                            style: AppText.price.copyWith(
                              color: i.negotiated ? AppColors.primary : null,
                            ),
                          ),
                          if (i.negotiated && (i.listPrice ?? 0) > i.price) ...[
                            const TextSpan(text: '  '),
                            TextSpan(
                              text: formatMoney(i.listPrice! * i.qty),
                              style: AppText.caption.copyWith(
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  QtyStepper(
                    qty: i.qty,
                    min: 0,
                    max: i.dealQty,
                    compact: true,
                    onChanged: (q) => Cart.instance.setQty(i, q),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );

  static String _groupTitle(List<CartItem> g) {
    final n = g.fold<int>(0, (t, i) => t + i.qty);
    return '${g.first.shopName} · $n ${n > 1 ? 'articles' : 'article'}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Cart.instance,
    builder: (context, _) {
      final cart = Cart.instance;
      final groups = cart.byShop.values.toList();
      final tabBar = tabBarHeight(context);
      return Scaffold(
        body: Stack(
          children: [
            CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                LargeTitleBar(
                  'Panier',
                  trailing: cart.items.isEmpty
                      ? null
                      : BarButton('Vider', onTap: () => _clear(context)),
                ),
                if (cart.items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: tabBar + 40),
                      child: Center(
                        child: EmptyState(
                          icon: CupertinoIcons.bag,
                          title: 'Votre panier est vide',
                          text:
                              'Parcourez les boutiques d’Adjamé et ajoutez vos coups de cœur.',
                          action: 'Découvrir',
                          onAction: onBrowse,
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, tabBar + 96),
                    sliver: SliverList.list(
                      children: [
                        for (final g in groups) ...[
                          SectionTitle(_groupTitle(g)),
                          Group(
                            dividerIndent: 88,
                            children: [for (final i in g) _line(i)],
                          ),
                        ],
                        const SectionTitle('Récapitulatif'),
                        Group(
                          children: [
                            Cell(
                              title: 'Articles (${cart.count})',
                              value: formatMoney(cart.total),
                            ),
                            // Sans acompte, le montant à payer est celui des articles
                            if (cart.dueOnDelivery > 0) ...[
                              Cell(
                                title: 'À payer à la commande',
                                subtitle: 'Mobile Money',
                                trailing: Text(
                                  formatMoney(cart.dueNow),
                                  style: AppText.price,
                                ),
                              ),
                              Cell(
                                title: 'Reste à la livraison',
                                subtitle: 'Au livreur, à la remise',
                                value: formatMoney(cart.dueOnDelivery),
                              ),
                            ],
                            Cell(
                              title: groups.length > 1
                                  ? 'Livraisons (${groups.length})'
                                  : 'Livraison',
                              value: 'Au livreur',
                            ),
                          ],
                        ),
                        SectionFooter(
                          groups.length > 1
                              ? 'Une livraison VITE par boutique, payée en espèces au livreur.'
                              : 'Livraison VITE payée en espèces au livreur.',
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const SizedBox(width: 16),
                            const Icon(
                              PhosphorIconsRegular.shieldCheck,
                              size: 15,
                              color: AppColors.muted,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Paiement Mobile Money sécurisé',
                                style: AppText.caption,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (cart.items.isNotEmpty)
              Positioned(
                left: 14,
                right: 14,
                bottom: tabBar - 6,
                child: Glass(
                  radius: BorderRadius.circular(30),
                  opacity: 0.8,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 7, 7, 7),
                    child: Row(
                      children: [
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              cart.dueOnDelivery > 0
                                  ? 'À payer maintenant'
                                  : 'Total',
                              style: AppText.caption.copyWith(fontSize: 11),
                            ),
                            Text(
                              formatMoney(cart.dueNow),
                              style: AppText.price.copyWith(fontSize: 17),
                            ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: () => _checkout(context),
                            child: const Text('Commander'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
