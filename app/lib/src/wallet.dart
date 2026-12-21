import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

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
            Text(owes ? 'عليك' : 'رصيدك', style: text.titleMedium?.muted),
            Text(
              Money(wallet.balance.piastres.abs()).label,
              style: text.displaySmall?.bold.copyWith(color: owes ? Brand.bad.$1 : Brand.navy),
            ),
            if (owes) const NoteBox('المبلغ ده هيتخصم من أول أرباح ليك.', tone: Tone.bad),
            if (wallet.transfers.isNotEmpty)
              SectionCard(
                title: 'تحويلات ليك',
                children: [
                  for (final t in wallet.transfers)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${t.isRefund ? 'فلوس راجعة' : 'سحب'} · ${t.amount.label}\n${timeLabel(t.at)}',
                          ),
                        ),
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

String _newKey() {
  final random = Random.secure();
  final b = List.generate(16, (_) => random.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

class _WithdrawSheet extends StatefulWidget {
  const _WithdrawSheet(this.balance);
  final Money balance;

  @override
  State<_WithdrawSheet> createState() => _WithdrawSheetState();
}

class _WithdrawSheetState extends State<_WithdrawSheet> with ActionRunner {
  late final _amount = TextEditingController(text: '${widget.balance.piastres ~/ 100}');
  final _to = TextEditingController();
  String? _problem;

  /// Kept while the same request is retried, so it can't be paid twice.
  String _key = _newKey();

  @override
  void initState() {
    super.initState();
    for (final field in [_amount, _to]) {
      field.addListener(() => _key = _newKey());
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _to.dispose();
    super.dispose();
  }

  @override
  void say(String message) => setState(() => _problem = message);

  Future<void> _send() async {
    final amount = Money.parse(_amount.text);
    final to = latinDigits(_to.text.trim());
    if (amount == null || amount.piastres < 1000) return say('أقل سحب 10 جنيه.');
    if (amount.piastres > widget.balance.piastres) return say('المبلغ أكبر من رصيدك.');
    if (to.length < 8) return say('اكتب رقم المحفظة أو الحساب كامل.');
    setState(() => _problem = null);
    final api = context.api;
    if (await run(() => api.withdraw(key: _key, amount: amount, destination: to)) && mounted) {
      Navigator.pop(context, true);
    }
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
          Text('سحب الرصيد', style: Theme.of(context).textTheme.titleLarge?.bold),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'المبلغ', suffixText: 'جنيه'),
          ),
          TextField(
            controller: _to,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'رقم المحفظة أو الحساب البنكي (IBAN)'),
          ),
          if (_problem case final problem?) NoteBox(problem, tone: Tone.bad),
          const Text('راجع الرقم كويس، التحويل لرقم غلط صعب يرجع.'),
          FilledButton(onPressed: busy ? null : _send, child: const Text('اسحب')),
        ],
      ),
    );
  }
}
