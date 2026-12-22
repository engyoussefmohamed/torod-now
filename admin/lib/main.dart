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
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: SectionCard(
            children: [
              const Center(child: TorodLogo(height: 40)),
              const Text('لوحة الإدارة', textAlign: TextAlign.center),
              // One field at a time: changing a focused field in place upsets the web engine.
              if (!_sent)
                TextField(
                  key: const ValueKey('phone'),
                  controller: _phone,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.phone,
                  onSubmitted: (_) => _go(),
                  decoration: const InputDecoration(labelText: 'رقم الموبايل'),
                )
              else ...[
                Text('بعتنا كود على ${_phone.text}', textAlign: TextAlign.center),
                TextField(
                  key: const ValueKey('code'),
                  controller: _code,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.number,
                  inputFormatters: [LengthLimitingTextInputFormatter(6)],
                  onSubmitted: (_) => _go(),
                  decoration: const InputDecoration(labelText: 'كود الدخول'),
                ),
              ],
              if (_devCode != null) NoteBox('الكود التجريبي: $_devCode', tone: Tone.held),
              FilledButton(onPressed: busy ? null : _go, child: Text(_sent ? 'دخول' : 'ابعت الكود')),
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
            ],
          ),
        ),
      ),
    ),
  );
}

class _Shell extends StatefulWidget {
  const _Shell(this.me);
  final Me me;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _at = 0;

  @override
  Widget build(BuildContext context) {
    final sections = [
      ('التوثيق', Icons.badge_outlined, const CarriersPage()),
      ('البلاغات', Icons.gavel_outlined, const DisputesPage()),
      ('الشحنات', Icons.inventory_2_outlined, const ShipmentsPage()),
      if (widget.me.isAdmin) ...[
        ('المستخدمين', Icons.group_outlined, UsersPage(widget.me)),
        ('الحسابات', Icons.account_balance_outlined, const AccountsPage()),
        ('الإعدادات', Icons.tune, const SettingsPage()),
      ],
    ];
    return Scaffold(
      appBar: AppBar(
        title: const TorodLogo(),
        actions: [TextButton(onPressed: SessionScope.of(context).logOut, child: const Text('خروج'))],
      ),
      body: Row(
        children: [
          NavigationRail(
            backgroundColor: Colors.white,
            labelType: NavigationRailLabelType.all,
            selectedIndex: _at,
            onDestinationSelected: (i) => setState(() => _at = i),
            destinations: [
              for (final (label, icon, _) in sections)
                NavigationRailDestination(icon: Icon(icon), label: Text(label)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: sections[_at].$3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
