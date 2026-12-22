import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'carrier.dart';
import 'home.dart';
import 'login.dart';

class AccountTab extends StatefulWidget {
  const AccountTab({super.key});

  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> with ActionRunner {
  Future<void> _rename() async {
    final session = SessionScope.of(context);
    final name = await askText(context, title: 'غيّر اسمك', hint: 'الاسم', yes: 'احفظ');
    if (name != null) await run(() => session.rename(name.length > 80 ? name.substring(0, 80) : name));
  }

  Future<void> _logOut() async {
    final session = SessionScope.of(context);
    if (await confirm(
      context,
      title: 'تسجيل الخروج؟',
      text: 'هتحتاج كود جديد عشان تدخل تاني.',
      yes: 'خروج',
    )) {
      await run(session.logOut);
    }
  }

  Future<void> _delete() async {
    final session = SessionScope.of(context);
    final yes = await confirm(
      context,
      title: 'تحذف حسابك نهائيًا؟',
      text: 'هنمسح اسمك ورقمك وأوراقك. لازم تكون خلصت شحناتك وسحبت رصيدك.',
      yes: 'احذف حسابي',
    );
    if (yes) await run(session.deleteAccount);
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.watch(context).me;
    if (me == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return PageBody(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              spacing: 14,
              children: [
                Avatar(me.name, size: 60),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(me.name, style: text.titleLarge),
                      Text('\u200E${me.phone}', style: text.bodyLarge?.muted),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'غيّر الاسم',
                  style: IconButton.styleFrom(backgroundColor: Brand.calm.$2, foregroundColor: Brand.navy),
                  onPressed: busy ? null : _rename,
                  icon: const Icon(Icons.edit_outlined),
                ),
              ],
            ),
          ),
        ),
        ListGroup(title: 'النقل', [
          ActionTile(
            icon: Icons.local_shipping_outlined,
            title: 'ضيف عربية',
            subtitle: 'عربية أو موتوسيكل تنقل بيه',
            onTap: () =>
                Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AddVehiclePage())),
          ),
        ]),
        ListGroup(title: 'الحساب', [
          ActionTile(icon: Icons.logout_rounded, title: 'تسجيل الخروج', onTap: busy ? null : _logOut),
          ActionTile(
            icon: Icons.delete_outline_rounded,
            title: 'حذف الحساب',
            tone: Tone.bad,
            onTap: busy ? null : _delete,
          ),
        ]),
        const LegalLinks(),
      ],
    );
  }
}

class NoticesPage extends StatelessWidget {
  const NoticesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإشعارات')),
      body: Live<List<Notice>>(
        load: () async {
          final api = context.api;
          final notices = await api.notices();
          if (notices.isNotEmpty) await api.sawNotices(notices.first.id);
          return notices;
        },
        builder: (context, notices, refresh) => PageBody(
          onRefresh: refresh,
          children: [
            if (notices.isEmpty)
              const EmptyState(
                icon: Icons.notifications_none,
                title: 'مفيش إشعارات',
                text: 'أي جديد في شحناتك هيظهر هنا.',
              ),
            if (notices.isNotEmpty)
              ListGroup([
                for (final n in notices)
                  ActionTile(
                    icon: n.shipmentId == null
                        ? Icons.notifications_none_rounded
                        : Icons.inventory_2_outlined,
                    title: n.text,
                    subtitle: n.shipmentId == null
                        ? timeLabel(n.at)
                        : 'شحنة رقم ${n.shipmentId} · ${timeLabel(n.at)}',
                    onTap: n.shipmentId == null ? null : () => openShipment(context, n.shipmentId!),
                  ),
              ]),
          ],
        ),
      ),
    );
  }
}
