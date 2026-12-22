import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart' as device;

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> with ActionRunner {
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

  Future<void> _send() async {
    await run(() async {
      final devCode = await context.api.startLogin(_phone.text);
      if (!mounted) return;
      setState(() {
        _sent = true;
        _devCode = devCode;
        _code.clear();
      });
    });
  }

  Future<void> _verify() =>
      run(() => SessionScope.of(context).logIn(_phone.text, latinDigits(_code.text.trim())));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.white,
      body: PageBody(
        actions: [
          FilledButton(
            onPressed: busy ? null : (_sent ? _verify : _send),
            child: Text(_sent ? 'دخول' : 'ابعت الكود'),
          ),
          if (_sent)
            TextButton(
              onPressed: busy ? null : () => setState(() => _sent = false),
              child: const Text('غيّر الرقم أو اطلب كود جديد'),
            ),
        ],
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Brand.calm.$2, Colors.white],
              ),
              borderRadius: BorderRadius.circular(Brand.radiusLarge + 4),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                const TorodLogo(height: 44),
                Text('ابعت أي حاجة، وفلوسك في أمان لحد ما توصل.', style: text.headlineMedium),
                const Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ToneChip('فلوسك محجوزة', Tone.held, icon: Icons.lock_outline_rounded),
                    ToneChip('ناقلين موثقين', Tone.good, icon: Icons.verified_outlined),
                    ToneChip('تتبع على الخريطة', Tone.calm, icon: Icons.near_me_outlined),
                  ],
                ),
              ],
            ),
          ),
          Text(
            _sent ? 'بعتنا كود من 6 أرقام على ${_phone.text}.' : 'اكتب رقم موبايلك عشان نبدأ.',
            style: text.titleMedium,
          ),
          if (!_sent)
            TextField(
              key: const ValueKey('phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              autofillHints: const [AutofillHints.telephoneNumber],
              onSubmitted: (_) => _send(),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, letterSpacing: 1),
              decoration: const InputDecoration(
                labelText: 'رقم الموبايل',
                hintText: '01012345678',
                prefixIcon: Icon(Icons.phone_iphone_rounded),
              ),
            )
          else
            CodeField(
              key: const ValueKey('code'),
              controller: _code,
              label: 'كود الدخول',
              onSubmitted: (_) => _verify(),
            ),
          if (_sent && _devCode != null)
            NoteBox('الكود التجريبي: $_devCode', tone: Tone.held, icon: Icons.science_outlined),
          const LegalLinks(),
        ],
      ),
    );
  }
}

class LegalLinks extends StatefulWidget {
  const LegalLinks({super.key});

  @override
  State<LegalLinks> createState() => _LegalLinksState();
}

class _LegalLinksState extends State<LegalLinks> with ActionRunner {
  String? _support;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final number = await context.api.support();
        if (mounted) setState(() => _support = number);
      } on ApiException {
        // The other links still work.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    void open(String path) => run(() => device.open(context.api.url(path)));
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_support case final number?)
          TextButton.icon(
            onPressed: () => run(() => device.open(Uri.https('wa.me', '/$number'))),
            icon: const Icon(Icons.support_agent_outlined),
            label: const Text('تواصل مع الدعم'),
          ),
        TextButton(onPressed: () => open('/terms'), child: const Text('شروط الاستخدام')),
        TextButton(onPressed: () => open('/privacy'), child: const Text('سياسة الخصوصية')),
      ],
    );
  }
}

/// Shown once, right after the first login.
class NamePage extends StatefulWidget {
  const NamePage({super.key});

  @override
  State<NamePage> createState() => _NamePageState();
}

class _NamePageState extends State<NamePage> with ActionRunner {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.length < 2) return say('اكتب اسمك.');
    run(() => SessionScope.of(context).rename(name));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('أهلا بيك')),
      body: PageBody(
        actions: [FilledButton(onPressed: busy ? null : _save, child: const Text('يلا نبدأ'))],
        children: [
          const Center(child: IconBadge(Icons.waving_hand_outlined, size: 72, round: true)),
          Text('اسمك إيه؟', style: Theme.of(context).textTheme.headlineSmall),
          Text(
            'هيظهر للناس اللي بتتعامل معاهم في الشحنة.',
            style: Theme.of(context).textTheme.bodyLarge?.muted,
          ),
          TextField(
            controller: _name,
            maxLength: 80,
            onSubmitted: (_) => _save(),
            autofillHints: const [AutofillHints.name],
            decoration: const InputDecoration(
              labelText: 'الاسم',
              prefixIcon: Icon(Icons.person_outline_rounded),
              counterText: '',
            ),
          ),
        ],
      ),
    );
  }
}
