import 'dart:math';

import 'package:flutter/services.dart';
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
        return PageBody(
          onRefresh: refresh,
          actions: [
            if (owes) _PayDebt(wallet.balance, refresh),
            if (wallet.balance.piastres >= 1000)
              FilledButton(
                onPressed: () async {
                  final done = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => _WithdrawSheet(wallet.balance),
                  );
                  if (done ?? false) await refresh();
                },
                child: const Text('اسحب رصيدي'),
              ),
          ],
          children: [
            Text(owes ? 'عليك' : 'رصيدك المتاح', style: text.titleMedium?.muted),
            Text(
              Money(wallet.balance.piastres.abs()).label,
              style: text.displaySmall?.bold.copyWith(color: owes ? Brand.bad.$1 : Brand.navy),
            ),
            if (owes) const NoteBox('سدده أونلاين دلوقتي، أو هيتخصم من أول أرباح ليك.', tone: Tone.bad),
            if (wallet.held.piastres > 0)
              NoteBox(
                'أرباح شحنات لسه شغالة. بتنزل في رصيدك أول ما الشحنة تتسلم.',
                title: 'محجوز ليك ${wallet.held.label}',
                tone: Tone.held,
              ),
            if (wallet.transfers.isNotEmpty)
              SectionCard(
                title: 'تحويلات ليك',
                children: [
                  for (final t in wallet.transfers)
                    Row(
                      children: [
                        Expanded(child: Text('${t.label} · ${t.amount.label}\n${timeLabel(t.at)}')),
                        ToneChip(t.statusLabel, t.tone),
                      ],
                    ),
                ],
              ),
            if (wallet.history.isEmpty)
              const EmptyState(
                icon: Icons.account_balance_wallet_outlined,
                title: 'لسه مفيش حركات',
                text: 'أرباحك من البيع والنقل هتظهر هنا.',
              )
            else
              SectionCard(
                title: 'الحركات',
                children: [
                  for (final l in wallet.history)
                    Row(
                      children: [
                        Expanded(child: Text('${l.label}\n${timeLabel(l.at)}')),
                        Text(
                          l.amount.label,
                          style: text.titleMedium?.bold.copyWith(
                            color: l.amount.piastres > 0 ? Brand.good.$1 : Brand.navy,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
          ],
        );
      },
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
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 24, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        key: ValueKey(_reviewing),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            _reviewing ? 'راجع وأكد السحب' : 'سحب الرصيد',
            style: Theme.of(context).textTheme.titleLarge?.bold,
          ),
          ..._reviewing ? _reviewStep() : _detailsStep(),
        ],
      ),
    );
  }

  List<Widget> _detailsStep() => [
    TextField(
      controller: _amount,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: const InputDecoration(labelText: 'المبلغ', suffixText: 'جنيه'),
    ),
    const Text('تستلم على إيه؟'),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final m in PayoutMethod.values)
          ChoiceChip(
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
        decoration: const InputDecoration(labelText: 'البنك'),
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
      decoration: InputDecoration(labelText: _method.isBank ? 'رقم الحساب الدولي (IBAN)' : 'رقم المحفظة'),
    ),
    if (_method.needsHolder)
      TextField(
        controller: _holder,
        decoration: const InputDecoration(labelText: 'اسم صاحب الحساب زي ما هو في البنك'),
      ),
    if (_problem case final problem?) NoteBox(problem, tone: Tone.bad),
    const Text('هنبعتلك كود في رسالة عشان نتأكد إن أنت اللي بتسحب.'),
    FilledButton(onPressed: busy ? null : _review, child: const Text('التالي')),
  ];

  List<Widget> _reviewStep() => [
    InfoRow('المبلغ', Money.parse(_amount.text)!.label, strong: true),
    InfoRow('على', _method.isBank ? banks[_bank]! : _method.label),
    InfoRow('الرقم', '\u200E$_to\u200E'),
    if (_method.needsHolder) InfoRow('الاسم', _holder.text.trim()),
    const NoteBox(
      'رسوم التحويل عليك وبتحددها شركة الدفع، فممكن يوصلك أقل من المبلغ ده. '
      'راجع الرقم كويس، التحويل لرقم غلط صعب يرجع.',
      tone: Tone.held,
    ),
    if (_devCode case final code?)
      NoteBox('الكود التجريبي: $code', tone: Tone.held, icon: Icons.science_outlined),
    TextField(
      controller: _code,
      keyboardType: TextInputType.number,
      textDirection: TextDirection.ltr,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [LengthLimitingTextInputFormatter(6)],
      decoration: InputDecoration(
        labelText: 'الكود اللي وصلك في رسالة',
        errorText: _problem,
        errorMaxLines: 3,
      ),
    ),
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
