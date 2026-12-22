import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'src/pages.dart';

const _apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://localhost:3000/');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final base = Uri.parse(_apiUrl.endsWith('/') ? _apiUrl : '$_apiUrl/');
  if (kReleaseMode && base.scheme != 'https' && base.host != 'localhost') {
    throw StateError('API_URL must be https in a release build');
  }
  if (const bool.fromEnvironment('SEMANTICS')) SemanticsBinding.instance.ensureSemantics();
  runApp(AdminApp(Session(Api(base), const SecureTokenStore())..restore()));
}

class AdminApp extends StatelessWidget {
  const AdminApp(this.session, {super.key});

  final Session session;

  @override
  Widget build(BuildContext context) => SessionScope(
    session: session,
    child: MaterialApp(
      title: 'إدارة Torod Now',
      debugShowCheckedModeBanner: false,
      theme: torodTheme(),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MessageHost(child: child!),
      home: const _Gate(),
    ),
  );
}

class _Gate extends StatefulWidget {
  const _Gate();

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  bool _wasIn = false;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.watch(context);
    final me = session.me;
    if (_wasIn && me == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      });
    }
    _wasIn = me != null;
    if (session.loading) return const Scaffold(body: Center(child: TorodMark(size: 72)));
    if (me != null && me.isStaff) return _Shell(me);
    // A normal account gets nothing here; the server refuses it as well.
    if (me != null || session.blocked || session.problem != null) {
      return Scaffold(
        body: EmptyState(
          icon: Icons.lock_outline,
          title: session.blocked
              ? 'الحساب موقوف'
              : me == null
              ? 'مش قادرين نوصل للسيرفر'
              : 'الحساب ده مش من فريق الإدارة',
          text: session.blocked ? 'كلم أدمن يرجّعه.' : session.problem ?? 'ادخل برقم حد من الفريق.',
          action: TextButton(
            onPressed: me == null ? session.restore : session.logOut,
            child: Text(me == null ? 'جرب تاني' : 'خروج'),
          ),
        ),
      );
    }
    return const _Login();
  }
}

class _Login extends StatefulWidget {
  const _Login();

  @override
  State<_Login> createState() => _LoginState();
}

class _LoginState extends State<_Login> with ActionRunner {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _sent = false;
  String? _devCode;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _go() => run(() async {
    final session = SessionScope.of(context);
    if (_sent) return session.logIn(_phone.text, latinDigits(_code.text.trim()));
    final devCode = await session.api.startLogin(_phone.text);
    if (!mounted) return;
    setState(() {
      _sent = true;
      _devCode = devCode;
    });
  });

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Scaffold(
      body: Stack(
        children: [
          // A navy band behind the top of the card.
          Container(
            height: 260,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [Brand.navy, Brand.navyDeep],
              ),
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: SizedBox(
                width: 420,
                child: Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Brand.radiusLarge)),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Brand.radiusLarge),
                      boxShadow: Brand.lift,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
                      // Each part its own node, or the field's label takes in every word on the card.
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: [
                          for (final part in <Widget>[
                            const Center(child: TorodLogo(height: 40)),
                            Column(
                              spacing: 4,
                              children: [
                                Text('لوحة الإدارة', textAlign: TextAlign.center, style: style.headlineSmall),
                                Text(
                                  'للفريق بس: التوثيق والبلاغات والفلوس.',
                                  textAlign: TextAlign.center,
                                  style: style.bodyMedium?.muted,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            // One field at a time: changing a focused field in place upsets the web engine.
                            if (!_sent)
                              TextField(
                                key: const ValueKey('phone'),
                                controller: _phone,
                                textDirection: TextDirection.ltr,
                                keyboardType: TextInputType.phone,
                                onSubmitted: (_) => _go(),
                                decoration: const InputDecoration(
                                  labelText: 'رقم الموبايل',
                                  prefixIcon: Icon(Icons.phone_iphone_rounded),
                                ),
                              )
                            else ...[
                              Text(
                                'بعتنا كود على \u200E${_phone.text}',
                                textAlign: TextAlign.center,
                                style: style.bodyMedium?.muted,
                              ),
                              TextField(
                                key: const ValueKey('code'),
                                controller: _code,
                                textDirection: TextDirection.ltr,
                                textAlign: TextAlign.center,
                                keyboardType: TextInputType.number,
                                inputFormatters: [LengthLimitingTextInputFormatter(6)],
                                onSubmitted: (_) => _go(),
                                style: const TextStyle(
                                  fontSize: 22,
                                  letterSpacing: 8,
                                  fontWeight: FontWeight.w700,
                                ),
                                decoration: const InputDecoration(
                                  labelText: 'كود الدخول',
                                  prefixIcon: Icon(Icons.lock_outline_rounded),
                                ),
                              ),
                            ],
                            if (_devCode != null) NoteBox('الكود التجريبي: $_devCode', tone: Tone.held),
                            FilledButton(
                              onPressed: busy ? null : _go,
                              child: Text(_sent ? 'دخول' : 'ابعت الكود'),
                            ),
                            if (_sent)
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        _sent = false;
                                        _devCode = null;
                                        _code.clear();
                                      }),
                                child: const Text('غيّر الرقم'),
                              ),
                          ])
                            Semantics(container: true, child: part),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell(this.me);
  final Me me;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _at = 0;

  /// How many carriers and reports wait for someone, shown next to their sections.
  int _waitingCarriers = 0;
  int _openReports = 0;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _count());
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _count());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _count() async {
    final api = context.api;
    try {
      final carriers = (await api.send('GET', '/admin/carriers') as List).cast<Json>();
      final reports = (await api.send('GET', '/admin/disputes') as List).cast<Json>();
      if (!mounted) return;
      setState(() {
        _waitingCarriers = carriers.where((c) => c['status'] == 'pending').length;
        _openReports = reports.where((r) => r['status'] == 'open').length;
      });
    } on Exception {
      // Only a number beside a section: the page itself says what went wrong.
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = <_Section>[
      (
        'التوثيق',
        'ناقلين مستنيين حد يراجع أوراقهم',
        Icons.badge_outlined,
        const CarriersPage(),
        _waitingCarriers,
      ),
      ('البلاغات', 'شحنات فيها مشكلة ومحتاجة قرار', Icons.gavel_outlined, const DisputesPage(), _openReports),
      (
        'الشحنات',
        'كل الشحنات، بالرقم أو الوصف أو الموبايل',
        Icons.inventory_2_outlined,
        const ShipmentsPage(),
        0,
      ),
      if (widget.me.isAdmin) ...[
        ('المستخدمين', 'الحسابات والصلاحيات والإيقاف', Icons.group_outlined, UsersPage(widget.me), 0),
        (
          'الحسابات',
          'الفلوس اللي عندنا واللي علينا',
          Icons.account_balance_outlined,
          const AccountsPage(),
          0,
        ),
        ('الإعدادات', 'العمولات والمواعيد والأسعار المقترحة', Icons.tune, const SettingsPage(), 0),
      ],
    ];
    final (title, about, _, page, _) = sections[_at];
    final style = Theme.of(context).textTheme;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 1000;
          return Row(
            children: [
              _SideBar(
                me: widget.me,
                sections: sections,
                at: _at,
                wide: wide,
                onPick: (i) {
                  setState(() => _at = i);
                  _count();
                },
              ),
              Expanded(
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(28, 20, 28, 16),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(bottom: BorderSide(color: Brand.line)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(title, style: style.headlineSmall),
                          Text(about, style: style.bodyMedium?.muted),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 960),
                          child: KeyedSubtree(key: ValueKey(_at), child: page),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Name, what it is for, icon, page, and how many things wait in it.
typedef _Section = (String, String, IconData, Widget, int);

class _SideBar extends StatelessWidget {
  const _SideBar({
    required this.me,
    required this.sections,
    required this.at,
    required this.wide,
    required this.onPick,
  });

  final Me me;
  final List<_Section> sections;
  final int at;
  final bool wide;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Container(
      width: wide ? 248 : 92,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: BorderDirectional(end: BorderSide(color: Brand.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
            child: wide
                ? const Align(alignment: AlignmentDirectional.centerStart, child: TorodLogo())
                : const TorodMark(size: 36),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final (i, (label, _, icon, _, waiting)) in sections.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _Item(
                      label: label,
                      icon: icon,
                      waiting: waiting,
                      chosen: i == at,
                      wide: wide,
                      onTap: () => onPick(i),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: wide
                ? Row(
                    spacing: 10,
                    children: [
                      Avatar(me.name, size: 40),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              me.name.isEmpty ? 'من غير اسم' : me.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style.bodyMedium?.bold,
                            ),
                            Text(me.isAdmin ? 'أدمن' : 'موظف', style: style.bodySmall?.muted),
                          ],
                        ),
                      ),
                      TextButton(onPressed: SessionScope.of(context).logOut, child: const Text('خروج')),
                    ],
                  )
                : TextButton(onPressed: SessionScope.of(context).logOut, child: const Text('خروج')),
          ),
        ],
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    required this.label,
    required this.icon,
    required this.waiting,
    required this.chosen,
    required this.wide,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final int waiting;
  final bool chosen;
  final bool wide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = chosen ? Colors.white : Brand.navy;
    final count = waiting == 0
        ? null
        : Container(
            constraints: const BoxConstraints(minWidth: 22),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: chosen ? Colors.white : Brand.red,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Text(
              '$waiting',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: chosen ? Brand.navy : Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          );
    return Semantics(
      button: true,
      selected: chosen,
      child: Material(
        color: chosen ? Brand.navy : Colors.transparent,
        borderRadius: BorderRadius.circular(Brand.radiusSmall),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: chosen ? Colors.white10 : const Color(0x0F14284B),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: wide ? 14 : 6, vertical: wide ? 12 : 10),
            child: wide
                ? Row(
                    spacing: 12,
                    children: [
                      Icon(icon, color: ink, size: 22),
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(color: ink, fontWeight: FontWeight.w600, fontSize: 15),
                        ),
                      ),
                      ?count,
                    ],
                  )
                : Column(
                    spacing: 4,
                    children: [
                      Badge(
                        isLabelVisible: waiting > 0,
                        label: Text('$waiting'),
                        backgroundColor: Brand.red,
                        child: Icon(icon, color: ink, size: 22),
                      ),
                      Text(
                        label,
                        style: TextStyle(color: ink, fontWeight: FontWeight.w600, fontSize: 12),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
