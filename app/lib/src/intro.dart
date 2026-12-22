import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

/// Three short pages before the first login: what the app does, and why the money is safe.
class IntroPage extends StatefulWidget {
  const IntroPage({required this.onDone, super.key});

  final VoidCallback onDone;

  @override
  State<IntroPage> createState() => _IntroPageState();
}

class _IntroPageState extends State<IntroPage> {
  static const _pages = [
    (
      icon: Icons.local_shipping_rounded,
      side: Icons.chair_rounded,
      tone: Tone.calm,
      title: 'ابعت أي حاجة لأي مكان',
      text: 'طرد، عفش، أو بضاعة. حدد المكانين واكتب السعر اللي يناسبك، والناقلين القريبين يبعتولك عروض.',
    ),
    (
      icon: Icons.verified_user_rounded,
      side: Icons.lock_rounded,
      tone: Tone.held,
      title: 'فلوسك محجوزة لحد ما تستلم',
      text: 'المشتري بيدفع مقدم، والفلوس بتفضل معانا. ماحدش بياخدها غير لما تعاين البضاعة وتدي الكود.',
    ),
    (
      icon: Icons.payments_rounded,
      side: Icons.near_me_rounded,
      tone: Tone.good,
      title: 'وكمان اكسب من عربيتك',
      text: 'وثّق حسابك وعربيتك، وابعت سعرك على الشحنات اللي حواليك. أجرتك بتتحجز قبل ما تتحرك.',
    ),
  ];

  final _pager = PageController();
  int _at = 0;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _next() {
    if (_at == _pages.length - 1) return widget.onDone();
    _pager.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final last = _at == _pages.length - 1;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 0),
              child: Row(
                children: [
                  const TorodLogo(height: 28),
                  const Spacer(),
                  if (!last) TextButton(onPressed: widget.onDone, child: const Text('تخطي')),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pager,
                onPageChanged: (i) => setState(() => _at = i),
                children: [
                  for (final p in _pages)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 16,
                        children: [
                          _Picture(icon: p.icon, side: p.side, tone: p.tone),
                          const SizedBox(height: 16),
                          Text(p.title, textAlign: TextAlign.center, style: text.headlineMedium),
                          Text(p.text, textAlign: TextAlign.center, style: text.bodyLarge?.muted),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Semantics(
              label: 'صفحة ${_at + 1} من ${_pages.length}',
              excludeSemantics: true,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 6,
                children: [
                  for (var i = 0; i < _pages.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      width: i == _at ? 24 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _at ? Brand.navy : Brand.line,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(onPressed: _next, child: Text(last ? 'ابدأ' : 'التالي')),
            ),
          ],
        ),
      ),
    );
  }
}

/// A big round picture with a smaller badge leaning on it.
class _Picture extends StatelessWidget {
  const _Picture({required this.icon, required this.side, required this.tone});

  final IconData icon;
  final IconData side;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final (ink, ground) = toneColors(tone);
    return ExcludeSemantics(
      child: SizedBox(
        width: 220,
        height: 220,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(color: ground, shape: BoxShape.circle),
            ),
            Container(
              width: 140,
              height: 140,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Brand.navy, Brand.navyDeep],
                ),
                boxShadow: Brand.lift,
              ),
              child: Icon(icon, color: Colors.white, size: 64),
            ),
            PositionedDirectional(
              top: 22,
              end: 18,
              child: Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: Brand.lift),
                child: Icon(side, color: ink, size: 28),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
