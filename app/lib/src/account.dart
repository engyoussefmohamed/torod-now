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
    return PageBody(
      children: [
        SectionCard(
          children: [
            InfoRow('الاسم', me.name),
            InfoRow('الموبايل', '\u200E${me.phone}'),
            OutlinedButton(onPressed: busy ? null : _rename, child: const Text('غيّر الاسم')),
          ],
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.local_shipping_outlined),
                title: const Text('ضيف عربية تانية'),
                onTap: () =>
                    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AddVehiclePage())),
              ),
              ListTile(
                leading: const Icon(Icons.logout),
                title: const Text('تسجيل الخروج'),
                onTap: busy ? null : _logOut,
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: Brand.bad.$1),
                title: Text('حذف الحساب', style: TextStyle(color: Brand.bad.$1)),
                onTap: busy ? null : _delete,
              ),
            ],
          ),
        ),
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
            for (final n in notices)
              Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  title: Text(n.text),
                  subtitle: Text(
                    n.shipmentId == null ? timeLabel(n.at) : 'شحنة رقم ${n.shipmentId} · ${timeLabel(n.at)}',
                  ),
                  onTap: n.shipmentId == null ? null : () => openShipment(context, n.shipmentId!),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
