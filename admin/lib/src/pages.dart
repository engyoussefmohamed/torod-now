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
    final style = Theme.of(context).textTheme;
    return SectionCard(
      children: [
        _Person(name: name, phone: row['phone'] as String, chip: ToneChip(status.label, status.tone)),
        if (row['note'] != null) NoteBox('ملاحظة: ${row['note']}', tone: Tone.held),
        Text('أوراق الشخص', style: style.titleSmall?.bold.muted),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            ServerImage(row['idFront'] as String, size: 132, label: 'وش البطاقة'),
            ServerImage(row['idBack'] as String, size: 132, label: 'ضهر البطاقة'),
            ServerImage(row['selfie'] as String, size: 132, label: 'الصورة الشخصية'),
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
        for (final v in vehicles)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Brand.ground,
              borderRadius: BorderRadius.circular(Brand.radiusSmall),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ServerImage(v.licence!, size: 72, label: 'الرخصة'),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text('${v.kind.label} · ${v.plate}', style: style.bodyLarge?.bold),
                    ToneChip(v.status.label, v.status.tone),
                  ],
                ),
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
          ),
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
          if (rows.isNotEmpty)
            ListGroup([
              for (final row in rows)
                ActionTile(
                  icon: row['status'] == 'open' ? Icons.report_gmailerrorred_rounded : Icons.task_alt_rounded,
                  tone: row['status'] == 'open' ? Tone.bad : Tone.good,
                  title: 'شحنة رقم ${row['shipmentId']}: ${row['reason']}',
                  subtitle: _at(row['at']),
                  trailing: row['status'] == 'open'
                      ? const ToneChip('محتاج قرار', Tone.bad)
                      : const ToneChip('اتقفل', Tone.good),
                  onTap: () async {
                    await openReview(context, row['shipmentId'] as int);
                    await refresh();
                  },
                ),
            ]),
        ],
      ),
    );
  }
}

/// A person's initial, name and phone, with their state on the end.
class _Person extends StatelessWidget {
  const _Person({required this.name, required this.phone, required this.chip});

  final String name;
  final String phone;
  final Widget chip;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Row(
      spacing: 12,
      children: [
        Avatar(name),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: style.titleMedium?.bold),
              Text('\u200E$phone', style: style.bodyMedium?.muted),
            ],
          ),
        ),
        chip,
      ],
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
        _Person(
          name: name,
          phone: row['phone'] as String,
          chip: Wrap(
            spacing: 6,
            children: [
              if (role != 'user') ToneChip(_roles[role]!, Tone.held),
              if (blocked) const ToneChip('موقوف', Tone.bad),
            ],
          ),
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
          if (rows.isNotEmpty)
            ListGroup([
              for (final row in rows)
                Builder(
                  builder: (context) {
                    final status = ShipmentStatus.of(row['status'] as String);
                    return ActionTile(
                      icon: Icons.inventory_2_outlined,
                      tone: status.tone,
                      title: '${row['id']} · ${row['description']}',
                      subtitle: 'البضاعة ${Money(row['goodsPrice'] as int).label} · ${_at(row['createdAt'])}',
                      trailing: ToneChip(status.label, status.tone),
                      onTap: () => openReview(context, row['id'] as int),
                    );
                  },
                ),
            ]),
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
    final style = Theme.of(context).textTheme;
    Widget choice(String title, String effect, String outcome, IconData icon, Tone tone) => ActionTile(
      icon: icon,
      tone: tone,
      title: title,
      subtitle: effect,
      onTap: busy ? null : () => _resolve(outcome, title),
    );
    Widget person(String role, Party? p) => Row(
      spacing: 12,
      children: [
        if (p == null)
          const IconBadge(Icons.person_outline_rounded, round: true)
        else
          Avatar(p.name, size: 40),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(role, style: style.bodySmall?.muted),
              Text(
                p == null ? 'لسه' : '${p.name} · \u200E${p.phone ?? ''}',
                style: style.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ],
    );
    final disputed = s.status == ShipmentStatus.disputed;
    return PageBody(
      onRefresh: widget.refresh,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: StatusHeader(
              icon: disputed ? Icons.gavel_rounded : Icons.inventory_2_outlined,
              tone: s.status.tone,
              label: s.status.label,
              title: s.description,
              text: '${s.pickup.address} ← ${s.dropoff.address}',
            ),
          ),
        ),
        for (final r in s.reports) ...[
          NoteBox(
            r.reason,
            title: 'بلاغ من ${_who(s, r.openedBy)} · ${timeLabel(r.at)}',
            tone: Tone.bad,
            icon: Icons.report_gmailerrorred_rounded,
          ),
          if (r.photos.isEmpty)
            Text('من غير صور.', style: style.bodyMedium?.muted)
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [for (final id in r.photos) ServerImage(id, size: 140, label: 'صورة البلاغ')],
            ),
        ],
        if (disputed && deal != null)
          ListGroup(title: 'القرار', [
            choice(
              'اعتبرها اتسلمت',
              'البايع ياخد ${deal.sellerGets.label} والناقل ${deal.carrierGets.label}',
              'deliver',
              Icons.task_alt_rounded,
              Tone.good,
            ),
            choice(
              'ترجع، والغلط على المشتري',
              'بعد الإرجاع المشتري يرجعله ${Money(deal.buyerTotal.piastres - deal.fee.piastres).label}',
              'return_buyer_fault',
              Icons.undo_rounded,
              Tone.held,
            ),
            choice(
              'ترجع، والغلط على البايع',
              'المشتري يرجعله ${deal.cardTotal.label} كامل، والبايع عليه ${deal.fee.label}',
              'return_seller_fault',
              Icons.assignment_return_outlined,
              Tone.held,
            ),
            choice(
              'رجّع الفلوس للمشتري وبس',
              'للبضاعة الضايعة: يرجعله ${deal.cardTotal.label}، والناقل والبايع مش هياخدوا حاجة',
              'refund',
              Icons.currency_exchange_rounded,
              Tone.bad,
            ),
          ]),
        if (s.reports.isNotEmpty || disputed) _Talk(s.id),
        SectionCard(
          title: 'الأطراف',
          icon: Icons.groups_outlined,
          children: [person('المشتري', s.buyer), person('البايع', s.seller), person('الناقل', s.carrier)],
        ),
        SectionCard(
          title: 'الشحنة',
          icon: Icons.inventory_2_outlined,
          children: [
            InfoRow('الوصف', s.description),
            InfoRow('من', s.pickup.address),
            InfoRow('إلى', s.dropoff.address),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final id in s.photos) ServerImage(id, size: 140),
                if (s.pickupPhoto case final id?) ServerImage(id, size: 140, label: 'صورة وقت الاستلام'),
              ],
            ),
            if (s.pickupPhoto != null)
              Text('آخر صورة هي اللي الناقل صوّرها وقت الاستلام.', style: style.bodySmall?.muted),
          ],
        ),
        SectionCard(
          title: 'الفلوس',
          icon: Icons.payments_outlined,
          children: [
            InfoRow('تمن البضاعة', s.goodsPrice.label),
            InfoRow('النقل على', s.feePayer.label),
            if (deal != null) ...[
              InfoRow('أجرة النقل', deal.fee.label),
              if (deal.serviceFee.piastres > 0) InfoRow('رسوم الخدمة', deal.serviceFee.label),
              const Divider(height: 1),
              InfoRow('المشتري', deal.cardTotal.label, strong: true),
              if (deal.paidFromWallet) const InfoRow('الدفع', 'من رصيد المحفظة'),
            ],
          ],
        ),
        SectionCard(
          title: 'اللي حصل',
          icon: Icons.history_rounded,
          children: [
            for (final (i, e) in s.events.indexed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Icon(
                      Icons.circle,
                      size: 10,
                      color: i == s.events.length - 1 ? Brand.navy : Brand.line,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${e.to.label}${e.note == null ? '' : ': ${e.note}'}',
                      style: style.bodyMedium,
                    ),
                  ),
                  Text(timeLabel(e.at), style: style.bodySmall?.muted),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// What the people on the shipment wrote to each other, for judging a report. Read only.
class _Talk extends StatelessWidget {
  const _Talk(this.id);

  final int id;

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    final style = Theme.of(context).textTheme;
    return Live<List<Message>>(
      load: () async => (await api.messages(id)).messages,
      every: const Duration(seconds: 20),
      builder: (context, messages, _) => SectionCard(
        title: 'الرسايل بين الأطراف',
        icon: Icons.chat_bubble_outline_rounded,
        children: [
          if (messages.isEmpty)
            Text('محدش كتب حاجة.', style: style.bodyMedium?.muted)
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final m in messages)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 10,
                        children: [
                          Avatar(m.name, size: 32),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: Brand.ground,
                                borderRadius: BorderRadius.circular(Brand.radiusSmall),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 2,
                                children: [
                                  Text('${m.name} · ${timeLabel(m.at)}', style: style.bodySmall?.muted.bold),
                                  Text(m.text, style: style.bodyMedium),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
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
            Text('المفروض يبقى عند شركة الدفع', style: Theme.of(context).textTheme.titleMedium?.bold),
            _Columns(
              min: 200,
              children: [
                _Stat('الإجمالي', money('atProvider'), Icons.account_balance_rounded, Tone.calm, dark: true),
                _Stat('محجوز لشحنات شغالة', money('held'), Icons.lock_clock_outlined, Tone.held),
                _Stat(
                  'أرصدة المستخدمين',
                  money('owedToUsers'),
                  Icons.account_balance_wallet_outlined,
                  Tone.calm,
                ),
                _Stat(
                  'دخل التطبيق (عمولات ورسوم خدمة)',
                  money('revenue'),
                  Icons.trending_up_rounded,
                  Tone.good,
                ),
              ],
            ),
            Text(
              'دخل التطبيق قبل رسوم شركة الدفع. قارن الإجمالي بكشفها.',
              style: Theme.of(context).textTheme.bodySmall?.muted,
            ),
            _checkCard(a['lastCheck'] as Json?),
            SectionCard(
              title: 'رصيد حساب السحب',
              icon: Icons.outbox_outlined,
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
              icon: Icons.sync_problem_outlined,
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
              icon: Icons.money_off_rounded,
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

/// Lays out [children] side by side, as many as fit at [min] wide each.
class _Columns extends StatelessWidget {
  const _Columns({required this.children, this.min = 280});

  final List<Widget> children;
  final double min;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final count = ((box.maxWidth + gap) / (min + gap)).floor().clamp(1, children.length);
      final width = (box.maxWidth - gap * (count - 1)) / count;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final c in children) SizedBox(width: width, child: c)],
      );
    },
  );
}

/// One number worth seeing at a glance.
class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.icon, this.tone, {this.dark = false});

  final String label;
  final String value;
  final IconData icon;
  final Tone tone;

  /// The main number: navy, so it stands out from the rest.
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    final ink = dark ? Colors.white : Brand.navy;
    return MergeSemantics(
      child: Container(
        height: 132,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: dark ? null : Colors.white,
          gradient: dark
              ? const LinearGradient(
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                  colors: [Brand.navy, Brand.navyDeep],
                )
              : null,
          borderRadius: BorderRadius.circular(Brand.radius),
          border: dark ? null : Border.all(color: Brand.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (dark)
              const Icon(Icons.account_balance_rounded, color: Colors.white70)
            else
              IconBadge(icon, tone: tone, size: 34),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: style.titleLarge?.copyWith(color: ink, fontWeight: FontWeight.w800),
                ),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style.bodySmall?.copyWith(color: dark ? Colors.white70 : Brand.muted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _checkCard(Json? check) {
  final problems = (check?['problems'] as List? ?? const []).cast<String>();
  return SectionCard(
    title: 'المطابقة اليومية مع شركة الدفع',
    icon: Icons.fact_check_outlined,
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

/// The settings page in parts, each with the names it holds. The suggested prices get their own table.
const _groups = [
  (
    'الفلوس',
    Icons.payments_outlined,
    ['commission_bps', 'cancel_fee_bps', 'service_fee_bps', 'service_fee_fixed'],
  ),
  ('المواعيد', Icons.schedule_rounded, ['pay_minutes', 'open_hours', 'delivery_hours']),
  (
    'حدود الناقلين',
    Icons.verified_user_outlined,
    ['new_carrier_goods_cap', 'trusted_carrier_goods_cap', 'trusted_after_trips'],
  ),
];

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
    final style = Theme.of(context).textTheme;
    Widget field(String key, {String? label}) {
      final (name, unit) = _settings[key]!;
      // Its own node, so the words around it don't join its label.
      return Semantics(
        container: true,
        child: TextField(
          controller: _fields[key],
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: label ?? name,
            suffixText: switch (unit) {
              _Unit.percent => '%',
              _Unit.pounds => 'جنيه',
              _Unit.minutes => 'دقيقة',
              _Unit.hours => 'ساعة',
              _Unit.count => 'رحلة',
              _Unit.onOff => null,
            },
          ),
        ),
      );
    }

    return PageBody(
      actions: [FilledButton(onPressed: busy ? null : _save, child: const Text('احفظ'))],
      children: [
        SectionCard(
          title: 'الطوارئ',
          icon: Icons.emergency_outlined,
          children: [
            for (final key in const ['payments_on', 'withdrawals_on'])
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_settings[key]!.$1, style: style.bodyLarge?.bold),
                subtitle: const Text('وقفه في الطوارئ. الفلوس الراجعة للمشتري مابتتوقفش.'),
                value: _fields[key]!.text == '1',
                onChanged: (on) => setState(() => _fields[key]!.text = on ? '1' : '0'),
              ),
          ],
        ),
        for (final (title, icon, keys) in _groups)
          SectionCard(
            title: title,
            icon: icon,
            children: [
              _Columns(children: [for (final key in keys) field(key)]),
            ],
          ),
        SectionCard(
          title: 'السعر المقترح للنقل',
          icon: Icons.local_offer_outlined,
          children: [
            Text(
              'سعر البداية، وبعدين مبلغ لكل كيلو على الطريق. التطبيق بيقترحه على صاحب الشحنة والناقل.',
              style: style.bodySmall?.muted,
            ),
            for (final v in VehicleKind.values)
              Row(
                spacing: 12,
                children: [
                  SizedBox(width: 110, child: Text(v.label, style: style.bodyLarge?.bold)),
                  Expanded(
                    child: Semantics(
                      label: _settings['price_start_${v.name}']!.$1,
                      child: field('price_start_${v.name}', label: 'سعر البداية'),
                    ),
                  ),
                  Expanded(
                    child: Semantics(
                      label: _settings['price_km_${v.name}']!.$1,
                      child: field('price_km_${v.name}', label: 'لكل كيلو'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
