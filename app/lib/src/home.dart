import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'account.dart';
import 'carrier.dart';
import 'device.dart' as device;
import 'icons.dart';
import 'map.dart';
import 'new_shipment.dart';
import 'shipment_page.dart';
import 'tracking.dart';
import 'wallet.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  // As long as someone is logged in, whatever page is open.
  late final _tracker = Tracker(context.api);

  @override
  void initState() {
    super.initState();
    _tracker.check();
  }

  @override
  void dispose() {
    _tracker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const pages = [ShipTab(), CarryTab(), WalletTab(), AccountTab()];
    return Scaffold(
      appBar: AppBar(title: const TorodLogo(height: 30), actions: const [_Bell(), SizedBox(width: 8)]),
      // Only the open tab exists, so the others don't keep asking the server.
      body: pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2_rounded),
            label: 'أشحن',
          ),
          NavigationDestination(
            icon: Icon(Icons.local_shipping_outlined),
            selectedIcon: Icon(Icons.local_shipping_rounded),
            label: 'أنقل',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: 'محفظتي',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: 'حسابي',
          ),
        ],
      ),
    );
  }
}

/// Says how many notices are new.
class _Bell extends StatefulWidget {
  const _Bell();

  @override
  State<_Bell> createState() => _BellState();
}

class _BellState extends State<_Bell> {
  Timer? _timer;
  int _new = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) _count();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _count());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _count() async {
    if (!mounted) return;
    try {
      final count = await context.api.unreadNotices();
      if (mounted) setState(() => _new = count);
    } on ApiException {
      // Asked again in a moment.
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _new == 0 ? 'الإشعارات' : 'الإشعارات، $_new جديد',
    style: IconButton.styleFrom(backgroundColor: Brand.ground, foregroundColor: Brand.navy),
    icon: Badge(
      isLabelVisible: _new > 0,
      label: Text(_new > 99 ? '99+' : '$_new'),
      backgroundColor: Brand.red,
      child: const Icon(Icons.notifications_none_rounded),
    ),
    onPressed: () async {
      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const NoticesPage()));
      await _count();
    },
  );
}

Future<void> openShipment(BuildContext context, int id) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ShipmentPage(id)));

/// Sending and receiving: the map on top, the choices in a sheet below.
class ShipTab extends StatefulWidget {
  const ShipTab({super.key});

  @override
  State<ShipTab> createState() => _ShipTabState();
}

class _ShipTabState extends State<ShipTab> with ActionRunner {
  LatLng? _me;

  @override
  void initState() {
    super.initState();
    // Only if already allowed: asking the moment the app opens puts people off.
    device.knownLocation().then((me) {
      if (me != null && mounted && _me == null) setState(() => _me = me);
    });
  }

  Future<void> _findMe() async {
    LatLng? found;
    if (await run(() async => found = await device.currentLocation()) && mounted) setState(() => _me = found);
  }

  @override
  Widget build(BuildContext context) {
    return MapAndSheet(
      map: TorodMap(me: _me),
      onFindMe: busy ? null : _findMe,
      sheet: _Choices.new,
    );
  }
}

class _Choices extends StatelessWidget {
  const _Choices(this.scroll);

  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    return Live<List<ShipmentSummary>>(
      load: context.api.shipments,
      builder: (context, all, refresh) {
        final mine = all.where((s) => !s.myRoles.contains(Role.carrier)).toList();
        final active = mine.where((s) => !s.status.isFinished).toList();
        final done = mine.where((s) => s.status.isFinished).toList();
        Future<void> start(ShipmentKind kind) async {
          final id = await Navigator.push(
            context,
            MaterialPageRoute<int>(builder: (_) => NewShipmentPage(kind)),
          );
          if (id != null && context.mounted) await openShipment(context, id);
          await refresh();
        }

        final text = Theme.of(context).textTheme;
        return ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            const SheetHandle(),
            // What is going on now comes first, like a ride in progress.
            for (final s in active)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ShipmentCard(s, live: true, onTap: () => openShipment(context, s.id)),
              ),
            _WhereTo(onTap: () => start(ShipmentKind.send)),
            const SizedBox(height: 20),
            Text('عايز تعمل إيه؟', style: text.titleLarge),
            const SizedBox(height: 12),
            Row(
              spacing: 10,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _Choice(
                    icon: Icons.outbox_rounded,
                    title: 'أرسل طرد',
                    text: 'أنا البايع',
                    onTap: () => start(ShipmentKind.send),
                  ),
                ),
                Expanded(
                  child: _Choice(
                    icon: Icons.move_to_inbox_rounded,
                    title: 'أستلم طرد',
                    text: 'أنا المشتري',
                    onTap: () => start(ShipmentKind.receive),
                  ),
                ),
                Expanded(
                  child: _Choice(
                    icon: Icons.chair_rounded,
                    title: 'أنقل حاجتي',
                    text: 'من غير بيع',
                    onTap: () => start(ShipmentKind.own),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const NoteBox(
              'الفلوس بتتحجز لحد ما المشتري يعاين ويستلم.',
              tone: Tone.held,
              icon: Icons.verified_user_outlined,
            ),
            if (done.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('خلصت', style: text.titleMedium?.bold),
              for (final s in done)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: ShipmentCard(s, onTap: () => openShipment(context, s.id)),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// One kind of shipment, like the ride types in a taxi app.
class _Choice extends StatelessWidget {
  const _Choice({required this.icon, required this.title, required this.text, required this.onTap});

  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          color: Brand.ground,
          borderRadius: BorderRadius.circular(Brand.radius + 2),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 16, 8, 14),
              child: Column(
                spacing: 6,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Brand.navy, Brand.navyDeep],
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(icon, color: Colors.white, size: 28),
                  ),
                  const SizedBox(height: 2),
                  Text(title, textAlign: TextAlign.center, style: style.titleSmall?.bold),
                  Text(text, textAlign: TextAlign.center, style: style.bodySmall?.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The "where to?" bar of taxi apps. Starts the most common kind: sending.
class _WhereTo extends StatelessWidget {
  const _WhereTo({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          color: Brand.ground,
          borderRadius: BorderRadius.circular(Brand.radius + 2),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
              child: Row(
                spacing: 12,
                children: [
                  const Icon(Icons.search_rounded, color: Brand.navy, size: 26),
                  Expanded(
                    child: Text(
                      'هتبعت إيه، ولفين؟',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Brand.navy),
                    ),
                  ),
                  Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(color: Brand.navy, shape: BoxShape.circle),
                    child: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where from and where to, as one line with two ends.
class RouteLine extends StatelessWidget {
  const RouteLine({required this.from, required this.to, this.compact = false, super.key});

  final String from;
  final String to;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final style = (compact ? Theme.of(context).textTheme.bodyMedium : Theme.of(context).textTheme.bodyLarge)
        ?.copyWith(fontWeight: FontWeight.w600);
    Widget mark(bool start) => Semantics(
      label: start ? 'من' : 'إلى',
      child: Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: start ? Colors.white : Brand.red,
          shape: BoxShape.circle,
          border: Border.all(color: start ? Brand.navy : Brand.red, width: start ? 4 : 0),
        ),
      ),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                mark(true),
                Expanded(
                  child: CustomPaint(size: const Size(2, double.infinity), painter: _DotsPainter()),
                ),
                mark(false),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: compact ? 8 : 14,
              children: [
                Text(
                  from,
                  style: style,
                  maxLines: compact ? 1 : null,
                  overflow: compact ? TextOverflow.ellipsis : null,
                ),
                Text(
                  to,
                  style: style,
                  maxLines: compact ? 1 : null,
                  overflow: compact ? TextOverflow.ellipsis : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFB4BED0)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var y = 4.0; y < size.height - 3; y += 6) {
      canvas.drawLine(Offset(size.width / 2, y), Offset(size.width / 2, y + 2), paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => false;
}

class ShipmentCard extends StatelessWidget {
  const ShipmentCard(this.shipment, {required this.onTap, this.trailing, this.live = false, super.key});

  final ShipmentSummary shipment;
  final VoidCallback onTap;
  final Widget? trailing;

  /// Still going: drawn stronger, with its progress.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final s = shipment;
    final text = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Brand.radius + 4),
        side: BorderSide(color: live ? Brand.navy : Brand.line, width: live ? 1.5 : 1),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Row(
                spacing: 12,
                children: [
                  IconBadge(s.category.icon, size: 44),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleMedium?.bold,
                        ),
                        Text('${s.vehicle.label} · ${s.weightKg} كيلو', style: text.bodySmall?.muted),
                      ],
                    ),
                  ),
                  trailing ?? ToneChip(s.status.label, s.status.tone),
                ],
              ),
              RouteLine(from: s.pickup.address, to: s.dropoff.address, compact: true),
              if (live && ProgressSteps.stage(s.status) != null) ProgressSteps(s.status),
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: 'سعر النقل المقترح ',
                        style: text.bodyMedium?.muted,
                        children: [
                          TextSpan(
                            text: s.askedFee.label,
                            style: text.titleMedium?.bold.copyWith(color: Brand.navy),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_left_rounded, color: Brand.muted),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
