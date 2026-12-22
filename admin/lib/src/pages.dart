import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

List<Json> _rows(dynamic list) => (list as List).cast<Json>();
String _at(dynamic value) => timeLabel(DateTime.parse(value as String).toLocal());

/// People and vehicles waiting to be verified come first.
class CarriersPage extends StatelessWidget {
  const CarriersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    return Live<List<Json>>(
      load: () async => _rows(await api.send('GET', '/admin/carriers')),
      every: const Duration(seconds: 20),
      builder: (context, rows, refresh) => PageBody(
        onRefresh: refresh,
        children: [
          if (rows.isEmpty)
            const EmptyState(
              icon: Icons.badge_outlined,
              title: 'مفيش طلبات توثيق',
              text: 'أي ناقل جديد هيظهر هنا.',
            ),
          for (final row in rows) _CarrierCard(key: ValueKey(row['userId']), row: row, refresh: refresh),
        ],
      ),
    );
  }
}

class _CarrierCard extends StatefulWidget {
  const _CarrierCard({required this.row, required this.refresh, super.key});

  final Json row;
  final Future<void> Function() refresh;

  @override
  State<_CarrierCard> createState() => _CarrierCardState();
}

class _CarrierCardState extends State<_CarrierCard> with ActionRunner {
  Future<void> _patch(String path, Json body) async {
    final api = context.api;
    await run(() => api.send('PATCH', path, body));
    await widget.refresh();
  }

  Future<void> _setPerson(String status, {bool askWhy = false}) async {
    String? note;
    if (askWhy) {
      note = await askText(context, title: 'السبب', hint: 'هيظهر للناقل', yes: 'تأكيد');
      if (note == null) return;
      if (note.length > 300) note = note.substring(0, 300);
    }
    await _patch('/admin/carriers/${widget.row['userId']}', {'status': status, 'note': note});
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final status = ReviewStatus.values.byName(row['status'] as String);
    final vehicles = [for (final v in _rows(row['vehicles'])) Vehicle.from(v)];
    final name = (row['name'] as String).isEmpty ? 'من غير اسم' : row['name'] as String;
    Widget small(String label, VoidCallback onTap, {bool main = false}) => main
        ? FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
            onPressed: busy ? null : onTap,
            child: Text(label),
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(96, 44)),
            onPressed: busy ? null : onTap,
            child: Text(label),
          );
    return SectionCard(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$name · \u200E${row['phone']}',
                style: Theme.of(context).textTheme.titleMedium?.bold,
              ),
            ),
            ToneChip(status.label, status.tone),
          ],
        ),
        if (row['note'] != null) Text('ملاحظة: ${row['note']}'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ServerImage(row['idFront'] as String, size: 120, label: 'وش البطاقة'),
            ServerImage(row['idBack'] as String, size: 120, label: 'ضهر البطاقة'),
            ServerImage(row['selfie'] as String, size: 120, label: 'الصورة الشخصية'),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (status != ReviewStatus.approved)
              small('وثّق الشخص', () => _setPerson('approved'), main: true),
            if (status == ReviewStatus.pending) small('ارفض', () => _setPerson('rejected', askWhy: true)),
            if (status == ReviewStatus.approved) small('وقّفه', () => _setPerson('suspended', askWhy: true)),
          ],
        ),
        for (final v in vehicles) ...[
          const Divider(height: 1),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ServerImage(v.licence!, size: 72, label: 'الرخصة'),
              Text('${v.kind.label} · ${v.plate}'),
              ToneChip(v.status.label, v.status.tone),
              if (v.status != ReviewStatus.approved)
                small(
                  'وثّق العربية',
                  () => _patch('/admin/vehicles/${v.id}', {'status': 'approved'}),
                  main: true,
                ),
              if (v.status != ReviewStatus.rejected)
                small('ارفض العربية', () => _patch('/admin/vehicles/${v.id}', {'status': 'rejected'})),
            ],
          ),
        ],
      ],
    );
  }
}

class DisputesPage extends StatelessWidget {
  const DisputesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    return Live<List<Json>>(
      load: () async => _rows(await api.send('GET', '/admin/disputes')),
      every: const Duration(seconds: 20),
      builder: (context, rows, refresh) => PageBody(
        onRefresh: refresh,
        children: [
          if (rows.isEmpty)
            const EmptyState(
              icon: Icons.gavel_outlined,
              title: 'مفيش بلاغات',
              text: 'أي بلاغ جديد هيظهر هنا.',
            ),
          for (final row in rows)
            Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                title: Text('شحنة رقم ${row['shipmentId']}: ${row['reason']}'),
                subtitle: Text(_at(row['at'])),
                trailing: row['status'] == 'open'
                    ? const ToneChip('محتاج قرار', Tone.bad)
                    : const ToneChip('اتقفل', Tone.good),
                onTap: () async {
                  await openReview(context, row['shipmentId'] as int);
                  await refresh();
                },
              ),
            ),
        ],
      ),
    );
  }
}

String _who(Shipment s, int? id) => id == null
    ? 'النظام'
    : id == s.buyer?.id
    ? 'المشتري'
    : id == s.seller?.id
    ? 'البايع'
    : 'الناقل';

/// A search box over a list that asks the server for what was typed.
class _Searchable extends StatefulWidget {
  const _Searchable({required this.hint, required this.builder});

  final String hint;
  final Widget Function(String query) builder;

  @override
  State<_Searchable> createState() => _SearchableState();
}

class _SearchableState extends State<_Searchable> {
  final _text = TextEditingController();
  Timer? _pause;
  String _query = '';

  @override
  void dispose() {
    _pause?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _pause?.cancel();
    _pause = Timer(const Duration(milliseconds: 400), () => setState(() => _query = text.trim()));
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: TextField(
          controller: _text,
          maxLength: 100,
          onChanged: _typed,
          decoration: InputDecoration(
            labelText: widget.hint,
            prefixIcon: const Icon(Icons.search),
            counterText: '',
          ),
        ),
      ),
      Expanded(
        child: KeyedSubtree(key: ValueKey(_query), child: widget.builder(Uri.encodeQueryComponent(_query))),
      ),
    ],
  );
}

class UsersPage extends StatelessWidget {
  const UsersPage(this.me, {super.key});

  final Me me;

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    return _Searchable(
      hint: 'دوّر بالاسم أو رقم الموبايل',
      builder: (query) => Live<List<Json>>(
        load: () async => _rows(await api.send('GET', '/admin/users?q=$query')),
        every: const Duration(seconds: 20),
        builder: (context, rows, refresh) => PageBody(
          onRefresh: refresh,
          children: [
            if (rows.isEmpty)
              const EmptyState(
                icon: Icons.person_search_outlined,
                title: 'مفيش حد',
                text: 'جرب رقم أو اسم تاني.',
              ),
            for (final row in rows)
              _UserCard(key: ValueKey(row['id']), row: row, isMe: row['id'] == me.id, refresh: refresh),
          ],
        ),
      ),
    );
  }
}

const _roles = {'user': 'مستخدم', 'staff': 'موظف', 'admin': 'أدمن'};

class _UserCard extends StatefulWidget {
  const _UserCard({required this.row, required this.isMe, required this.refresh, super.key});

  final Json row;
  final bool isMe;
  final Future<void> Function() refresh;

  @override
  State<_UserCard> createState() => _UserCardState();
}

class _UserCardState extends State<_UserCard> with ActionRunner {
  Future<void> _change(
    Json change, {
    required String title,
    required String text,
    required String yes,
  }) async {
    final api = context.api;
    if (!await confirm(context, title: title, text: text, yes: yes)) return;
    await run(() => api.send('PATCH', '/admin/users/${widget.row['id']}', change));
    await widget.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final name = (row['name'] as String).isEmpty ? 'من غير اسم' : row['name'] as String;
    final blocked = row['blocked'] == 1;
    final role = row['role'] as String;
    final carrier = row['carrier'] as String?;
    return SectionCard(
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(
                '$name · \u200E${row['phone']}',
                style: Theme.of(context).textTheme.titleMedium?.bold,
              ),
            ),
            if (role != 'user') ToneChip(_roles[role]!, Tone.held),
            if (blocked) const ToneChip('موقوف', Tone.bad),
          ],
        ),
        InfoRow('الرصيد', Money(row['balance'] as int).label),
        if (carrier != null) InfoRow('ناقل', ReviewStatus.values.byName(carrier).label),
        InfoRow('رقم المستخدم', '${row['id']}'),
        if (!widget.isMe)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(96, 44)),
                onPressed: busy
                    ? null
                    : () => _change(
                        {'blocked': !blocked},
                        title: blocked ? 'ترجّع $name؟' : 'توقف $name؟',
                        text: blocked
                            ? 'هيقدر يدخل ويستخدم التطبيق تاني.'
                            : 'هيتمنع من التطبيق فورًا، حتى من سحب رصيده. شحناته الشغالة هتفضل زي ما هي.',
                        yes: blocked ? 'رجّعه' : 'وقّفه',
                      ),
                child: Text(blocked ? 'رجّعه' : 'وقّفه'),
              ),
              for (final MapEntry(:key, :value) in _roles.entries)
                if (key != role)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(96, 44)),
                    onPressed: busy
                        ? null
                        : () => _change(
                            {'role': key},
                            title: '$name يبقى $value؟',
                            text: switch (key) {
                              'staff' => 'هيشوف أوراق الناقلين وأرقام الناس، وهيحكم في البلاغات.',
                              'admin' => 'هيقدر يعمل كل حاجة زيك: الفلوس والإعدادات والصلاحيات.',
                              _ => 'مش هيقدر يدخل لوحة الإدارة.',
                            },
                            yes: 'تأكيد',
                          ),
                    child: Text('خليه $value'),
                  ),
            ],
          ),
      ],
    );
  }
}

class ShipmentsPage extends StatelessWidget {
  const ShipmentsPage({super.key});

  @override
  Widget build(BuildContext context) => _Searchable(
    hint: 'دوّر برقم الشحنة أو الوصف أو موبايل أي طرف',
    builder: (query) => _ShipmentList(query),
  );
}

class _ShipmentList extends StatelessWidget {
  const _ShipmentList(this.query);

  final String query;

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    return Live<List<Json>>(
      load: () async => _rows(await api.send('GET', '/admin/shipments?q=$query')),
      every: const Duration(seconds: 20),
      builder: (context, rows, refresh) => PageBody(
        onRefresh: refresh,
        children: [
          if (rows.isEmpty)
            const EmptyState(
              icon: Icons.inventory_2_outlined,
              title: 'مفيش شحنات',
              text: 'لو بتدوّر، جرب رقم أو كلمة تانية.',
            ),
          for (final row in rows)
            Builder(
              builder: (context) {
                final status = ShipmentStatus.of(row['status'] as String);
                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    title: Text('${row['id']} · ${row['description']}'),
                    subtitle: Text(
                      'البضاعة ${Money(row['goodsPrice'] as int).label} · ${_at(row['createdAt'])}',
                    ),
                    trailing: ToneChip(status.label, status.tone),
                    onTap: () => openReview(context, row['id'] as int),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

Future<void> openReview(BuildContext context, int id) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ReviewPage(id)));

/// Everything staff need to judge one shipment.
class ReviewPage extends StatelessWidget {
  const ReviewPage(this.id, {super.key});

  final int id;

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    return Scaffold(
      appBar: AppBar(title: Text('شحنة رقم $id')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Live<Shipment>(
            load: () => api.shipment(id),
            builder: (context, s, refresh) => _Review(shipment: s, refresh: refresh),
          ),
        ),
      ),
    );
  }
}

class _Review extends StatefulWidget {
  const _Review({required this.shipment, required this.refresh});

  final Shipment shipment;
  final Future<void> Function() refresh;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> with ActionRunner {
  Future<void> _resolve(String outcome, String title) async {
    final api = context.api;
    final note = await askText(context, title: title, hint: 'سبب القرار', yes: 'نفّذ القرار');
    if (note == null) return;
    await run(
      () => api.send('POST', '/admin/shipments/${widget.shipment.id}/resolve', {
        'outcome': outcome,
        'note': note,
      }),
    );
    await widget.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.shipment;
    final deal = s.money;
    Widget choice(String title, String effect, String outcome) => Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        title: Text(title),
        subtitle: Text(effect),
        trailing: const Icon(Icons.chevron_right),
        onTap: busy ? null : () => _resolve(outcome, title),
      ),
    );
    String person(Party? p) => p == null ? 'لسه' : '${p.name} · \u200E${p.phone ?? ''}';
    return PageBody(
      onRefresh: widget.refresh,
      children: [
        Align(alignment: AlignmentDirectional.centerStart, child: ToneChip(s.status.label, s.status.tone)),
        for (final r in s.reports) ...[
          NoteBox(r.reason, title: 'بلاغ من ${_who(s, r.openedBy)} · ${timeLabel(r.at)}', tone: Tone.bad),
          if (r.photos.isEmpty)
            const Text('من غير صور.')
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final id in r.photos) ServerImage(id, size: 140, label: 'صورة البلاغ')],
            ),
        ],
        if (s.status == ShipmentStatus.disputed && deal != null) ...[
          Text('القرار', style: Theme.of(context).textTheme.titleMedium?.bold),
          choice(
            'اعتبرها اتسلمت',
            'البايع ياخد ${deal.sellerGets.label} والناقل ${deal.carrierGets.label}',
            'deliver',
          ),
          choice(
            'ترجع، والغلط على المشتري',
            'بعد الإرجاع المشتري يرجعله ${Money(deal.buyerTotal.piastres - deal.fee.piastres).label}',
            'return_buyer_fault',
          ),
          choice(
            'ترجع، والغلط على البايع',
            'المشتري يرجعله ${deal.cardTotal.label} كامل، والبايع عليه ${deal.fee.label}',
            'return_seller_fault',
          ),
          choice(
            'رجّع الفلوس للمشتري وبس',
            'للبضاعة الضايعة: يرجعله ${deal.cardTotal.label}، والناقل والبايع مش هياخدوا حاجة',
            'refund',
          ),
        ],
        SectionCard(
          title: 'الأطراف',
          children: [
            InfoRow('المشتري', person(s.buyer)),
            InfoRow('البايع', person(s.seller)),
            InfoRow('الناقل', person(s.carrier)),
          ],
        ),
        SectionCard(
          title: 'الشحنة',
          children: [
            InfoRow('الوصف', s.description),
            InfoRow('من', s.pickup.address),
            InfoRow('إلى', s.dropoff.address),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final id in s.photos) ServerImage(id, size: 140),
                if (s.pickupPhoto case final id?) ServerImage(id, size: 140, label: 'صورة وقت الاستلام'),
              ],
            ),
            if (s.pickupPhoto != null) const Text('آخر صورة هي اللي الناقل صوّرها وقت الاستلام.'),
          ],
        ),
        SectionCard(
          title: 'الفلوس',
          children: [
            InfoRow('تمن البضاعة', s.goodsPrice.label),
            InfoRow('النقل على', s.feePayer.label),
            if (deal != null) ...[
              InfoRow('أجرة النقل', deal.fee.label),
              if (deal.serviceFee.piastres > 0) InfoRow('رسوم الخدمة', deal.serviceFee.label),
              InfoRow('المشتري', deal.cardTotal.label, strong: true),
              if (deal.paidFromWallet) const InfoRow('الدفع', 'من رصيد المحفظة'),
            ],
          ],
        ),
        SectionCard(
          title: 'اللي حصل',
          children: [
            for (final e in s.events)
              InfoRow(timeLabel(e.at), '${e.to.label}${e.note == null ? '' : ': ${e.note}'}'),
          ],
        ),
      ],
    );
  }
}

class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    return Live<Json>(
      load: () async => await api.send('GET', '/admin/accounts') as Json,
      every: const Duration(seconds: 20),
      builder: (context, a, refresh) {
        String money(String key) => Money(a[key] as int).label;
        final stuck = _rows(a['unfinishedTransfers']);
        final debts = _rows(a['debts']);
        return PageBody(
          onRefresh: refresh,
          children: [
            SectionCard(
              title: 'المفروض يبقى عند شركة الدفع',
              children: [
                InfoRow('الإجمالي', money('atProvider'), strong: true),
                const Divider(height: 1),
                InfoRow('محجوز لشحنات شغالة', money('held')),
                InfoRow('أرصدة المستخدمين', money('owedToUsers')),
                InfoRow('دخل التطبيق (عمولات ورسوم خدمة)', money('revenue'), strong: true),
              ],
            ),
            const Text('دخل التطبيق قبل رسوم شركة الدفع. قارن الإجمالي بكشفها.'),
            _checkCard(a['lastCheck'] as Json?),
            SectionCard(
              title: 'رصيد حساب السحب',
              children: [
                if (a['payoutBudget'] case final int budget)
                  InfoRow('المتاح للتحويل', Money(budget).label, strong: true),
                Text(
                  a['payoutBudget'] == null
                      ? 'مش معروف دلوقتي. في وضع التجربة مفيش حساب حقيقي.'
                      : 'لو خلص، طلبات السحب بتستنى لحد ما تشحنه.',
                ),
              ],
            ),
            SectionCard(
              title: 'تحويلات لسه ماخلصتش',
              children: [
                if (stuck.isEmpty) const Text('كله اتحول.'),
                for (final t in stuck)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${t['kind'] == 'refund' ? 'إرجاع' : 'سحب'} · ${Money(t['amount'] as int).label}'
                          ' · مستخدم ${t['userId']}${t['error'] == null ? '' : '\n${t['error']}'}',
                        ),
                      ),
                      ToneChip(
                        t['status'] == 'failed' ? 'مانجحش' : 'بيتحول',
                        t['status'] == 'failed' ? Tone.bad : Tone.held,
                      ),
                      if (t['status'] == 'failed') _RetryRefund(t['id'] as String, refresh),
                    ],
                  ),
              ],
            ),
            SectionCard(
              title: 'مستخدمين عليهم فلوس',
              children: [
                if (debts.isEmpty) const Text('مفيش.'),
                for (final d in debts) InfoRow('مستخدم ${d['userId']}', Money(d['balance'] as int).label),
              ],
            ),
          ],
        );
      },
    );
  }
}

Widget _checkCard(Json? check) {
  final problems = (check?['problems'] as List? ?? const []).cast<String>();
  return SectionCard(
    title: 'المطابقة اليومية مع شركة الدفع',
    children: [
      if (check == null)
        const Text('لسه مفيش. بتتعمل لوحدها كل يوم لما الدفع الحقيقي يشتغل.')
      else if (problems.isEmpty)
        NoteBox('يوم ${check['day']}: ${check['checked']} حركة، كلها مظبوطة.', tone: Tone.good)
      else
        NoteBox(problems.join('\n'), title: 'يوم ${check['day']}: ${problems.length} فرق', tone: Tone.bad),
    ],
  );
}

class _RetryRefund extends StatefulWidget {
  const _RetryRefund(this.id, this.refresh);
  final String id;
  final Future<void> Function() refresh;

  @override
  State<_RetryRefund> createState() => _RetryRefundState();
}

class _RetryRefundState extends State<_RetryRefund> with ActionRunner {
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: busy
        ? null
        : () async {
            final api = context.api;
            await run(() => api.send('POST', '/admin/transfers/${widget.id}/retry'));
            await widget.refresh();
          },
    child: const Text('حوّل تاني'),
  );
}

enum _Unit { percent, pounds, minutes, hours, count, onOff }

final _settings = <String, (String, _Unit)>{
  'commission_bps': ('عمولة التطبيق من أجرة النقل', _Unit.percent),
  'cancel_fee_bps': ('رسوم الإلغاء بعد تحرك الناقل', _Unit.percent),
  'pay_minutes': ('مهلة الدفع بعد اختيار العرض', _Unit.minutes),
  'open_hours': ('مدة استقبال العروض', _Unit.hours),
  'delivery_hours': ('أقصى مدة للتسليم', _Unit.hours),
  'new_carrier_goods_cap': ('أقصى تمن بضاعة لناقل جديد', _Unit.pounds),
  'trusted_carrier_goods_cap': ('أقصى تمن بضاعة لناقل موثوق', _Unit.pounds),
  'trusted_after_trips': ('الناقل يبقى موثوق بعد', _Unit.count),
  'service_fee_bps': ('رسوم الخدمة على المشتري: نسبة', _Unit.percent),
  'service_fee_fixed': ('رسوم الخدمة على المشتري: مبلغ ثابت', _Unit.pounds),
  'payments_on': ('استقبال الدفع', _Unit.onOff),
  'withdrawals_on': ('سحب الأرصدة', _Unit.onOff),
  // The suggested transport price: a start price, then so much per road kilometre.
  for (final v in VehicleKind.values) ...{
    'price_start_${v.name}': ('السعر المقترح، ${v.label}: سعر البداية', _Unit.pounds),
    'price_km_${v.name}': ('السعر المقترح، ${v.label}: لكل كيلو', _Unit.pounds),
  },
};

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with ActionRunner {
  late final Map<String, TextEditingController> _fields = {
    for (final name in _settings.keys) name: TextEditingController(),
  };
  Json? _saved;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final f in _fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  // Percentages and pounds are stored a hundred times bigger.
  bool _isHundredths(String name) => const {_Unit.percent, _Unit.pounds}.contains(_settings[name]!.$2);

  String _text(String name, int value) {
    if (!_isHundredths(name)) return '$value';
    final rest = value % 100;
    return rest == 0 ? '${value ~/ 100}' : '${value ~/ 100}.${rest.toString().padLeft(2, '0')}';
  }

  void _show(Json values) => setState(() {
    _saved = values;
    for (final MapEntry(:key, :value) in _fields.entries) {
      value.text = _text(key, values[key] as int);
    }
  });

  Future<void> _load() => run(() async {
    final values = await context.api.send('GET', '/admin/settings') as Json;
    if (mounted) _show(values);
  });

  Future<void> _save() async {
    final changed = <String, int>{};
    for (final MapEntry(:key, :value) in _fields.entries) {
      final typed = Money.parse(value.text);
      if (typed == null || (!_isHundredths(key) && typed.piastres % 100 != 0)) {
        return say('راجع "${_settings[key]!.$1}".');
      }
      final number = _isHundredths(key) ? typed.piastres : typed.piastres ~/ 100;
      if (number != _saved![key]) changed[key] = number;
    }
    if (changed.isEmpty) return say('مفيش حاجة اتغيرت.');
    final api = context.api;
    final yes = await confirm(
      context,
      title: 'تحفظ الإعدادات؟',
      text: 'النسب والرسوم هتتطبق على العروض اللي تتختار من دلوقتي. وقف الدفع أو السحب بيتنفذ فورًا.',
      yes: 'احفظ',
    );
    if (!yes) return;
    final ok = await run(() async {
      final values = await api.send('PATCH', '/admin/settings', changed) as Json;
      if (mounted) _show(values);
    });
    if (ok && mounted) say('اتحفظت.');
  }

  @override
  Widget build(BuildContext context) {
    if (_saved == null) {
      return Center(
        child: busy
            ? const CircularProgressIndicator()
            : TextButton(onPressed: _load, child: const Text('حمّل الإعدادات')),
      );
    }
    return PageBody(
      actions: [FilledButton(onPressed: busy ? null : _save, child: const Text('احفظ'))],
      children: [
        for (final MapEntry(:key, :value) in _settings.entries)
          if (value.$2 == _Unit.onOff)
            SwitchListTile(
              title: Text(value.$1),
              subtitle: const Text('وقفه في الطوارئ. الفلوس الراجعة للمشتري مابتتوقفش.'),
              value: _fields[key]!.text == '1',
              onChanged: (on) => setState(() => _fields[key]!.text = on ? '1' : '0'),
            )
          else
            TextField(
              controller: _fields[key],
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: value.$1,
                suffixText: switch (value.$2) {
                  _Unit.percent => '%',
                  _Unit.pounds => 'جنيه',
                  _Unit.minutes => 'دقيقة',
                  _Unit.hours => 'ساعة',
                  _Unit.count => 'رحلة',
                  _Unit.onOff => null,
                },
              ),
            ),
      ],
    );
  }
}
