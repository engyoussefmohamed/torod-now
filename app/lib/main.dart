import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'src/home.dart';
import 'src/intro.dart';
import 'src/login.dart';

/// Release builds must pass the real server: --dart-define=API_URL=https://...
const _apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://localhost:3000/');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final base = Uri.parse(_apiUrl.endsWith('/') ? _apiUrl : '$_apiUrl/');
  if (kReleaseMode && base.scheme != 'https' && base.host != 'localhost') {
    throw StateError('API_URL must be https in a release build');
  }
  if (const bool.fromEnvironment('SEMANTICS')) SemanticsBinding.instance.ensureSemantics();
  runApp(TorodApp(Session(Api(base), const SecureTokenStore())..restore()));
}

class TorodApp extends StatelessWidget {
  const TorodApp(this.session, {super.key});

  final Session session;

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      session: session,
      child: MaterialApp(
        title: 'Torod Now',
        debugShowCheckedModeBanner: false,
        theme: torodTheme(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // A phone layout, kept phone-wide on big screens.
        builder: (context, child) => ColoredBox(
          color: Brand.line,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: MessageHost(child: child!),
            ),
          ),
        ),
        home: const _Gate(),
      ),
    );
  }
}

/// Login, then the name, then home.
class _Gate extends StatefulWidget {
  const _Gate();

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  bool _wasIn = false;

  /// Null until read from the phone.
  bool? _introSeen;

  @override
  void initState() {
    super.initState();
    Prefs.flag('intro_seen').then((seen) {
      if (mounted) setState(() => _introSeen = seen ?? false);
    });
  }

  void _introDone() {
    Prefs.setFlag('intro_seen', on: true);
    setState(() => _introSeen = true);
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.watch(context);
    final me = session.me;
    // Logged out while pages were open on top: close them.
    if (_wasIn && me == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      });
    }
    _wasIn = me != null;
    if (session.loading || _introSeen == null) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 500),
            builder: (_, t, child) => Opacity(
              opacity: t,
              child: Transform.scale(scale: 0.9 + 0.1 * t, child: child),
            ),
            child: const TorodLogo(height: 48),
          ),
        ),
      );
    }
    if (session.blocked) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              EmptyState(
                icon: Icons.block_outlined,
                title: 'الحساب موقوف',
                text: 'فلوسك وشحناتك محفوظة. لو شايف إن فيه غلط، كلم الدعم.',
                action: OutlinedButton(onPressed: session.restore, child: const Text('جرب تاني')),
              ),
              TextButton(onPressed: session.logOut, child: const Text('تسجيل الخروج')),
              const LegalLinks(),
            ],
          ),
        ),
      );
    }
    if (session.problem case final problem?) {
      return Scaffold(
        body: SafeArea(
          child: EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'مش قادرين نوصل للسيرفر',
            text: problem,
            action: OutlinedButton(onPressed: session.restore, child: const Text('جرب تاني')),
          ),
        ),
      );
    }
    if (me == null) return _introSeen! ? const LoginPage() : IntroPage(onDone: _introDone);
    return me.name.isEmpty ? const NamePage() : const HomePage();
  }
}
