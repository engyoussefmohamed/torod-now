import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'account.dart';
import 'carrier.dart';
import 'device.dart' as device;
import 'map.dart';
import 'new_shipment.dart';
import 'shipment_page.dart';
import 'wallet.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    const pages = [ShipTab(), CarryTab(), WalletTab(), AccountTab()];
    return Scaffold(
      appBar: AppBar(
        title: const TorodLogo(),
        actions: [
          IconButton(
            tooltip: 'الإشعارات',
            icon: const Icon(Icons.notifications_outlined),
            onPressed: () =>
                Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const NoticesPage())),
          ),
        ],
      ),
      // Only the open tab exists, so the others don't keep asking the server.
      body: pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'أشحن'),
          NavigationDestination(icon: Icon(Icons.local_shipping_outlined), label: 'أنقل'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'محفظتي'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'حسابي'),
        ],
      ),
    );
  }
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
  static const _sheetStart = 0.5;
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
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          // Ends under the sheet, so the map's middle is the middle of what shows.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            bottom: box.maxHeight * _sheetStart - 24,
            child: TorodMap(me: _me),
          ),
          PositionedDirectional(
            end: 16,
            bottom: box.maxHeight * _sheetStart + 8,
            child: FloatingActionButton.small(
              heroTag: null,
              tooltip: 'مكاني',
              backgroundColor: Colors.white,
              foregroundColor: Brand.navy,
              onPressed: busy ? null : _findMe,
              child: const Icon(Icons.my_location),
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: _sheetStart,
            minChildSize: 0.3,
            snap: true,
            snapSizes: const [_sheetStart],
            builder: (context, scroll) => DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                boxShadow: [BoxShadow(color: Color(0x26000000), blurRadius: 16, offset: Offset(0, -2))],
              ),
              child: _Choices(scroll),
            ),
          ),
        ],
      ),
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
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(color: Brand.line, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Text('عايز تعمل إيه؟', style: text.titleLarge?.bold),
            const SizedBox(height: 12),
            Row(
              spacing: 8,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _Choice(
                    icon: Icons.outbox_outlined,
                    title: 'أرسل طرد',
                    text: 'أنا البايع',
                    onTap: () => start(ShipmentKind.send),
                  ),
                ),
                Expanded(
                  child: _Choice(
                    icon: Icons.move_to_inbox_outlined,
                    title: 'أستلم طرد',
                    text: 'أنا المشتري',
                    onTap: () => start(ShipmentKind.receive),
                  ),
                ),
                Expanded(
                  child: _Choice(
                    icon: Icons.chair_outlined,
                    title: 'أنقل حاجتي',
                    text: 'من غير بيع',
                    onTap: () => start(ShipmentKind.own),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _WhereTo(onTap: () => start(ShipmentKind.send)),
            const SizedBox(height: 8),
            const NoteBox(
              'الفلوس بتتحجز لحد ما المشتري يعاين ويستلم.',
              tone: Tone.held,
              icon: Icons.verified_user_outlined,
            ),
            if (active.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('شغالة دلوقتي', style: text.titleMedium?.bold),
              for (final s in active)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: ShipmentCard(s, onTap: () => openShipment(context, s.id)),
                ),
            ],
            if (done.isNotEmpty) ...[
              const SizedBox(height: 20),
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
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
              child: Column(
                spacing: 4,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(color: Brand.navy, shape: BoxShape.circle),
                    child: Icon(icon, color: Colors.white, size: 26),
                  ),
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
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Brand.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                spacing: 10,
                children: [
                  const Icon(Icons.search, color: Brand.navy),
                  Expanded(child: Text('هتبعت إيه، ولفين؟', style: Theme.of(context).textTheme.bodyLarge?.muted)),
                  const Icon(Icons.chevron_left, color: Brand.navy),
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
  const RouteLine({required this.from, required this.to, super.key});

  final String from;
  final String to;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge;
    Widget end(IconData icon, Color color, String label, String address) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(icon, size: 20, color: color, semanticLabel: label),
        ),
        Expanded(child: Text(address, style: style)),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        end(Icons.trip_origin, Brand.navy, 'من', from),
        Container(
          width: 2,
          height: 12,
          color: Brand.line,
          margin: const EdgeInsetsDirectional.only(start: 9),
        ),
        end(Icons.location_on, Brand.red, 'إلى', to),
      ],
    );
  }
}

class ShipmentCard extends StatelessWidget {
  const ShipmentCard(this.shipment, {required this.onTap, this.trailing, super.key});

  final ShipmentSummary shipment;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final s = shipment;
    final text = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Text(
                      s.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.bold,
                    ),
                  ),
                  trailing ?? ToneChip(s.status.label, s.status.tone),
                ],
              ),
              RouteLine(from: s.pickup.address, to: s.dropoff.address),
              Text(
                '${s.vehicle.label} · ${s.weightKg} كيلو · سعر النقل المقترح ${s.askedFee.label}',
                style: text.bodyMedium?.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
