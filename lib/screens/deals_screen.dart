import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../cart.dart';
import '../realtime.dart';
import '../theme.dart';
import '../widgets.dart';
import 'home_screen.dart';
import 'product_screen.dart';

// ============================================================================
// Marchandage : le client propose son prix, la boutique accepte, refuse ou fait le sien
// ============================================================================

const _saffronInk = Color(
  0xFF8A5310,
); // safran foncé, lisible sur fond safran doux

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

DateTime? _expires(Map d) => DateTime.tryParse('${d['expiresAt']}');

/// Offre encore ouverte (en attente, contre-proposée ou prix convenu réservé) et dans les temps
bool dealIsLive(Map d) {
  final end = _expires(d);
  return ['PENDING', 'COUNTERED', 'ACCEPTED'].contains(d['status']) &&
      (end == null || end.isAfter(DateTime.now()));
}

/// Statut effectif : une offre dont le délai vient de passer est montrée comme terminée
String dealStatus(Map d) {
  final s = '${d['status']}';
  if (['PENDING', 'COUNTERED', 'ACCEPTED'].contains(s) && !dealIsLive(d)) {
    return 'EXPIRED';
  }
  return s;
}

/// Temps restant lisible : « encore 23 h », « encore 40 min » ; null si le délai est passé
String? dealTimeLeft(Map d) {
  final end = _expires(d);
  if (end == null) return null;
  final left = end.difference(DateTime.now());
  if (left.isNegative) return null;
  if (left.inHours >= 1) return 'encore ${left.inHours} h';
  if (left.inMinutes >= 1) return 'encore ${left.inMinutes} min';
  return 'quelques instants';
}

/// Fourchette de prix acceptée pour une offre (à l'unité) : 50 % à 99 % du prix affiché
(int, int) dealRange(int list) => ((list * 0.5).ceil(), list - 1);

/// Pastille de statut d'une offre, vue du client ou de la boutique
(String, IconData, Color, Color) dealBadge(Map d, {bool shop = false}) {
  final s = dealStatus(d);
  return switch (s) {
    'PENDING' when shop => (
      'À répondre',
      CupertinoIcons.bell_fill,
      _saffronInk,
      AppColors.accentSoft,
    ),
    'PENDING' => (
      'En attente de la boutique',
      CupertinoIcons.clock_fill,
      AppColors.primary,
      AppColors.primarySoft,
    ),
    'COUNTERED' when shop => (
      'Le client réfléchit',
      CupertinoIcons.clock_fill,
      AppColors.primary,
      AppColors.primarySoft,
    ),
    'COUNTERED' => (
      'La boutique propose ${formatMoney(_int(d['counterPrice']))}',
      CupertinoIcons.arrow_right_arrow_left,
      _saffronInk,
      AppColors.accentSoft,
    ),
    'ACCEPTED' => (
      shop ? 'Prix convenu' : 'Acceptée',
      CupertinoIcons.checkmark_seal_fill,
      AppColors.primary,
      AppColors.primarySoft,
    ),
    'USED' => (
      'Commandée',
      CupertinoIcons.bag_fill,
      AppColors.primary,
      AppColors.primarySoft,
    ),
    'EXPIRED' when d['agreedPrice'] != null => (
      'Réservation terminée',
      CupertinoIcons.hourglass,
      AppColors.muted,
      AppColors.fill,
    ),
    'EXPIRED' => (
      'Sans réponse',
      CupertinoIcons.hourglass,
      AppColors.muted,
      AppColors.fill,
    ),
    _ => ('Sans suite', CupertinoIcons.xmark, AppColors.muted, AppColors.fill),
  };
}

class DealStatusPill extends StatelessWidget {
  final Map deal;
  final bool shop;
  const DealStatusPill(this.deal, {super.key, this.shop = false});
  @override
  Widget build(BuildContext context) {
    final (label, icon, fg, bg) = dealBadge(deal, shop: shop);
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 9, 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.caption.copyWith(
                color: fg,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ouvre l'onglet Panier
void openCart(BuildContext context) => Navigator.of(context).pushAndRemoveUntil(
  MaterialPageRoute(
    builder: (_) => const HomeScreen(initialTab: HomeScreen.cartTab),
  ),
  (_) => false,
);

/// Ajoute au panier l'article d'une offre acceptée, au prix convenu (fiche produit lue si besoin).
/// Renvoie false si l'article y était déjà.
Future<bool> addDealToCart(Map deal, {Map? product}) async {
  final id = deal['id'] as String;
  if (Cart.instance.hasDeal(id)) return false;
  final p = product ?? await Api.instance.product(deal['productId'] as String);
  final shop = p['shop'] as Map;
  final photos = ((p['photos'] as List?) ?? []).cast<String>();
  Cart.instance.add(
    CartItem(
      productId: deal['productId'] as String,
      variantId: deal['variantId'] as String?,
      name: (deal['productName'] ?? p['name']) as String,
      variantLabel: deal['variantLabel'] as String?,
      photo: (deal['photo'] as String?) ?? photos.firstOrNull,
      price: _int(deal['agreedPrice']),
      shopId: shop['id'] as String,
      shopName: shop['name'] as String,
      qty: _int(deal['qty']).clamp(1, 1000),
      prepayPercent: (p['prepayPercent'] as num?)?.toInt() ?? 100,
      dealId: id,
      listPrice: _int(deal['listPrice']),
      dealQty: _int(deal['qty']),
      dealExpiresAt: deal['expiresAt'] as String?,
    ),
  );
  HapticFeedback.mediumImpact();
  return true;
}

// ============================================================================
// Proposer un prix (client)
// ============================================================================

/// Feuille « Proposer un prix » : option, quantité, prix à l'unité, petit mot. Renvoie l'offre envoyée.
Future<Map<String, dynamic>?> proposeDealSheet(
  BuildContext context,
  Map product, {
  String? variantId,
  int qty = 1,
}) => showModalBottomSheet<Map<String, dynamic>>(
  context: context,
  isScrollControlled: true,
  backgroundColor: AppColors.surface,
  builder: (_) =>
      _ProposeSheet(product: product, variantId: variantId, qty: qty),
);

class _ProposeSheet extends StatefulWidget {
  final Map product;
  final String? variantId;
  final int qty;
  const _ProposeSheet({required this.product, this.variantId, this.qty = 1});
  @override
  State<_ProposeSheet> createState() => _ProposeSheetState();
}

class _ProposeSheetState extends State<_ProposeSheet> {
  late String? _variant = widget.variantId;
  late int _qty = widget.qty;
  final _price = TextEditingController();
  final _note = TextEditingController();
  String? _error;
  bool _busy = false;

  List<Map> get _variants =>
      ((widget.product['variants'] as List?) ?? []).cast<Map>();

  int get _list {
    final v = _variants.where((x) => x['id'] == _variant).firstOrNull;
    return _int(v?['price'] ?? widget.product['price']);
  }

  int? get _offer => int.tryParse(_price.text.replaceAll(RegExp(r'\D'), ''));

  @override
  void dispose() {
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_variants.isNotEmpty && _variant == null) {
      return setState(() => _error = 'Choisissez d’abord une option');
    }
    final (min, max) = dealRange(_list);
    final price = _offer;
    if (price == null || price < 1) {
      return setState(() => _error = 'Indiquez votre prix à l’unité');
    }
    if (price < min || price > max) {
      return setState(
        () => _error =
            'Proposez entre ${formatMoney(min)} et ${formatMoney(max)} l’unité',
      );
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = await Api.instance.proposeDeal({
        'productId': widget.product['id'],
        'variantId': ?_variant,
        'qty': _qty,
        'price': price,
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      });
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.pop(context, d);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'On s’en occupe : réessayez dans un instant.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final (min, max) = dealRange(list);
    final offer = _offer;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AppColors.fill,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Proposer un prix', style: AppText.headline),
              const SizedBox(height: 4),
              Text(
                'Comme au marché : faites votre prix, la boutique accepte ou vous propose le sien.',
                style: AppText.bodyMuted,
              ),
              if (_variants.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text('Option', style: AppText.label),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final x in _variants)
                      ChoiceChip(
                        label: Text(x['label'] as String),
                        selected: _variant == x['id'],
                        showCheckmark: false,
                        selectedColor: AppColors.primarySoft,
                        labelStyle: AppText.subhead.copyWith(
                          color: _variant == x['id']
                              ? AppColors.primary
                              : AppColors.ink,
                          fontWeight: _variant == x['id']
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                        onSelected: (_) =>
                            setState(() => _variant = x['id'] as String),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  const Expanded(child: Text('Quantité', style: AppText.label)),
                  QtyStepper(
                    qty: _qty,
                    compact: true,
                    onChanged: (q) => setState(() => _qty = q),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text('Votre prix à l’unité', style: AppText.label),
              const SizedBox(height: 8),
              TextField(
                controller: _price,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: AppText.title,
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                  hintText: 'Ex. ${formatMoney((list * 0.85).round())}'
                      .replaceAll('\u00A0F', ''),
                  suffixText: 'F',
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Prix affiché ${formatMoney(list)} · proposez entre ${formatMoney(min)} et ${formatMoney(max)}',
                style: AppText.caption,
              ),
              if (offer != null && offer > 0 && _qty > 1) ...[
                const SizedBox(height: 4),
                Text(
                  '$_qty × ${formatMoney(offer)} = ${formatMoney(offer * _qty)}',
                  style: AppText.caption.copyWith(color: AppColors.primary),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _note,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Un petit mot pour la boutique (facultatif)',
                  counterText: '',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(
                      CupertinoIcons.info_circle_fill,
                      size: 16,
                      color: AppColors.accent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _error!,
                        style: AppText.subhead.copyWith(color: _saffronInk),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _send,
                child: _busy
                    ? const CupertinoActivityIndicator(color: Colors.white)
                    : const Text('Envoyer mon offre'),
              ),
              const SizedBox(height: 6),
              Text(
                'La boutique répond sous 24 h. Vous serez prévenu.',
                textAlign: TextAlign.center,
                style: AppText.caption,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// Offre en cours sur la fiche produit (client)
// ============================================================================

/// Encadré de l'offre du client sur la fiche produit : attente, contre-proposition, prix convenu, sans suite
class DealPanel extends StatefulWidget {
  final Map deal;
  final Map product;

  /// L'offre a changé (réponse envoyée)
  final VoidCallback onChanged;

  /// Refaire une offre
  final VoidCallback onPropose;

  /// Article ajouté au panier au prix convenu
  final VoidCallback onAdded;
  const DealPanel({
    super.key,
    required this.deal,
    required this.product,
    required this.onChanged,
    required this.onPropose,
    required this.onAdded,
  });
  @override
  State<DealPanel> createState() => _DealPanelState();
}

class _DealPanelState extends State<DealPanel> {
  bool _busy = false;

  Future<void> _answer(String action) async {
    setState(() => _busy = true);
    try {
      await Api.instance.answerDeal(widget.deal['id'] as String, action);
      HapticFeedback.mediumImpact();
      if (mounted) {
        showInfo(
          context,
          action == 'accept'
              ? 'Marché conclu ! Le prix vous est réservé 24 h'
              : 'C’est noté : vous pouvez refaire une offre quand vous voulez',
        );
      }
      widget.onChanged();
    } catch (e) {
      if (mounted) showError(context, e);
      widget.onChanged();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addToCart() async {
    setState(() => _busy = true);
    try {
      final added = await addDealToCart(widget.deal, product: widget.product);
      if (!mounted) return;
      if (added) {
        widget.onAdded();
      } else {
        openCart(context);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.deal;
    final s = dealStatus(d);
    final qty = _int(d['qty']);
    final price = _int(d['price']);
    final list = _int(d['listPrice']);
    final counter = _int(d['counterPrice']);
    final agreed = _int(d['agreedPrice']);
    final left = dealTimeLeft(d);
    final inCart = Cart.instance.hasDeal(d['id'] as String);
    final small = FilledButton.styleFrom(minimumSize: const Size(0, 42));
    final smallOutline = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 42),
    );

    final (
      IconData icon,
      Color color,
      Color bg,
      String title,
      String text,
    ) = switch (s) {
      'PENDING' => (
        CupertinoIcons.clock_fill,
        AppColors.primary,
        AppColors.primarySoft,
        'Offre envoyée : ${qty > 1 ? '$qty × ' : ''}${formatMoney(price)}',
        'La boutique vous répond${left == null ? ' bientôt' : ' ($left)'}. Vous serez prévenu.',
      ),
      'COUNTERED' => (
        CupertinoIcons.arrow_right_arrow_left,
        AppColors.accent,
        AppColors.accentSoft,
        'La boutique propose ${formatMoney(counter)}',
        'Vous proposiez ${formatMoney(price)} l’unité (affiché ${formatMoney(list)}).${left == null ? '' : ' Réponse attendue $left.'}',
      ),
      'ACCEPTED' => (
        CupertinoIcons.checkmark_seal_fill,
        AppColors.primary,
        AppColors.primarySoft,
        'Votre offre est acceptée !',
        '${formatMoney(agreed)} l’unité au lieu de ${formatMoney(list)}${qty > 1 ? ', jusqu’à $qty pièces' : ''}. Prix réservé${left == null ? '' : ' $left'}.',
      ),
      'USED' => (
        CupertinoIcons.bag_fill,
        AppColors.primary,
        AppColors.surfaceAlt,
        'Commandé au prix négocié',
        'Envie d’en reprendre ? Faites une nouvelle offre.',
      ),
      'EXPIRED' when d['agreedPrice'] != null => (
        CupertinoIcons.hourglass,
        AppColors.muted,
        AppColors.surfaceAlt,
        'La réservation du prix est terminée',
        'Refaites une offre : la boutique sera sûrement d’accord.',
      ),
      'EXPIRED' => (
        CupertinoIcons.hourglass,
        AppColors.muted,
        AppColors.surfaceAlt,
        'Pas de réponse cette fois-ci',
        'La boutique n’a pas pu répondre à temps. Refaites une offre quand vous voulez.',
      ),
      _ => (
        CupertinoIcons.chat_bubble_2_fill,
        AppColors.muted,
        AppColors.surfaceAlt,
        'La boutique garde son prix',
        'Le prix affiché reste ${formatMoney(list)}. Vous pouvez faire une nouvelle offre.',
      ),
    };

    final actions = <Widget>[
      if (s == 'COUNTERED') ...[
        Expanded(
          child: FilledButton(
            style: small,
            onPressed: _busy ? null : () => _answer('accept'),
            child: FittedBox(child: Text('Accepter ${formatMoney(counter)}')),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            style: smallOutline,
            onPressed: _busy ? null : () => _answer('decline'),
            child: const Text('Refuser'),
          ),
        ),
      ] else if (s == 'ACCEPTED')
        Expanded(
          child: FilledButton(
            style: small,
            onPressed: _busy ? null : _addToCart,
            child: FittedBox(
              child: Text(
                inCart
                    ? 'Voir le panier'
                    : 'Ajouter au panier à ${formatMoney(agreed)}',
              ),
            ),
          ),
        )
      else if (s == 'PENDING')
        TextButton(
          onPressed: _busy ? null : () => _answer('decline'),
          child: const Text('Retirer mon offre'),
        )
      else
        TextButton(
          onPressed: widget.onPropose,
          child: const Text('Refaire une offre'),
        ),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.label),
                    const SizedBox(height: 2),
                    Text(text, style: AppText.caption.copyWith(fontSize: 13.5)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
        ],
      ),
    );
  }
}

// ============================================================================
// Mes offres (client)
// ============================================================================

class MyDealsScreen extends StatefulWidget {
  const MyDealsScreen({super.key});
  @override
  State<MyDealsScreen> createState() => _MyDealsScreenState();
}

class _MyDealsScreenState extends State<MyDealsScreen> {
  List<Map>? _deals;
  bool _failed = false;
  final _busy = <String>{};
  void Function()? _unwatch;

  @override
  void initState() {
    super.initState();
    _load();
    // Réponses des boutiques en temps réel
    _unwatch = Realtime.instance.watch(_load, orders: false, deals: true);
  }

  @override
  void dispose() {
    _unwatch?.call();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = (await Api.instance.myDeals()).cast<Map>();
      if (mounted) {
        setState(() {
          _deals = r;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _run(Map d, Future<void> Function() job) async {
    final id = d['id'] as String;
    setState(() => _busy.add(id));
    try {
      await job();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
      _load();
    }
  }

  void _answer(Map d, String action) => _run(d, () async {
    await Api.instance.answerDeal(d['id'] as String, action);
    HapticFeedback.mediumImpact();
    if (mounted) {
      showInfo(
        context,
        action == 'accept'
            ? 'Marché conclu ! Le prix vous est réservé 24 h'
            : 'C’est noté : vous pouvez refaire une offre quand vous voulez',
      );
    }
  });

  void _addToCart(Map d) => _run(d, () async {
    final added = await addDealToCart(d);
    if (!mounted) return;
    if (added) {
      showInfo(
        context,
        'Ajouté au panier à ${formatMoney(_int(d['agreedPrice']))}',
      );
    } else {
      openCart(context);
    }
  });

  Widget _tile(Map d) {
    final s = dealStatus(d);
    final qty = _int(d['qty']);
    final list = _int(d['listPrice']);
    final unit = switch (s) {
      'ACCEPTED' || 'USED' => _int(d['agreedPrice']),
      _ => _int(d['price']),
    };
    final left = dealTimeLeft(d);
    final busy = _busy.contains(d['id']);
    final inCart = Cart.instance.hasDeal(d['id'] as String);
    final dim = !dealIsLive(d);
    const btn = Size(0, 36);
    return Opacity(
      opacity: dim ? 0.65 : 1,
      child: Pressable(
        onTap: () => Navigator.push(
          context,
          CupertinoPageRoute(
            builder: (_) => ProductScreen(id: d['productId'] as String),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: NetImage(d['photo'] as String?, width: 56),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${d['productName']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.subhead.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (d['variantLabel'] != null)
                      Text('${d['variantLabel']}', style: AppText.caption),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text:
                                '${qty > 1 ? '$qty × ' : ''}${formatMoney(unit)}  ',
                            style: AppText.price.copyWith(fontSize: 14),
                          ),
                          TextSpan(
                            text: formatMoney(list),
                            style: AppText.caption.copyWith(
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DealStatusPill(d),
                        if (left != null && dealIsLive(d))
                          Text(
                            s == 'ACCEPTED' ? 'réservé $left' : left,
                            style: AppText.caption,
                          ),
                      ],
                    ),
                    if (s == 'COUNTERED') ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: btn,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                            ),
                            onPressed: busy ? null : () => _answer(d, 'accept'),
                            child: const Text('Accepter'),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: btn,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                            ),
                            onPressed: busy
                                ? null
                                : () => _answer(d, 'decline'),
                            child: const Text('Refuser'),
                          ),
                        ],
                      ),
                    ] else if (s == 'ACCEPTED') ...[
                      const SizedBox(height: 10),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: btn,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        onPressed: busy ? null : () => _addToCart(d),
                        child: Text(
                          inCart
                              ? 'Voir le panier'
                              : 'Ajouter au panier à ${formatMoney(unit)}',
                        ),
                      ),
                    ] else if (s == 'PENDING') ...[
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: busy ? null : () => _answer(d, 'decline'),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'Retirer mon offre',
                            style: AppText.subhead.copyWith(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _deals ?? [];
    final yourTurn = list
        .where((d) => ['COUNTERED', 'ACCEPTED'].contains(dealStatus(d)))
        .toList();
    final waiting = list.where((d) => dealStatus(d) == 'PENDING').toList();
    final done = list
        .where((d) => !yourTurn.contains(d) && !waiting.contains(d))
        .toList();
    Widget section(String title, List<Map> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(title),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Group(
            dividerIndent: 82,
            children: [for (final d in items) _tile(d)],
          ),
        ),
      ],
    );
    return Scaffold(
      body: ListenableBuilder(
        listenable: Cart.instance,
        builder: (context, _) => CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            const LargeTitleBar('Mes offres'),
            CupertinoSliverRefreshControl(onRefresh: _load),
            if (_failed && _deals == null)
              SliverToBoxAdapter(
                child: EmptyState(
                  icon: CupertinoIcons.arrow_clockwise,
                  title: 'Un petit instant',
                  text: 'Vos offres arrivent, réessayez dans un instant.',
                  action: 'Réessayer',
                  onAction: _load,
                ),
              )
            else if (_deals == null)
              const SliverToBoxAdapter(child: Loader(padding: 40))
            else if (list.isEmpty)
              const SliverToBoxAdapter(
                child: EmptyState(
                  icon: CupertinoIcons.tag,
                  title: 'Aucune offre pour le moment',
                  text:
                      'Sur les produits « Prix à débattre », touchez « Proposer un prix » : comme au marché.',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 32),
                sliver: SliverList.list(
                  children: [
                    if (yourTurn.isNotEmpty)
                      section('À vous de jouer', yourTurn),
                    if (waiting.isNotEmpty) section('En attente', waiting),
                    if (done.isNotEmpty) section('Terminées', done),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// Offres reçues (boutique)
// ============================================================================

/// Nombre d'offres qui attendent la réponse de la boutique
int pendingDealsCount(List<Map> deals) =>
    deals.where((d) => dealStatus(d) == 'PENDING').length;

class ShopDealsScreen extends StatefulWidget {
  final Map shop;
  const ShopDealsScreen({super.key, required this.shop});
  @override
  State<ShopDealsScreen> createState() => _ShopDealsScreenState();
}

class _ShopDealsScreenState extends State<ShopDealsScreen> {
  List<Map>? _deals;
  bool _failed = false;
  final _busy = <String>{};
  void Function()? _unwatch;

  @override
  void initState() {
    super.initState();
    _load();
    // Nouvelles offres et réponses des clients en temps réel
    _unwatch = Realtime.instance.watch(_load, orders: false, deals: true);
  }

  @override
  void dispose() {
    _unwatch?.call();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = (await Api.instance.shopDeals(
        widget.shop['id'] as String,
      )).cast<Map>();
      if (mounted) {
        setState(() {
          _deals = r;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _act(
    Map d,
    String action, {
    int? price,
    required String done,
  }) async {
    final id = d['id'] as String;
    setState(() => _busy.add(id));
    try {
      await Api.instance.shopDealAction(id, action, price: price);
      HapticFeedback.mediumImpact();
      if (mounted) showInfo(context, done);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
      _load();
    }
  }

  Future<void> _accept(Map d) async {
    final qty = _int(d['qty']);
    final ok = await showCupertinoModalPopup<bool>(
      context: context,
      builder: (c) => CupertinoActionSheet(
        title: Text('${d['productName']}'),
        message: Text(
          'Vendre ${qty > 1 ? '$qty × ' : ''}${formatMoney(_int(d['price']))} au lieu de ${formatMoney(_int(d['listPrice']))} ? Le client a 24 h pour commander.',
        ),
        actions: [
          CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(c, true),
            child: Text('Accepter ${formatMoney(_int(d['price']))}'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Annuler'),
        ),
      ),
    );
    if (ok == true) {
      await _act(d, 'accept', done: 'Marché conclu : le client est prévenu');
    }
  }

  Future<void> _decline(Map d) =>
      _act(d, 'decline', done: 'C’est noté : vous gardez votre prix');

  Future<void> _counter(Map d) async {
    final offer = _int(d['price']);
    final list = _int(d['listPrice']);
    final min = offer + 1;
    final max = list - 1;
    if (min > max) {
      return showInfo(context, 'L’offre est déjà au plus près de votre prix');
    }
    final c = TextEditingController();
    final price = await showCupertinoDialog<int>(
      context: context,
      builder: (dlg) => CupertinoAlertDialog(
        title: const Text('Faire votre prix'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            children: [
              Text(
                'Le client propose ${formatMoney(offer)}, prix affiché ${formatMoney(list)}.\nEntre ${formatMoney(min)} et ${formatMoney(max)} l’unité.',
              ),
              const SizedBox(height: 12),
              CupertinoTextField(
                controller: c,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                placeholder: formatMoney(
                  ((offer + list) / 2).round(),
                ).replaceAll('\u00A0F', ''),
                suffix: const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: Text('F'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dlg),
            child: const Text('Annuler'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(dlg, int.tryParse(c.text)),
            child: const Text('Proposer'),
          ),
        ],
      ),
    );
    if (price == null || !mounted) return;
    if (price < min || price > max) {
      return showError(
        context,
        'Proposez entre ${formatMoney(min)} et ${formatMoney(max)} l’unité',
      );
    }
    await _act(
      d,
      'counter',
      price: price,
      done: 'Proposition de ${formatMoney(price)} envoyée au client',
    );
  }

  Widget _tile(Map d) {
    final s = dealStatus(d);
    final qty = _int(d['qty']);
    final list = _int(d['listPrice']);
    final price = _int(d['price']);
    final counter = _int(d['counterPrice']);
    final agreed = _int(d['agreedPrice']);
    final off = list > 0 ? ((list - price) * 100 / list).round() : 0;
    final left = dealTimeLeft(d);
    final busy = _busy.contains(d['id']);
    final note = (d['note'] as String?)?.trim();
    const btn = Size(0, 36);
    const pad = EdgeInsets.symmetric(horizontal: 12);
    return Opacity(
      opacity: dealIsLive(d) ? 1 : 0.65,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 56,
                height: 56,
                child: NetImage(d['photo'] as String?, width: 56),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${d['productName']}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.subhead.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    [
                      if ((d['customerName'] ?? '').toString().isNotEmpty)
                        '${d['customerName']}',
                      if (d['variantLabel'] != null) '${d['variantLabel']}',
                      'Quantité : $qty',
                    ].join(' · '),
                    style: AppText.caption,
                  ),
                  const SizedBox(height: 4),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'Propose ${formatMoney(price)}  ',
                          style: AppText.price.copyWith(fontSize: 14),
                        ),
                        TextSpan(
                          text: formatMoney(list),
                          style: AppText.caption.copyWith(
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                        if (off > 0)
                          TextSpan(
                            text: '  −$off %',
                            style: AppText.caption.copyWith(
                              color: _saffronInk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (s == 'COUNTERED')
                    Text(
                      'Vous proposez ${formatMoney(counter)}',
                      style: AppText.caption.copyWith(color: AppColors.primary),
                    )
                  else if ((s == 'ACCEPTED' || s == 'USED') && agreed > 0)
                    Text(
                      'Prix convenu ${formatMoney(agreed)}${qty > 1 ? ' · total ${formatMoney(agreed * qty)}' : ''}',
                      style: AppText.caption.copyWith(color: AppColors.primary),
                    ),
                  if (note != null && note.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '« $note »',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(
                        fontStyle: FontStyle.italic,
                        color: AppColors.ink,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DealStatusPill(d, shop: true),
                      if (left != null && dealIsLive(d))
                        Text(switch (s) {
                          'PENDING' => 'Répondez $left',
                          'ACCEPTED' => 'Réservé au client $left',
                          _ => left,
                        }, style: AppText.caption),
                    ],
                  ),
                  if (s == 'PENDING') ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: btn,
                            padding: pad,
                          ),
                          onPressed: busy ? null : () => _accept(d),
                          child: const Text('Accepter'),
                        ),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: btn,
                            padding: pad,
                          ),
                          onPressed: busy ? null : () => _counter(d),
                          child: const Text('Contre-proposer'),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: btn,
                            padding: pad,
                            foregroundColor: AppColors.muted,
                          ),
                          onPressed: busy ? null : () => _decline(d),
                          child: const Text('Refuser'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _deals ?? [];
    final toAnswer = list.where((d) => dealStatus(d) == 'PENDING').toList();
    final ongoing = list
        .where((d) => ['COUNTERED', 'ACCEPTED'].contains(dealStatus(d)))
        .toList();
    final done = list
        .where((d) => !toAnswer.contains(d) && !ongoing.contains(d))
        .toList();
    Widget section(String title, List<Map> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(title),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Group(
            dividerIndent: 82,
            children: [for (final d in items) _tile(d)],
          ),
        ),
      ],
    );
    return Scaffold(
      body: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          const LargeTitleBar('Offres reçues'),
          CupertinoSliverRefreshControl(onRefresh: _load),
          if (_failed && _deals == null)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: CupertinoIcons.arrow_clockwise,
                title: 'Un petit instant',
                text: 'Les offres arrivent, réessayez dans un instant.',
                action: 'Réessayer',
                onAction: _load,
              ),
            )
          else if (_deals == null)
            const SliverToBoxAdapter(child: Loader(padding: 40))
          else if (list.isEmpty)
            const SliverToBoxAdapter(
              child: EmptyState(
                icon: CupertinoIcons.tag,
                title: 'Aucune offre pour le moment',
                text:
                    'Activez « Accepte les offres » sur vos produits : les clients pourront vous proposer leur prix, comme au marché.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 32),
              sliver: SliverList.list(
                children: [
                  if (toAnswer.isNotEmpty) section('À répondre', toAnswer),
                  if (ongoing.isNotEmpty) section('En cours', ongoing),
                  if (done.isNotEmpty) section('Historique', done),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
