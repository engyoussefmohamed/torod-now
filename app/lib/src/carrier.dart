import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart';
import 'home.dart';
import 'icons.dart';
import 'map.dart';
import 'quote.dart';

String etaLabel(int minutes) => minutes < 60
    ? '$minutes دقيقة'
    : minutes < 1440
    ? '${(minutes / 60).round()} ساعة'
    : '${(minutes / 1440).round()} يوم';

/// Carrying other people's shipments.
class CarryTab extends StatelessWidget {
  const CarryTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Live<CarrierAccount>(
      load: context.api.carrier,
      every: const Duration(seconds: 20),
      builder: (context, account, refresh) =>
          account.canWork ? _Work(account) : _Review(account: account, refresh: refresh),
    );
  }
}

/// Until staff approve the person and one vehicle.
class _Review extends StatelessWidget {
  const _Review({required this.account, required this.refresh});

  final CarrierAccount account;
  final Future<void> Function() refresh;

  @override
  Widget build(BuildContext context) {
    Future<void> go(Widget page) async {
      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
      await refresh();
    }

    final status = account.status;
    final needsPapers = status == ReviewStatus.none || status == ReviewStatus.rejected;
    final needsVehicle =
        !needsPapers &&
        status != ReviewStatus.suspended &&
        !account.vehicles.any((v) => v.status != ReviewStatus.rejected);
    return PageBody(
      onRefresh: refresh,
      actions: [
        if (needsPapers)
          FilledButton(onPressed: () => go(const _PapersPage()), child: const Text('وثّق حسابي'))
        else if (needsVehicle)
          FilledButton(onPressed: () => go(const AddVehiclePage()), child: const Text('ضيف عربيتك')),
      ],
      children: [
        const _Hero(),
        SectionCard(
          title: 'خطوتين وتبدأ',
          children: [
            _Step(number: 1, text: 'صور البطاقة وصورتك', status: status),
            _Step(
              number: 2,
              text: 'رخصة العربية أو الموتوسيكل',
              status: account.vehicles.firstOrNull?.status ?? ReviewStatus.none,
            ),
          ],
        ),
        if (account.note case final note?) NoteBox(note, title: 'ملاحظة المراجعة', tone: Tone.bad),
        if (!needsPapers && !needsVehicle && status != ReviewStatus.suspended)
          const NoteBox(
            'هنبلغك أول ما نخلص، وبعدها هتشوف الشحنات القريبة هنا.',
            title: 'بنراجع أوراقك',
            tone: Tone.held,
            icon: Icons.hourglass_top,
          ),
      ],
    );
  }
}

/// What carrying pays, in a navy card.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Brand.navy, Brand.navyDeep],
        ),
        borderRadius: BorderRadius.circular(Brand.radius + 8),
      ),
      child: Row(
        spacing: 16,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text('اكسب من مشاويرك', style: text.headlineSmall?.copyWith(color: Colors.white)),
                Text(
                  'ابعت سعرك على الشحنات القريبة، وأجرتك بتتحجز قبل ما تتحرك.',
                  style: text.bodyMedium?.copyWith(color: Colors.white70),
                ),
              ],
            ),
          ),
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: const Icon(Icons.local_shipping_rounded, color: Colors.white, size: 32),
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text, required this.status});

  final int number;
  final String text;
  final ReviewStatus status;

  @override
  Widget build(BuildContext context) {
    final done = status == ReviewStatus.approved;
    return Row(
      spacing: 12,
      children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: done ? Brand.good.$1 : Brand.calm.$2, shape: BoxShape.circle),
          child: done
              ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
              : Text('$number', style: Theme.of(context).textTheme.titleMedium?.bold),
        ),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        ToneChip(status == ReviewStatus.none ? 'ناقص' : status.label, status.tone),
      ],
    );
  }
}

/// Uploads a photo as soon as it is taken and reports its id.
class _PaperField extends StatefulWidget {
  const _PaperField({required this.label, required this.onReady});

  final String label;
  final ValueChanged<String> onReady;

  @override
  State<_PaperField> createState() => _PaperFieldState();
}

class _PaperFieldState extends State<_PaperField> with ActionRunner {
  Uint8List? _bytes;

  Future<void> _take({required bool camera}) => run(() async {
    final api = context.api;
    final bytes = await takePhoto(camera: camera);
    if (bytes == null) return;
    widget.onReady(await api.upload(bytes));
    if (mounted) setState(() => _bytes = bytes);
  });

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: widget.label,
      icon: _bytes == null ? Icons.badge_outlined : Icons.check_circle_outline_rounded,
      children: [
        if (_bytes case final bytes?)
          ClipRRect(
            borderRadius: BorderRadius.circular(Brand.radius),
            child: Image.memory(bytes, height: 150, fit: BoxFit.cover),
          ),
        Row(
          spacing: 10,
          children: [
            Expanded(
              child: AddPhotoTile(
                icon: Icons.photo_camera_outlined,
                label: _bytes == null ? 'صوّر' : 'صوّر تاني',
                height: _bytes == null ? 96 : 64,
                semanticLabel: 'صوّر ${widget.label}',
                onTap: busy ? null : () => _take(camera: true),
              ),
            ),
            Expanded(
              child: AddPhotoTile(
                icon: Icons.photo_library_outlined,
                label: 'من الصور',
                height: _bytes == null ? 96 : 64,
                semanticLabel: '${widget.label} من الصور',
                onTap: busy ? null : () => _take(camera: false),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PapersPage extends StatefulWidget {
  const _PapersPage();

  @override
  State<_PapersPage> createState() => _PapersPageState();
}

class _PapersPageState extends State<_PapersPage> with ActionRunner {
  String? _front;
  String? _back;
  String? _selfie;

  Future<void> _send() async {
    final (front, back, selfie) = (_front, _back, _selfie);
    if (front == null || back == null || selfie == null) return say('كمّل التلات صور الأول.');
    final api = context.api;
    if (await run(() => api.applyAsCarrier(idFront: front, idBack: back, selfie: selfie)) && mounted) {
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(builder: (_) => const AddVehiclePage()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('توثيق الحساب')),
      body: PageBody(
        actions: [FilledButton(onPressed: busy ? null : _send, child: const Text('التالي'))],
        children: [
          const NoteBox(
            'الصور دي بيشوفها فريق المراجعة بس، ومش بتظهر لأي عميل.',
            icon: Icons.lock_outline_rounded,
          ),
          _PaperField(label: 'وش البطاقة', onReady: (id) => _front = id),
          _PaperField(label: 'ضهر البطاقة', onReady: (id) => _back = id),
          _PaperField(label: 'صورتك الشخصية', onReady: (id) => _selfie = id),
        ],
      ),
    );
  }
}

class AddVehiclePage extends StatefulWidget {
  const AddVehiclePage({super.key});

  @override
  State<AddVehiclePage> createState() => _AddVehiclePageState();
}

class _AddVehiclePageState extends State<AddVehiclePage> with ActionRunner {
  final _plate = TextEditingController();
  VehicleKind _kind = VehicleKind.motorcycle;
  String? _licence;

  @override
  void dispose() {
    _plate.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final licence = _licence;
    final plate = _plate.text.trim();
    if (plate.length < 2) return say('اكتب رقم اللوحة.');
    if (licence == null) return say('ضيف صورة الرخصة.');
    final api = context.api;
    if (await run(() => api.addVehicle(kind: _kind, plate: plate, licence: licence)) && mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('عربيتك')),
      body: PageBody(
        actions: [FilledButton(onPressed: busy ? null : _send, child: const Text('ابعت للمراجعة'))],
        children: [
          Text('بتنقل بإيه؟', style: Theme.of(context).textTheme.titleMedium?.bold),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final kind in VehicleKind.values)
                ChoiceChip(
                  avatar: Icon(kind.icon, size: 18, color: kind == _kind ? Colors.white : Brand.navy),
                  label: Text(kind.label),
                  selected: kind == _kind,
                  onSelected: (_) => setState(() => _kind = kind),
                ),
            ],
          ),
          TextField(
            controller: _plate,
            maxLength: 30,
            decoration: const InputDecoration(
              labelText: 'رقم اللوحة',
              hintText: 'س ص ع 123',
              prefixIcon: Icon(Icons.pin_outlined),
              counterText: '',
            ),
          ),
          _PaperField(label: 'رخصة العربية', onReady: (id) => _licence = id),
        ],
      ),
    );
  }
}

class _Work extends StatefulWidget {
  const _Work(this.account);

  final CarrierAccount account;

  @override
  State<_Work> createState() => _WorkState();
}

class _WorkState extends State<_Work> with ActionRunner {
  LatLng? _at;
  bool _asked = false;

  /// Off: no nearby shipments and no alerts, like going offline in a taxi app.
  bool _online = true;

  /// Only shipments asking for one of my approved vehicles.
  bool _mine = false;

  /// Nearby shipments already shown, so only new ones ring.
  Set<int>? _known;

  @override
  void initState() {
    super.initState();
    Prefs.flag('carrier_online').then((on) {
      if (on != null && mounted) setState(() => _online = on);
    });
    Prefs.flag('carrier_my_vehicles').then((on) {
      if (on != null && mounted) setState(() => _mine = on);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _useMyLocation());
  }

  Future<void> _useMyLocation() async {
    LatLng? found;
    if (await run(() async => found = await currentLocation()) && mounted) setState(() => _at = found);
  }

  Future<void> _pickOnMap() async {
    final place = await Navigator.push(
      context,
      MaterialPageRoute<Place>(
        builder: (_) => const PlacePickerPage(title: 'أدور حوالين فين؟', needsAddress: false),
      ),
    );
    if (place != null && mounted) setState(() => _at = place.point);
  }

  void _setOnline(bool on) {
    setState(() {
      _online = on;
      _known = null;
    });
    Prefs.setFlag('carrier_online', on: on);
  }

  void _setMine(bool on) {
    setState(() => _mine = on);
    Prefs.setFlag('carrier_my_vehicles', on: on);
  }

  Set<VehicleKind> get _myKinds => {
    for (final v in widget.account.vehicles)
      if (v.status == ReviewStatus.approved) v.kind,
  };

  /// Rings and buzzes for shipments that weren't there on the last look.
  void _ring(List<ShipmentSummary> near) {
    final ids = {for (final s in near) s.id};
    final known = _known;
    _known = ids;
    if (known == null || ids.difference(known).isEmpty || !mounted) return;
    SystemSound.play(SystemSoundType.alert);
    HapticFeedback.heavyImpact();
    say('فيه شحنة جديدة قريبة منك.');
  }

  @override
  Widget build(BuildContext context) {
    final at = _at;
    final api = context.api;
    final online = _online;
    return Live<(List<ShipmentSummary>, List<ShipmentSummary>)>(
      key: ValueKey((at, online)),
      load: () async {
        final mine = (await api.shipments()).where((s) => s.myRoles.contains(Role.carrier)).toList();
        final near = at == null || !online
            ? const <ShipmentSummary>[]
            : await api.nearby(at.latitude, at.longitude);
        if (online && at != null) _ring(near);
        return (mine, near);
      },
      builder: (context, value, refresh) {
        final (mine, all) = value;
        final kinds = _myKinds;
        final near = _mine ? all.where((s) => kinds.contains(s.vehicle)).toList() : all;
        final active = mine.where((s) => !s.status.isFinished).toList();
        final done = mine.where((s) => s.status.isFinished).toList();
        final text = Theme.of(context).textTheme;
        final items = [
          _OnlineSwitch(online: online, onChanged: _setOnline),
          if (active.isNotEmpty) Text('مشاويرك دلوقتي', style: text.titleMedium?.bold),
          for (final s in active) ShipmentCard(s, live: true, onTap: () => openShipment(context, s.id)),
          if (online) ...[
            Row(
              children: [
                Expanded(child: Text('شحنات قريبة', style: text.titleLarge)),
                TextButton.icon(
                  onPressed: _pickOnMap,
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('غيّر المكان'),
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilterChip(
                avatar: Icon(Icons.tune_rounded, size: 18, color: _mine ? Colors.white : Brand.navy),
                label: const Text('اللي تناسب عربيتي بس'),
                selected: _mine,
                onSelected: _setMine,
              ),
            ),
            if (at == null)
              EmptyState(
                icon: Icons.location_searching,
                title: busy ? 'بنحدد مكانك' : 'محتاجين مكانك',
                text: 'عشان نعرض الشحنات اللي حواليك.',
                action: OutlinedButton(
                  onPressed: busy ? null : _useMyLocation,
                  child: const Text('حدد مكاني'),
                ),
              )
            else if (near.isEmpty)
              EmptyState(
                icon: Icons.local_shipping_outlined,
                title: 'مفيش شحنات قريبة دلوقتي',
                text: all.isEmpty
                    ? 'سيب الصفحة مفتوحة، بتتحدث لوحدها وهننبهك بصوت.'
                    : 'فيه ${all.length} شحنة لعربيات تانية. شيل الفلتر عشان تشوفها.',
              ),
            for (final s in near)
              ShipmentCard(
                s,
                onTap: () => openShipment(context, s.id).then((_) => refresh()),
                trailing: s.myPrice == null
                    ? ToneChip(_distance(s.metres ?? 0), Tone.calm, icon: Icons.near_me_outlined)
                    : ToneChip('عرضك ${s.myPrice!.label}', Tone.good, icon: Icons.check_rounded),
              ),
          ] else
            const EmptyState(
              icon: Icons.bedtime_outlined,
              title: 'إنت مش شغال دلوقتي',
              text: 'مش هتشوف شحنات جديدة ومش هنبهك. شغّل نفسك لما تكون جاهز.',
            ),
          if (done.isNotEmpty) Text('مشاوير خلصت', style: text.titleMedium?.bold),
          for (final s in done) ShipmentCard(s, onTap: () => openShipment(context, s.id)),
        ];
        return MapAndSheet(
          map: TorodMap(
            me: at,
            tags: [
              for (final s in near)
                (
                  at: s.pickup.point,
                  label: (s.myPrice ?? s.askedFee).label,
                  onTap: () => openShipment(context, s.id).then((_) => refresh()),
                ),
            ],
          ),
          onFindMe: busy ? null : _useMyLocation,
          sheet: (scroll) => ListView.separated(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            itemCount: items.length + 1,
            separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 0 : 12),
            itemBuilder: (_, i) => i == 0 ? const SheetHandle() : items[i - 1],
          ),
        );
      },
    );
  }

  String _distance(int metres) =>
      metres < 1000 ? 'على بعد $metres متر' : 'على بعد ${(metres / 1000).toStringAsFixed(1)} كم';
}

/// Working or not, as a big switch at the top of the sheet.
class _OnlineSwitch extends StatelessWidget {
  const _OnlineSwitch({required this.online, required this.onChanged});

  final bool online;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (ink, ground) = online ? Brand.good : (Brand.muted, Brand.ground);
    return Material(
      color: ground,
      borderRadius: BorderRadius.circular(Brand.radius + 2),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        value: online,
        onChanged: onChanged,
        activeThumbColor: Colors.white,
        activeTrackColor: Brand.good.$1,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        secondary: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: online ? Brand.good.$1 : Brand.muted, shape: BoxShape.circle),
        ),
        title: Text(online ? 'شغال دلوقتي' : 'مش شغال', style: text.titleMedium?.bold.copyWith(color: ink)),
        subtitle: Text(
          online ? 'بتشوف الشحنات القريبة وبننبهك بالجديد' : 'شغّل عشان تشوف الشحنات القريبة',
          style: text.bodySmall?.copyWith(color: ink),
        ),
      ),
    );
  }
}

/// True when an offer was sent.
Future<bool> showOfferSheet(BuildContext context, Shipment shipment) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _OfferSheet(shipment),
    ) ??
    false;

class _OfferSheet extends StatefulWidget {
  const _OfferSheet(this.shipment);
  final Shipment shipment;

  @override
  State<_OfferSheet> createState() => _OfferSheetState();
}

class _OfferSheetState extends State<_OfferSheet> with ActionRunner {
  static const _etas = [30, 60, 180, 360, 1440];
  late final _price = TextEditingController(
    text: (widget.shipment.myPrice ?? widget.shipment.askedFee).typed,
  );
  int _eta = 60;
  String? _problem;

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  @override
  void say(String message) => setState(() => _problem = message);

  Future<void> _send() async {
    final price = Money.parse(_price.text);
    if (price == null || price.piastres < 100) return say('اكتب سعر صحيح.');
    setState(() => _problem = null);
    final api = context.api;
    final ok = await run(() => api.offer(widget.shipment.id, price: price, etaMinutes: _eta));
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SheetBody(
      title: 'عرض السعر',
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(child: Text(widget.shipment.description, style: text.titleMedium?.bold)),
            ToneChip('العميل مقترح ${widget.shipment.askedFee.label}', Tone.calm),
          ],
        ),
        Text('اقبل سعر العميل أو غيّره.', style: text.bodyMedium?.muted),
        PriceStepper(
          controller: _price,
          label: 'سعرك',
          error: _problem,
          helper: 'عمولة التطبيق بتتخصم من السعر ده.',
        ),
        QuoteNote(
          from: widget.shipment.pickup,
          to: widget.shipment.dropoff,
          vehicle: widget.shipment.vehicle,
          price: _price,
          carrier: true,
          onUse: (fee) => setState(() => _price.text = fee.typed),
        ),
        Text('هتوصل للاستلام خلال', style: text.titleMedium?.bold),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final eta in _etas)
              ChoiceChip(
                avatar: Icon(
                  Icons.schedule_rounded,
                  size: 18,
                  color: eta == _eta ? Colors.white : Brand.navy,
                ),
                label: Text(etaLabel(eta)),
                selected: eta == _eta,
                onSelected: (_) => setState(() => _eta = eta),
              ),
          ],
        ),
        FilledButton(onPressed: busy ? null : _send, child: const Text('ابعت العرض')),
      ],
    );
  }
}
