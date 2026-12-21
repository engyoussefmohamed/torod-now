import 'dart:async';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'carrier.dart';
import 'device.dart' as device;
import 'home.dart';
import 'map.dart';
import 'pay.dart';

/// One shipment, for whoever is looking: it always says what happens next and
/// offers only the steps this person can take now.
class ShipmentPage extends StatelessWidget {
  const ShipmentPage(this.id, {super.key});

  final int id;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('شحنة رقم $id')),
      body: Live<(Shipment, List<Offer>, Money?)>(
        load: () async {
          final api = context.api;
          final s = await api.shipment(id);
          final seesOffers = s.status == ShipmentStatus.open && (s.iAmBuyer || s.iAmSeller);
          final pays = s.status == ShipmentStatus.awaitingPayment && s.iAmBuyer;
          return (
            s,
            seesOffers ? await api.offers(id) : const <Offer>[],
            pays ? (await api.wallet()).balance : null,
          );
        },
        builder: (context, value, refresh) =>
            _ShipmentView(shipment: value.$1, offers: value.$2, balance: value.$3, refresh: refresh),
      ),
    );
  }
}

class _ShipmentView extends StatefulWidget {
  const _ShipmentView({
    required this.shipment,
    required this.offers,
    required this.balance,
    required this.refresh,
  });

  final Shipment shipment;
  final List<Offer> offers;

  /// My wallet, when it is my turn to pay.
  final Money? balance;
  final Future<void> Function() refresh;

  @override
  State<_ShipmentView> createState() => _ShipmentViewState();
}

class _ShipmentViewState extends State<_ShipmentView> with ActionRunner {
  Shipment get s => widget.shipment;

  String? _code;
  Timer? _tracking;

  @override
  void initState() {
    super.initState();
    _track();
  }

  @override
  void didUpdateWidget(_ShipmentView old) {
    super.didUpdateWidget(old);
    if (old.shipment.status != s.status) _code = null;
    _track();
  }

  @override
  void dispose() {
    _tracking?.cancel();
    super.dispose();
  }

  /// Shares the carrier's place while they are on the job and this page is open.
  void _track() {
    final on =
        s.iAmCarrier &&
        const {
          ShipmentStatus.headingToPickup,
          ShipmentStatus.inTransit,
          ShipmentStatus.atReceiver,
          ShipmentStatus.returning,
        }.contains(s.status);
    if (on == (_tracking != null)) return;
    _tracking?.cancel();
    _tracking = null;
    if (!on) return;
    Future<void> share() async {
      final api = context.api;
      try {
        final at = await device.currentLocation();
        if (mounted) await api.sendLocation(s.id, at.latitude, at.longitude);
      } on DeviceException {
        // No permission or no GPS: the trip goes on without live tracking.
      } on ApiException {
        // Sent again in 20 seconds.
      }
    }

    _tracking = Timer.periodic(const Duration(seconds: 20), (_) => share());
    share();
  }

  Future<bool> _do(Future<void> Function(Api api) action) async {
    final api = context.api;
    final ok = await run(() => action(api));
    if (mounted) await widget.refresh();
    return ok;
  }

  // ---- steps ----

  Future<void> _pay() => _do((api) async {
    final due = await api.pay(s.id);
    if (mounted) await payOnline(context, due);
  });

  Future<void> _payFromWallet() async {
    final yes = await confirm(
      context,
      title: 'تدفع من رصيدك؟',
      text: 'هيتخصم ${s.money!.buyerTotal.label} من محفظتك ويفضل محجوز لحد ما تستلم.',
      yes: 'ادفع من الرصيد',
    );
    if (yes) await _do((api) => api.payFromWallet(s.id));
  }

  /// Said before anything that ends the deal by the buyer's own choice.
  String get _feeStays {
    if (!s.iAmBuyer || !s.payIsHeld || s.money!.serviceFee.piastres == 0) return '';
    final fee = 'رسوم الخدمة ${s.money!.serviceFee.label}';
    return s.carrierIsLate ? ' ومعاه $fee، عشان الناقل اتأخر.' : ' $fee مابترجعش.';
  }

  Future<void> _cancel() async {
    final lateFee = s.status == ShipmentStatus.headingToPickup && !s.iAmCarrier ? s.money : null;
    final yes = await confirm(
      context,
      title: 'تلغي الشحنة؟',
      text: lateFee != null
          ? 'الناقل اتحرك فعلًا، فهيتخصم منك ${lateFee.cancelFee.label} تعويض ليه.$_feeStays'
          : s.status == ShipmentStatus.funded || s.status == ShipmentStatus.headingToPickup
          ? 'المبلغ المحجوز هيرجع للمشتري.$_feeStays'
          : 'مش هينفع ترجع في الإلغاء.',
      yes: 'ألغي الشحنة',
    );
    if (!yes || !mounted) return;
    final leaving = s.iAmCarrier && s.status == ShipmentStatus.awaitingPayment;
    final api = context.api;
    if (!await run(() => api.cancel(s.id, s.status))) {
      // It may have moved on: show where it is now, before another try.
      if (mounted) await widget.refresh();
      return;
    }
    if (!mounted) return;
    leaving ? Navigator.pop(context) : await widget.refresh();
  }

  Future<void> _report() async {
    final api = context.api;
    await _openReport(
      'بلّغ عن مشكلة',
      'إيه اللي حصل؟',
      'ابعت البلاغ',
      (why, photos) => api.dispute(s.id, why, photos),
    );
  }

  Future<void> _openReport(
    String title,
    String hint,
    String yes,
    Future<void> Function(String reason, List<String> photos) submit,
  ) async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ReportSheet(title: title, hint: hint, yes: yes, submit: submit),
    );
    if (done ?? false) await widget.refresh();
  }

  Future<void> _raise() async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RaiseSheet(s),
    );
    if (done ?? false) await widget.refresh();
  }

  Future<void> _withdrawOffer() async {
    final yes = await confirm(
      context,
      title: 'تسحب عرضك؟',
      text: 'العميل مش هيشوفه تاني. تقدر تبعت عرض جديد بعدين.',
      yes: 'اسحب العرض',
    );
    if (yes) await _do((api) => api.withdrawOffer(s.id));
  }

  Future<void> _refuse() async {
    final fine = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('رافض تستلم ليه؟'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, false),
            child: const ListTile(
              title: Text('البضاعة غلط أو تالفة'),
              subtitle: Text('الفلوس تفضل محجوزة لحد ما نراجع'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, true),
            child: ListTile(
              title: const Text('البضاعة سليمة بس غيرت رأيي'),
              subtitle: Text('هتتخصم منك أجرة النقل ${s.money!.fee.label} والباقي يرجعلك.$_feeStays'),
            ),
          ),
        ],
      ),
    );
    if (fine == null || !mounted) return;
    if (!fine) {
      final api = context.api;
      return _openReport(
        'وضّح المشكلة',
        'السبب',
        'أكد الرفض',
        (why, photos) => api.refuse(s.id, goodsAreFine: false, reason: why, photos: photos),
      );
    }
    final reason = await askText(context, title: 'وضّح السبب', hint: 'السبب', yes: 'أكد الرفض');
    if (reason != null) await _do((api) => api.refuse(s.id, goodsAreFine: true, reason: reason));
  }

  Future<void> _showCode() => run(() async {
    final code = await context.api.code(s.id);
    if (mounted) setState(() => _code = code);
  });

  Future<void> _newCode() => run(() async {
    final code = await context.api.code(s.id, renew: true);
    if (mounted) setState(() => _code = code);
  });

  Future<void> _enterCode({required String title, required String hint, bool photo = false}) async {
    final api = context.api;
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => MessageHost(
        child: _CodeSheet(
          title: title,
          hint: hint,
          needsPhoto: photo,
          submit: (code, photoId) => switch (s.status) {
            ShipmentStatus.headingToPickup => api.pickUp(s.id, code: code, photo: photoId!),
            ShipmentStatus.returning => api.confirmReturn(s.id, code),
            _ => api.deliver(s.id, code),
          },
        ),
      ),
    );
    if (done ?? false) await widget.refresh();
  }

  // ---- what to show ----

  ({String title, String text, List<Widget> actions}) get _now {
    final buyer = s.iAmBuyer, seller = s.iAmSeller, carrier = s.iAmCarrier;
    Widget main(String label, VoidCallback onTap) =>
        FilledButton(onPressed: busy ? null : onTap, child: Text(label));
    Widget other(String label, VoidCallback onTap) =>
        OutlinedButton(onPressed: busy ? null : onTap, child: Text(label));
    final cancel = other('إلغاء الشحنة', _cancel);

    switch (s.status) {
      case ShipmentStatus.awaitingApproval:
        if (s.needsMyApproval) {
          return (
            title: 'موافق على الشحنة دي؟',
            text: s.seller == null
                ? 'أنت البايع. المشتري هيدفع مقدم، وتاخد فلوسك أول ما يستلم.'
                : 'أنت المشتري. هتدفع مقدم، والمبلغ يفضل محجوز لحد ما تعاين وتستلم.',
            actions: [
              main('موافق', () => _do((api) => api.answer(s.id, accept: true))),
              other('مش موافق', () async {
                final yes = await confirm(
                  context,
                  title: 'ترفض الشحنة؟',
                  text: 'الشحنة هتتلغي عند الطرفين.',
                  yes: 'أرفض',
                );
                if (yes) await _do((api) => api.answer(s.id, accept: false));
              }),
            ],
          );
        }
        return (
          title: 'مستنيين الطرف التاني',
          text: 'لازم يفتح Torod Now برقمه ويوافق. ابعتله رسالة عشان يعرف.',
          actions: [
            main('بلّغه على واتساب', () {
              const message = 'عملت شحنة بينا على Torod Now. افتح التطبيق برقمك ووافق عليها.';
              run(() => device.open(Uri.https('wa.me', '/', {'text': message})));
            }),
            cancel,
          ],
        );
      case ShipmentStatus.open:
        if (!buyer && !seller) {
          Future<void> offer() async {
            if (await showOfferSheet(context, s)) await widget.refresh();
          }

          return s.myPrice == null
              ? (title: 'الشحنة متاحة', text: 'ابعت سعرك للعميل.', actions: [main('ابعت عرض سعر', offer)])
              : (
                  title: 'عرضك ${s.myPrice!.label}',
                  text: 'مستنيين العميل يختار. هنبلغك لو اختارك.',
                  actions: [main('عدّل عرضك', offer), other('اسحب العرض', _withdrawOffer)],
                );
        }
        return (
          title: widget.offers.isEmpty ? 'بندور على ناقلين' : 'وصلك ${widget.offers.length} عرض',
          text: s.iChoose
              ? (widget.offers.isEmpty
                    ? 'العروض هتظهر هنا أول ما توصل. لو اتأخرت، زوّد السعر المقترح.'
                    : 'اختار العرض اللي يناسبك.')
              : 'الطرف التاني هو اللي بيختار العرض، لأنه اللي بيدفع النقل.',
          actions: [if (s.iChoose) other('زوّد سعر النقل', _raise), cancel],
        );
      case ShipmentStatus.awaitingPayment:
        final until = s.payBefore == null ? '' : ' قبل ${timeLabel(s.payBefore!)}';
        final fee = s.money!.serviceFee;
        final feeNote = fee.piastres == 0
            ? ''
            : ' الدفع الأونلاين عليه رسوم خدمة ${fee.label}، ومابترجعش لو أنت اللي لغيت.';
        return buyer
            ? (
                title: 'ادفع عشان الناقل يتحرك',
                text: 'المبلغ هيفضل محجوز لحد ما تستلم. ادفع$until.$feeNote',
                actions: [
                  main('ادفع ${s.money!.cardTotal.label} أونلاين', _pay),
                  if (widget.balance case final balance?
                      when balance.piastres >= s.money!.buyerTotal.piastres)
                    other('ادفع ${s.money!.buyerTotal.label} من رصيدك', _payFromWallet),
                  cancel,
                ],
              )
            : (
                title: 'مستنيين المشتري يدفع',
                text: carrier ? 'ماتتحركش قبل ما نقولك إن الفلوس اتحجزت.' : 'أول ما يدفع الناقل هيتحرك.',
                actions: [cancel],
              );
      case ShipmentStatus.funded:
        return carrier
            ? (
                title: 'الفلوس اتحجزت، تقدر تتحرك',
                text: 'هتاخد ${s.money!.carrierGets.label} بعد التسليم.',
                actions: [main('أنا في الطريق للاستلام', () => _do((api) => api.head(s.id))), cancel],
              )
            : (
                title: s.carrierIsLate ? 'الناقل اتأخر' : 'الفلوس محجوزة في أمان',
                text: s.carrierIsLate
                    ? 'ميعاده عدى ولسه ماتحركش. كلمه، أو الغي والمبلغ يرجع كله للمشتري.'
                    : 'الناقل قال هيوصل للاستلام${s.carrierDueAt == null ? '' : ' قبل ${timeLabel(s.carrierDueAt!)}'}. '
                          'مفيش تعويض ليه لو لغيت قبل ما يتحرك.$_feeStays',
                actions: [cancel],
              );
      case ShipmentStatus.headingToPickup:
        if (carrier) {
          return (
            title: 'روح استلم الشحنة',
            text: 'اتأكد إن البضاعة زي الصور، صوّرها، وخد كود الاستلام من البايع.',
            actions: [
              main(
                'استلمت الشحنة',
                () => _enterCode(title: 'استلام الشحنة', hint: 'الكود اللي مع البايع', photo: true),
              ),
              cancel,
            ],
          );
        }
        return (
          title: 'الناقل رايح يستلم',
          text: seller ? 'ادي الكود للناقل بعد ما تسلمه البضاعة.' : 'هنبلغك أول ما يستلم الشحنة.',
          actions: [if (seller) ..._codeActions('اعرض كود تسليم الناقل', main, other), cancel],
        );
      case ShipmentStatus.inTransit:
        return carrier
            ? (
                title: 'وصّل الشحنة',
                text: 'لما توصل عند المستلم دوس الزرار عشان يعاين.',
                actions: [main('وصلت عند المستلم', () => _do((api) => api.arrive(s.id)))],
              )
            : (
                title: 'الشحنة في الطريق',
                text: buyer ? 'كود الاستلام هيظهرلك لما الناقل يوصل.' : 'فلوسك هتتحول أول ما المشتري يستلم.',
                actions: const [],
              );
      case ShipmentStatus.atReceiver:
        if (carrier) {
          return (
            title: 'خلي المستلم يعاين',
            text: 'بعد ما يتأكد هيديك كود من 6 أرقام.',
            actions: [
              main(
                'أدخل كود التسليم',
                () => _enterCode(title: 'تسليم الشحنة', hint: 'الكود اللي مع المستلم'),
              ),
            ],
          );
        }
        if (!buyer) {
          return (title: 'الناقل عند المستلم', text: 'المشتري بيعاين الشحنة دلوقتي.', actions: const []);
        }
        return (
          title: 'عاين الشحنة الأول',
          text: 'ماتديش الكود قبل ما تتأكد من البضاعة. بعد الكود الفلوس بتتحول فورًا ومش هترجع.',
          actions: [..._codeActions('عاينت، اعرض كود الاستلام', main, other), other('مش هستلم', _refuse)],
        );
      case ShipmentStatus.returning:
        if (carrier) {
          return (
            title: 'رجّع البضاعة للبايع',
            text: 'خد منه كود الإرجاع عشان حسابك يتقفل.',
            actions: [
              main('رجّعت البضاعة', () => _enterCode(title: 'إرجاع الشحنة', hint: 'الكود اللي مع البايع')),
            ],
          );
        }
        return (
          title: 'البضاعة راجعة للبايع',
          text: seller
              ? 'ادي الكود للناقل بعد ما تستلم بضاعتك.'
              : 'فلوسك هترجعلك أول ما البايع يستلم بضاعته.',
          actions: [if (seller) ..._codeActions('اعرض كود الإرجاع', main, other)],
        );
      case ShipmentStatus.disputed:
        return (
          title: 'بنراجع البلاغ',
          text: 'الفلوس محجوزة ومحدش هياخدها قبل القرار. هنبلغك بالنتيجة.',
          actions: const [],
        );
      case ShipmentStatus.delivered:
        return (
          title: 'الشحنة اتسلمت',
          text: carrier
              ? 'اتضاف لمحفظتك ${s.money!.carrierGets.label}.'
              : seller && s.isSale
              ? 'اتضاف لمحفظتك ${s.money!.sellerGets.label}.'
              : 'شكرًا إنك استخدمت Torod Now.',
          actions: const [],
        );
      case ShipmentStatus.returned:
        return (title: 'البضاعة رجعت للبايع', text: 'الحساب اتقفل.', actions: const []);
      case ShipmentStatus.resolved:
        return (title: 'البلاغ اتقفل', text: 'المبلغ راجع كامل للمشتري.', actions: const []);
      case ShipmentStatus.cancelled:
        return (
          title: 'الشحنة اتلغت',
          text: s.money != null && buyer
              ? 'لو كنت دفعت، المبلغ راجعلك. تابعه من محفظتك.'
              : 'مفيش حاجة مطلوبة منك.',
          actions: const [],
        );
      case ShipmentStatus.expired:
        return (title: 'الشحنة انتهت مدتها', text: 'تقدر تعمل شحنة جديدة بسعر أعلى.', actions: const []);
    }
  }

  List<Widget> _codeActions(
    String label,
    Widget Function(String, VoidCallback) main,
    Widget Function(String, VoidCallback) other,
  ) => [if (_code == null) main(label, _showCode) else other('غيّر الكود', _newCode)];

  bool get _canReport => const {
    ShipmentStatus.funded,
    ShipmentStatus.headingToPickup,
    ShipmentStatus.inTransit,
    ShipmentStatus.atReceiver,
    ShipmentStatus.returning,
  }.contains(s.status);

  @override
  Widget build(BuildContext context) {
    final now = _now;
    final map = s.carrierAt;
    final people = [
      if (s.buyer case final p?) ('المشتري', p),
      if (s.seller case final p? when s.isSale) ('البايع', p),
      if (s.carrier case final p?) ('الناقل', p),
    ];
    final myId = SessionScope.of(context).me?.id;
    final toRate = s.status == ShipmentStatus.delivered || s.status == ShipmentStatus.returned
        ? people.where((p) => p.$2.id != myId && !s.ratedByMe.contains(p.$2.id)).toList()
        : const <(String, Party)>[];

    return PageBody(
      onRefresh: widget.refresh,
      actions: now.actions,
      children: [
        Align(alignment: AlignmentDirectional.centerStart, child: ToneChip(s.status.label, s.status.tone)),
        NoteBox(now.text, title: now.title, tone: s.status.tone),
        if (_code case final code?) _CodeCard(code),
        for (final r in s.reports)
          SectionCard(
            title: 'البلاغ',
            children: [
              Text(r.reason),
              if (r.photos.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final id in r.photos) ServerImage(id, label: 'صورة البلاغ')],
                ),
              Text(timeLabel(r.at), style: Theme.of(context).textTheme.bodyMedium?.muted),
            ],
          ),
        for (final (label, person) in toRate)
          _RateCard(
            label: label,
            name: person.name,
            onRate: (stars) async {
              if (await _do((api) => api.rate(s.id, to: person.id, stars: stars)) && mounted) {
                say('شكرًا على تقييمك.');
              }
            },
          ),
        for (final offer in widget.offers)
          _OfferCard(
            offer,
            onChoose: !s.iChoose || busy
                ? null
                : () async {
                    final yes = await confirm(
                      context,
                      title: 'تختار عرض ${offer.carrierName}؟',
                      text: 'سعر النقل ${offer.price.label}.',
                      yes: 'أختار العرض',
                    );
                    if (yes) await _do((api) => api.choose(s.id, offer));
                  },
          ),
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 200,
            child: TorodMap(
              pickup: s.pickup.point,
              dropoff: s.dropoff.point,
              carrier: map == null ? null : LatLng(map.lat, map.lng),
            ),
          ),
        ),
        SectionCard(
          title: 'الشحنة',
          children: [
            RouteLine(from: s.pickup.address, to: s.dropoff.address),
            InfoRow('الوصف', s.description),
            InfoRow('النوع', s.category.label),
            InfoRow('الوزن', '${s.weightKg} كيلو'),
            InfoRow('العربية', s.vehicle.label),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final id in s.photos) ServerImage(id),
                if (s.pickupPhoto case final id?) ServerImage(id, label: 'صورة وقت الاستلام'),
              ],
            ),
          ],
        ),
        _moneyCard(),
        if (people.isNotEmpty)
          SectionCard(
            title: 'الأطراف',
            children: [
              for (final (label, person) in people)
                Row(
                  children: [
                    Expanded(child: InfoRow(label, person.name)),
                    if (person.phone case final phone? when person.id != myId)
                      IconButton(
                        tooltip: 'اتصل بـ${person.name}',
                        icon: const Icon(Icons.call_outlined),
                        onPressed: () => run(() => device.call(phone)),
                      ),
                  ],
                ),
              if (people.length > 1 && people.every((p) => p.$2.phone == null || p.$2.id == myId))
                Text('الأرقام بتظهر بعد الدفع.', style: Theme.of(context).textTheme.bodyMedium?.muted),
            ],
          ),
        if (s.events.isNotEmpty)
          SectionCard(
            title: 'اللي حصل',
            children: [for (final e in s.events.reversed) InfoRow(timeLabel(e.at), e.to.label)],
          ),
        if (_canReport)
          TextButton.icon(
            onPressed: busy ? null : _report,
            icon: const Icon(Icons.report_outlined),
            label: const Text('بلّغ عن مشكلة'),
          ),
      ],
    );
  }

  Widget _moneyCard() {
    final deal = s.money;
    return SectionCard(
      title: 'الفلوس',
      children: [
        if (s.isSale) InfoRow('تمن البضاعة', s.goodsPrice.label),
        if (deal == null) ...[
          InfoRow('سعر النقل المقترح', s.askedFee.label),
          if (s.isSale) InfoRow('النقل على', s.feePayer.label),
        ] else ...[
          InfoRow('أجرة النقل', deal.fee.label),
          if (s.isSale) InfoRow('النقل على', s.feePayer.label),
          const Divider(height: 1),
          if (s.iAmBuyer) ...[
            if (deal.serviceFee.piastres > 0) InfoRow('رسوم خدمة الدفع الأونلاين', deal.serviceFee.label),
            InfoRow('إجمالي المشتري', deal.cardTotal.label, strong: true),
            if (deal.paidFromWallet) const InfoRow('الدفع', 'من رصيد المحفظة'),
          ],
          if (s.iAmSeller && s.isSale) InfoRow('البايع هياخد', deal.sellerGets.label, strong: true),
          if (s.iAmCarrier) ...[
            InfoRow('عمولة التطبيق', deal.commission.label),
            InfoRow('هتاخد', deal.carrierGets.label, strong: true),
          ],
        ],
      ],
    );
  }
}

/// Quick steps up from the price now, or any price typed in.
class _RaiseSheet extends StatefulWidget {
  const _RaiseSheet(this.shipment);
  final Shipment shipment;

  @override
  State<_RaiseSheet> createState() => _RaiseSheetState();
}

class _RaiseSheetState extends State<_RaiseSheet> with ActionRunner {
  late final int _now = widget.shipment.askedFee.piastres;
  late final _price = TextEditingController(text: Money(_now + 1000).typed);
  String? _problem;

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  @override
  void say(String message) => setState(() => _problem = message);

  Future<void> _save() async {
    final price = Money.parse(_price.text);
    if (price == null || price.piastres < _now + 500) {
      return say('لازم يزيد 5 جنيه على الأقل، يعني من ${Money(_now + 500).label}.');
    }
    setState(() => _problem = null);
    final api = context.api;
    if (await run(() => api.raise(widget.shipment.id, price)) && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 24, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text('زوّد سعر النقل', style: Theme.of(context).textTheme.titleLarge?.bold),
          Text('السعر المقترح دلوقتي ${Money(_now).label}. السعر الأعلى بيجيب عروض أسرع.'),
          Wrap(
            spacing: 8,
            children: [
              for (final more in const [10, 20, 50])
                ActionChip(
                  label: Text('+$more جنيه'),
                  onPressed: () => setState(() => _price.text = Money(_now + more * 100).typed),
                ),
            ],
          ),
          TextField(
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'السعر الجديد',
              suffixText: 'جنيه',
              errorText: _problem,
              errorMaxLines: 3,
            ),
          ),
          FilledButton(onPressed: busy ? null : _save, child: const Text('ارفع السعر')),
        ],
      ),
    );
  }
}

class _CodeCard extends StatelessWidget {
  const _CodeCard(this.code);
  final String code;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      children: [
        const Text('الكود', textAlign: TextAlign.center),
        Semantics(
          label: 'الكود ${code.split('').join(' ')}',
          excludeSemantics: true,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              code,
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w700,
                letterSpacing: 10,
                color: Brand.navy,
              ),
            ),
          ),
        ),
        const Text('قوله للناقل وهو قدامك بس. ماتبعتوش في رسالة.', textAlign: TextAlign.center),
      ],
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard(this.offer, {required this.onChoose});

  final Offer offer;
  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final rating = offer.rating;
    return SectionCard(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(offer.carrierName, style: text.titleMedium?.bold),
                  Text(
                    '${rating == null ? 'لسه مفيش تقييم' : 'تقييم ${rating.toStringAsFixed(1)} من 5'}'
                    ' · ${offer.trips} رحلة · يوصل خلال ${etaLabel(offer.etaMinutes)}',
                    style: text.bodyMedium?.muted,
                  ),
                ],
              ),
            ),
            Text(offer.price.label, style: text.titleLarge?.bold),
          ],
        ),
        if (onChoose != null) FilledButton(onPressed: onChoose, child: const Text('أختار العرض ده')),
      ],
    );
  }
}

class _RateCard extends StatelessWidget {
  const _RateCard({required this.label, required this.name, required this.onRate});

  final String label;
  final String name;
  final ValueChanged<int> onRate;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'قيّم $label: $name',
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var stars = 1; stars <= 5; stars++)
              IconButton(
                tooltip: '$stars من 5',
                iconSize: 36,
                icon: const Icon(Icons.star_border_rounded),
                onPressed: () => onRate(stars),
              ),
          ],
        ),
        Text(
          '1 وحش، 5 ممتاز',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.muted,
        ),
      ],
    );
  }
}

/// What went wrong, with photos of it: staff decide where the money goes from these.
class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.title, required this.hint, required this.yes, required this.submit});

  final String title;
  final String hint;
  final String yes;
  final Future<void> Function(String reason, List<String> photos) submit;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> with ActionRunner {
  static const _most = 5;
  final _reason = TextEditingController();
  final List<({Uint8List bytes, String id})> _photos = [];
  String? _problem;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  void say(String message) => setState(() => _problem = message);

  Future<void> _add({required bool camera}) => run(() async {
    final api = context.api;
    final bytes = await device.takePhoto(camera: camera);
    if (bytes == null) return;
    final id = await api.upload(bytes);
    if (mounted) setState(() => _photos.add((bytes: bytes, id: id)));
  });

  Future<void> _send() async {
    final reason = _reason.text.trim();
    if (reason.length < 3) return say('اكتب إيه المشكلة.');
    setState(() => _problem = null);
    final done = await run(() => widget.submit(reason, [for (final p in _photos) p.id]));
    if (done && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final full = busy || _photos.length >= _most;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 24, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge?.bold),
          TextField(
            controller: _reason,
            minLines: 2,
            maxLines: 5,
            maxLength: 1000,
            decoration: InputDecoration(
              labelText: widget.hint,
              errorText: _problem,
              errorMaxLines: 3,
              counterText: '',
            ),
          ),
          const Text('ضيف صور للمشكلة، لحد 5. دي أهم حاجة بنحكم بيها.'),
          if (_photos.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in _photos)
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(p.bytes, width: 96, height: 96, fit: BoxFit.cover),
                      ),
                      PositionedDirectional(
                        top: 0,
                        end: 0,
                        child: IconButton.filled(
                          tooltip: 'شيل الصورة',
                          iconSize: 18,
                          onPressed: busy ? null : () => setState(() => _photos.remove(p)),
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: full ? null : () => _add(camera: true),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('صوّر'),
                ),
              ),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: full ? null : () => _add(camera: false),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('من الصور'),
                ),
              ),
            ],
          ),
          FilledButton(onPressed: busy ? null : _send, child: Text(widget.yes)),
        ],
      ),
    );
  }
}

class _CodeSheet extends StatefulWidget {
  const _CodeSheet({required this.title, required this.hint, required this.needsPhoto, required this.submit});

  final String title;
  final String hint;
  final bool needsPhoto;
  final Future<void> Function(String code, String? photoId) submit;

  @override
  State<_CodeSheet> createState() => _CodeSheetState();
}

class _CodeSheetState extends State<_CodeSheet> with ActionRunner {
  final _code = TextEditingController();
  ({Uint8List bytes, String id})? _photo;
  String? _problem;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  // Problems are shown inside the sheet, next to the field.
  @override
  void say(String message) => setState(() => _problem = message);

  Future<void> _takePhoto() => run(() async {
    final api = context.api;
    final bytes = await device.takePhoto(camera: true);
    if (bytes == null) return;
    final id = await api.upload(bytes);
    if (mounted) setState(() => _photo = (bytes: bytes, id: id));
  });

  Future<void> _submit() async {
    final code = latinDigits(_code.text.trim());
    if (widget.needsPhoto && _photo == null) return say('صوّر الشحنة الأول.');
    if (code.length != 6) return say('الكود 6 أرقام.');
    setState(() => _problem = null);
    if (await run(() => widget.submit(code, _photo?.id)) && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 24, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge?.bold),
          if (widget.needsPhoto) ...[
            if (_photo case final photo?)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(photo.bytes, height: 140, fit: BoxFit.cover),
              ),
            OutlinedButton.icon(
              onPressed: busy ? null : _takePhoto,
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(_photo == null ? 'صوّر الشحنة' : 'صوّر تاني'),
            ),
          ],
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [LengthLimitingTextInputFormatter(6)],
            decoration: InputDecoration(labelText: widget.hint, errorText: _problem, errorMaxLines: 3),
          ),
          FilledButton(onPressed: busy ? null : _submit, child: const Text('تأكيد')),
        ],
      ),
    );
  }
}
