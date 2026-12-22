import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'pay.dart';

class WalletTab extends StatelessWidget {
  const WalletTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Live<Wallet>(
      load: context.api.wallet,
      builder: (context, wallet, refresh) {
        final text = Theme.of(context).textTheme;
        final owes = wallet.balance.piastres < 0;
        // Newest first, one heading per day.
        final days = <String, List<WalletLine>>{};
        for (final l in wallet.history) {
          days.putIfAbsent(_day(l.at), () => []).add(l);
        }
        return PageBody(
          onRefresh: refresh,
          actions: [
            if (owes) _PayDebt(wallet.balance, refresh),
            if (wallet.balance.piastres >= 1000)
              FilledButton.icon(
                onPressed: () async {
                  final done = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => _WithdrawSheet(wallet.balance),
                  );
                  if (done ?? false) await refresh();
                },
                icon: const Icon(Icons.north_east_rounded),
                label: const Text('اسحب رصيدي'),
              ),
          ],
          children: [
            _BalanceCard(wallet),
            if (owes)
              const NoteBox(
                'سدده أونلاين دلوقتي، أو هيتخصم من أول أرباح ليك.',
                tone: Tone.bad,
                icon: Icons.info_outline_rounded,
              ),
            if (wallet.transfers.isNotEmpty)
              ListGroup(title: 'تحويلات ليك', [
                for (final t in wallet.transfers)
                  ActionTile(
                    icon: t.isRefund ? Icons.replay_rounded : Icons.north_east_rounded,
                    tone: t.tone,
                    title: '${t.label} · ${t.amount.label}',
                    subtitle: timeLabel(t.at),
                    trailing: ToneChip(t.statusLabel, t.tone),
                  ),
              ]),
            if (wallet.history.isEmpty)
              const EmptyState(
                icon: Icons.account_balance_wallet_outlined,
                title: 'لسه مفيش حركات',
                text: 'أرباحك من البيع والنقل هتظهر هنا.',
              )
            else ...[
              Text('الحركات', style: text.titleLarge),
              for (final MapEntry(key: day, value: lines) in days.entries)
                ListGroup(title: day, [
                  for (final l in lines)
                    ActionTile(
                      icon: l.amount.piastres > 0 ? Icons.south_west_rounded : Icons.north_east_rounded,
                      tone: l.amount.piastres > 0 ? Tone.good : Tone.calm,
                      title: l.label,
                      subtitle: _clock(l.at),
                      trailing: Text(
                        l.amount.label,
                        style: text.titleMedium?.bold.copyWith(
                          color: l.amount.piastres > 0 ? Brand.good.$1 : Brand.navy,
                        ),
                      ),
                    ),
                ]),
            ],
          ],
        );
      },
    );
  }

  static String _day(DateTime t) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
    return switch (days) {
      0 => 'النهارده',
      1 => 'امبارح',
      _ => '${t.day}/${t.month}/${t.year}',
    };
  }

  static String _clock(DateTime t) {
    final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$hour:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'ص' : 'م'}';
  }
}

/// The balance, big, on a navy card; dark red when it is owed.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard(this.wallet);
  final Wallet wallet;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final owes = wallet.balance.piastres < 0;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: owes ? [Brand.bad.$1, const Color(0xFF5E0F0F)] : const [Brand.navy, Brand.navyDeep],
        ),
        borderRadius: BorderRadius.circular(Brand.radius + 8),
        boxShadow: Brand.lift,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  owes ? 'عليك' : 'رصيدك المتاح',
                  style: text.titleMedium?.copyWith(color: Colors.white70),
                ),
              ),
              const Icon(Icons.account_balance_wallet_rounded, color: Colors.white54),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              Money(wallet.balance.piastres.abs()).label,
              style: text.displaySmall?.bold.copyWith(color: Colors.white),
            ),
          ),
          if (wallet.held.piastres > 0) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(Brand.radiusSmall),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  const Icon(Icons.hourglass_top_rounded, color: Color(0xFFFFD580), size: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'محجوز ليك ${wallet.held.label}',
                          style: text.titleSmall?.bold.copyWith(color: Colors.white),
                        ),
                        Text(
                          'أرباح شحنات لسه شغالة. بتنزل في رصيدك أول ما الشحنة تتسلم.',
                          style: text.bodySmall?.copyWith(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PayDebt extends StatefulWidget {
  const _PayDebt(this.balance, this.refresh);
  final Money balance;
  final Future<void> Function() refresh;

  @override
  State<_PayDebt> createState() => _PayDebtState();
}

class _PayDebtState extends State<_PayDebt> with ActionRunner {
  Future<void> _pay() async {
    final api = context.api;
    await run(() async {
      final due = await api.payDebt();
      if (mounted) await payOnline(context, due);
    });
    await widget.refresh();
  }

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: busy ? null : _pay,
    child: Text('سدد ${Money(widget.balance.piastres.abs()).label} أونلاين'),
  );
}

String _newKey() {
  final random = Random.secure();
  final b = List.generate(16, (_) => random.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// First where the money goes, then a look at it all with the code sent by SMS.
class _WithdrawSheet extends StatefulWidget {
  const _WithdrawSheet(this.balance);
  final Money balance;

  @override
  State<_WithdrawSheet> createState() => _WithdrawSheetState();
}

class _WithdrawSheetState extends State<_WithdrawSheet> with ActionRunner {
  late final _amount = TextEditingController(text: widget.balance.typed);
  final _number = TextEditingController();
  final _holder = TextEditingController();
  final _code = TextEditingController();
  PayoutMethod _method = PayoutMethod.vodafone;
  String? _bank;

  bool _reviewing = false;
  bool _codeSent = false;
  String? _devCode;
  String? _problem;

  /// Kept while the same request is retried, so it can't be paid twice.
  String _key = _newKey();

  @override
  void dispose() {
    for (final field in [_amount, _number, _holder, _code]) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  void say(String message) => setState(() => _problem = message);

  String get _to => latinDigits(_number.text).replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

  String? _mistake() {
    final amount = Money.parse(_amount.text);
    final least = _method.isBank ? 11200 : 1000;
    if (amount == null || amount.piastres < least) return 'أقل سحب ${Money(least).label}.';
    if (amount.piastres > widget.balance.piastres) return 'المبلغ أكبر من رصيدك.';
    if (_method.isBank) {
      if (_bank == null) return 'اختار البنك.';
      if (!RegExp(r'^EG\d{27}$').hasMatch(_to)) {
        return 'الـ IBAN بيبدأ بـ EG وبعده 27 رقم. هتلاقيه في تطبيق البنك.';
      }
    } else if (!RegExp(r'^(\+?20|0)?1[0125]\d{8}$').hasMatch(_to)) {
      return 'اكتب رقم المحفظة صح، 11 رقم.';
    }
    if (_method.needsHolder && _holder.text.trim().length < 5) {
      return 'اكتب اسم صاحب الحساب زي ما هو في البنك.';
    }
    return null;
  }

  Future<void> _review() async {
    if (_mistake() case final mistake?) return say(mistake);
    setState(() => _problem = null);
    if (!_codeSent && !await _sendCode()) return;
    if (mounted) {
      setState(() {
        _key = _newKey();
        _reviewing = true;
      });
    }
  }

  Future<bool> _sendCode() => run(() async {
    final devCode = await context.api.withdrawCode();
    if (!mounted) return;
    setState(() {
      _codeSent = true;
      _devCode = devCode;
      _problem = null;
    });
  });

  Future<void> _withdraw() async {
    final code = latinDigits(_code.text.trim());
    if (code.length != 6) return say('الكود 6 أرقام.');
    setState(() => _problem = null);
    final api = context.api;
    final done = await run(
      () => api.withdraw(
        key: _key,
        amount: Money.parse(_amount.text)!,
        method: _method,
        number: _to,
        code: code,
        holder: _method.needsHolder ? _holder.text.trim() : null,
        bank: _method.isBank ? _bank : null,
      ),
    );
    if (done && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return SheetBody(
      key: ValueKey(_reviewing),
      title: _reviewing ? 'راجع وأكد السحب' : 'سحب الرصيد',
      children: _reviewing ? _reviewStep() : _detailsStep(),
    );
  }

  List<Widget> _detailsStep() => [
    TextField(
      controller: _amount,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Brand.navy),
      decoration: InputDecoration(
        labelText: 'المبلغ',
        suffixText: 'جنيه',
        helperText: 'رصيدك ${widget.balance.label}',
        prefixIcon: const Icon(Icons.payments_outlined),
      ),
    ),
    Text('تستلم على إيه؟', style: Theme.of(context).textTheme.titleMedium?.bold),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final m in PayoutMethod.values)
          ChoiceChip(
            avatar: Icon(
              m.isBank ? Icons.account_balance_outlined : Icons.phone_iphone_rounded,
              size: 18,
              color: _method == m ? Colors.white : Brand.navy,
            ),
            label: Text(m.label),
            selected: _method == m,
            onSelected: (_) => setState(() {
              if (m.isBank != _method.isBank) _number.clear();
              _method = m;
            }),
          ),
      ],
    ),
    if (_method.isBank)
      DropdownButtonFormField<String>(
        initialValue: _bank,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'البنك',
          prefixIcon: Icon(Icons.account_balance_outlined),
        ),
        items: [
          for (final MapEntry(:key, :value) in banks.entries)
            DropdownMenuItem(value: key, child: Text(value)),
        ],
        onChanged: (bank) => setState(() => _bank = bank),
      ),
    TextField(
      controller: _number,
      textDirection: TextDirection.ltr,
      keyboardType: _method.isBank ? TextInputType.text : TextInputType.phone,
      decoration: InputDecoration(
        labelText: _method.isBank ? 'رقم الحساب الدولي (IBAN)' : 'رقم المحفظة',
        prefixIcon: const Icon(Icons.numbers_rounded),
      ),
    ),
    if (_method.needsHolder)
      TextField(
        controller: _holder,
        decoration: const InputDecoration(
          labelText: 'اسم صاحب الحساب زي ما هو في البنك',
          prefixIcon: Icon(Icons.person_outline_rounded),
        ),
      ),
    if (_problem case final problem?) NoteBox(problem, tone: Tone.bad, icon: Icons.error_outline_rounded),
    const NoteBox('هنبعتلك كود في رسالة عشان نتأكد إن أنت اللي بتسحب.', icon: Icons.sms_outlined),
    FilledButton(onPressed: busy ? null : _review, child: const Text('التالي')),
  ];

  List<Widget> _reviewStep() => [
    Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Brand.calm.$2, borderRadius: BorderRadius.circular(Brand.radius + 4)),
      child: Column(
        spacing: 10,
        children: [
          InfoRow('المبلغ', Money.parse(_amount.text)!.label, strong: true),
          InfoRow('على', _method.isBank ? banks[_bank]! : _method.label),
          InfoRow('الرقم', '\u200E$_to\u200E'),
          if (_method.needsHolder) InfoRow('الاسم', _holder.text.trim()),
        ],
      ),
    ),
    const NoteBox(
      'رسوم التحويل عليك وبتحددها شركة الدفع، فممكن يوصلك أقل من المبلغ ده. '
      'راجع الرقم كويس، التحويل لرقم غلط صعب يرجع.',
      tone: Tone.held,
      icon: Icons.warning_amber_rounded,
    ),
    if (_devCode case final code?)
      NoteBox('الكود التجريبي: $code', tone: Tone.held, icon: Icons.science_outlined),
    CodeField(controller: _code, label: 'الكود اللي وصلك في رسالة', error: _problem),
    FilledButton(onPressed: busy ? null : _withdraw, child: const Text('أكد السحب')),
    Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() {
                  _reviewing = false;
                  _problem = null;
                }),
          child: const Text('عدّل البيانات'),
        ),
        TextButton(onPressed: busy ? null : _sendCode, child: const Text('ابعت كود جديد')),
      ],
    ),
  ];
}
