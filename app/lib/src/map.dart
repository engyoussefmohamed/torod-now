import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart';

/// Something to press on the map, shown as a price tag.
typedef MapTag = ({LatLng at, String label, VoidCallback onTap});

const cairo = LatLng(30.0444, 31.2357);

/// The public OpenStreetMap tiles are for development only. Release builds
/// pass a paid provider: --dart-define=TILE_URL=https://.../{z}/{x}/{y}.png?key=...
const _tileUrl = String.fromEnvironment(
  'TILE_URL',
  defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
);

extension PlacePoint on Place {
  LatLng get point => LatLng(lat, lng);
}

class TorodMap extends StatefulWidget {
  const TorodMap({
    this.pickup,
    this.dropoff,
    this.carrier,
    this.me,
    this.focus,
    this.tags = const [],
    this.onTap,
    this.onMoved,
    this.interactive = true,
    super.key,
  });

  final LatLng? pickup;
  final LatLng? dropoff;
  final LatLng? carrier;

  /// Where this phone is. The map follows it when it changes.
  final LatLng? me;

  /// A place to move to when it changes, with no mark of its own.
  final LatLng? focus;
  final List<MapTag> tags;
  final ValueChanged<LatLng>? onTap;

  /// The middle of the map, each time a finger moves it.
  final ValueChanged<LatLng>? onMoved;

  /// False for a small map inside a scrolling page, so it doesn't catch the scroll.
  final bool interactive;

  @override
  State<TorodMap> createState() => _TorodMapState();
}

class _TorodMapState extends State<TorodMap> {
  final _controller = MapController();

  /// A tile that fails leaves a blank square and is asked for again later.
  final _tiles = NetworkTileProvider(silenceExceptions: true);

  List<LatLng> get _ends => [?widget.pickup, ?widget.dropoff];

  /// The road between the two ends, once it is known.
  Road? _road;

  @override
  void initState() {
    super.initState();
    _findRoad();
  }

  Future<void> _findRoad() async {
    final (from, to) = (widget.pickup, widget.dropoff);
    if (from == null || to == null || from == to) {
      if (_road != null) setState(() => _road = null);
      return;
    }
    final road = await Geo.road(from.latitude, from.longitude, to.latitude, to.longitude);
    // Still the same two ends?
    if (mounted && widget.pickup == from && widget.dropoff == to) setState(() => _road = road);
  }

  @override
  void didUpdateWidget(TorodMap old) {
    super.didUpdateWidget(old);
    if (old.pickup != widget.pickup || old.dropoff != widget.dropoff) unawaited(_findRoad());
    final zoom = _controller.camera.zoom < 14 ? 15.0 : _controller.camera.zoom;
    if (widget.me case final me? when me != old.me) _controller.move(me, 15);
    if (widget.focus case final focus? when focus != old.focus) _controller.move(focus, zoom);
    if (_ends.length == 1 && (old.pickup != widget.pickup || old.dropoff != widget.dropoff)) {
      _controller.move(_ends.single, zoom);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ends = _ends;
    // Everything worth seeing when the map opens.
    final all = widget.tags.isEmpty ? ends : [...ends, ?widget.me, for (final t in widget.tags) t.at];
    final start = ends.firstOrNull ?? widget.focus ?? widget.me ?? cairo;
    return FlutterMap(
      mapController: _controller,
      options: MapOptions(
        backgroundColor: const Color(0xFFEEF1F5),
        initialCenter: start,
        initialZoom: ends.isEmpty && widget.me == null && widget.focus == null ? 11 : 15,
        initialCameraFit: all.length >= 2 && all.any((p) => p != all.first)
            ? CameraFit.coordinates(
                coordinates: all,
                padding: const EdgeInsets.fromLTRB(56, 72, 56, 48),
                maxZoom: 15,
              )
            : null,
        interactionOptions: InteractionOptions(
          flags: widget.interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none,
        ),
        onTap: widget.onTap == null ? null : (_, point) => widget.onTap!(point),
        onPositionChanged: widget.onMoved == null
            ? null
            : (camera, byHand) {
                if (byHand) widget.onMoved!(camera.center);
              },
      ),
      children: [
        TileLayer(urlTemplate: _tileUrl, userAgentPackageName: 'com.torodnow.app', tileProvider: _tiles),
        if (ends.length == 2)
          PolylineLayer(
            polylines: [
              if (_road case final road?)
                Polyline(
                  points: [for (final (lat, lng) in road.points) LatLng(lat, lng)],
                  strokeWidth: 5,
                  color: Brand.navy,
                  borderStrokeWidth: 2,
                  borderColor: Colors.white,
                )
              else
                // Until the road is known, or when it can't be: a straight dashed line.
                Polyline(
                  points: ends,
                  strokeWidth: 5,
                  color: Brand.navy,
                  borderStrokeWidth: 2,
                  borderColor: Colors.white,
                  pattern: StrokePattern.dashed(segments: const [14, 9]),
                ),
            ],
          ),
        MarkerLayer(
          markers: [
            if (widget.pickup case final p?)
              Marker(point: p, width: 28, height: 28, child: const PickupDot()),
            if (widget.dropoff case final p?)
              Marker(point: p, width: 40, height: 52, alignment: Alignment.topCenter, child: const DropPin()),
            if (widget.me case final p?)
              Marker(
                point: p,
                width: 26,
                height: 26,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF2F6FED),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 4),
                    boxShadow: const [BoxShadow(color: Color(0x552F6FED), blurRadius: 10, spreadRadius: 4)],
                  ),
                  child: Semantics(label: 'مكانك'),
                ),
              ),
            for (final tag in widget.tags)
              Marker(point: tag.at, width: 130, height: 46, alignment: Alignment.topCenter, child: _Tag(tag)),
            if (widget.carrier case final p?)
              Marker(
                point: p,
                width: 48,
                height: 48,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Brand.navy,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: Brand.lift,
                  ),
                  child: const Icon(
                    Icons.local_shipping_rounded,
                    color: Colors.white,
                    size: 22,
                    semanticLabel: 'الناقل',
                  ),
                ),
              ),
          ],
        ),
        if (_road case final road? when ends.length == 2)
          Align(
            alignment: AlignmentDirectional.topStart,
            child: Padding(padding: const EdgeInsets.all(12), child: RoadChip(road)),
          ),
        SimpleAttributionLayer.singleLink(text: 'OpenStreetMap contributors'),
      ],
    );
  }
}

/// How long the road is, and about how long it takes.
class RoadChip extends StatelessWidget {
  const RoadChip(this.road, {super.key});

  final Road road;

  static String km(double km) => km < 1 ? 'أقل من كيلو' : '${km.round()} كم';

  static String time(int minutes) => minutes < 60
      ? '$minutes دقيقة'
      : '${minutes ~/ 60} ساعة${minutes % 60 == 0 ? '' : ' و${minutes % 60} دقيقة'}';

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(Brand.radiusSmall),
        boxShadow: Brand.lift,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          const Icon(Icons.route_rounded, size: 18, color: Brand.navy),
          Text(
            '${km(road.km)} · ${time(road.minutes)}',
            style: const TextStyle(color: Brand.navy, fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    ),
  );
}

/// Where the shipment is picked up: a navy ring.
class PickupDot extends StatelessWidget {
  const PickupDot({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'مكان الاستلام',
    child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: Brand.navy, width: 7),
        boxShadow: Brand.lift,
      ),
    ),
  );
}

/// Where the shipment goes: a red pin standing on the spot.
class DropPin extends StatelessWidget {
  const DropPin({this.color = Brand.red, this.label = 'مكان التسليم', super.key});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: Brand.lift,
          ),
          child: Center(
            child: Container(
              width: 12,
              height: 12,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            ),
          ),
        ),
        Container(width: 3, height: 12, color: color),
      ],
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.tag);

  final MapTag tag;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      MergeSemantics(
        child: Semantics(
          button: true,
          child: Material(
            color: Brand.navy,
            elevation: 4,
            shadowColor: const Color(0x660A1730),
            shape: const StadiumBorder(side: BorderSide(color: Colors.white, width: 2)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: tag.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text(
                  tag.label,
                  maxLines: 1,
                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ),
      ),
      CustomPaint(size: const Size(14, 8), painter: _PointerPainter()),
    ],
  );
}

class _PointerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close(),
      Paint()..color = Brand.navy,
    );
  }

  @override
  bool shouldRepaint(_PointerPainter old) => false;
}

/// A round white button floating on the map.
class MapButton extends StatelessWidget {
  const MapButton({required this.icon, required this.tooltip, required this.onPressed, super.key});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: Brand.lift),
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Brand.navy,
        fixedSize: const Size(48, 48),
      ),
      icon: Icon(icon),
    ),
  );
}

/// The map on top, and a sheet below that can be pulled over it.
class MapAndSheet extends StatelessWidget {
  const MapAndSheet({required this.map, required this.onFindMe, required this.sheet, super.key});

  static const _start = 0.5;

  final Widget map;

  /// Null while it is already looking.
  final VoidCallback? onFindMe;
  final Widget Function(ScrollController scroll) sheet;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          // Ends under the sheet, so the map's middle is the middle of what shows.
          Positioned(top: 0, left: 0, right: 0, bottom: box.maxHeight * _start - 28, child: map),
          PositionedDirectional(
            end: 16,
            bottom: box.maxHeight * _start + 12,
            child: MapButton(icon: Icons.my_location_rounded, tooltip: 'مكاني', onPressed: onFindMe),
          ),
          DraggableScrollableSheet(
            initialChildSize: _start,
            minChildSize: 0.3,
            snap: true,
            snapSizes: const [_start],
            builder: (context, scroll) => DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                boxShadow: Brand.liftUp,
              ),
              child: sheet(scroll),
            ),
          ),
        ],
      ),
    );
  }
}

/// The bar at the top of a sheet that says it can be pulled.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 44,
      height: 5,
      margin: const EdgeInsets.only(top: 10, bottom: 14),
      decoration: BoxDecoration(color: Brand.line, borderRadius: BorderRadius.circular(3)),
    ),
  );
}

/// Move the map under a fixed pin, or tap the spot, then describe the place in
/// words for the carrier.
class PlacePickerPage extends StatefulWidget {
  const PlacePickerPage({required this.title, this.initial, this.needsAddress = true, super.key});

  final String title;
  final Place? initial;
  final bool needsAddress;

  @override
  State<PlacePickerPage> createState() => _PlacePickerPageState();
}

class _PlacePickerPageState extends State<PlacePickerPage> with ActionRunner {
  late LatLng? _point = widget.initial?.point;

  /// Where to move the map: only for taps, search and "my place", not for drags.
  late LatLng? _focus = widget.initial?.point;
  late final _address = TextEditingController(text: widget.initial?.address);
  final _query = TextEditingController();
  final _queryFocus = FocusNode();

  List<FoundPlace> _found = const [];

  /// Whether the list of places shows under the search field.
  bool _open = false;
  bool _searching = false;
  Timer? _searchSoon;

  /// The words this page wrote in the address field itself, so it may replace them.
  String? _wroteAddress;
  Timer? _addressSoon;

  @override
  void dispose() {
    _searchSoon?.cancel();
    _addressSoon?.cancel();
    _address.dispose();
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _moveTo(LatLng point, {bool jump = true}) {
    setState(() {
      _point = point;
      _open = false;
      if (jump) _focus = point;
    });
    _describeSoon(point);
  }

  /// Fills the address from the map, unless the person wrote one.
  void _describeSoon(LatLng point) {
    if (!widget.needsAddress || !Geo.canSearch) return;
    final text = _address.text.trim();
    if (text.isNotEmpty && text != _wroteAddress) return;
    _addressSoon?.cancel();
    _addressSoon = Timer(const Duration(milliseconds: 900), () async {
      final words = await Geo.address(point.latitude, point.longitude);
      final now = _address.text.trim();
      if (!mounted || words == null || _point != point || (now.isNotEmpty && now != _wroteAddress)) return;
      _wroteAddress = words;
      _address.text = words;
    });
  }

  void _searchSoonFor(String text) {
    _searchSoon?.cancel();
    if (text.trim().length < 2) {
      return setState(() {
        _found = const [];
        _searching = false;
      });
    }
    setState(() => _searching = _open = true);
    _searchSoon = Timer(const Duration(milliseconds: 500), () async {
      final found = await Geo.search(text);
      if (!mounted || _query.text != text) return;
      setState(() {
        _found = found;
        _searching = false;
      });
    });
  }

  void _pick(FoundPlace place) {
    _queryFocus.unfocus();
    _query.text = place.name;
    _open = false;
    final text = _address.text.trim();
    if (widget.needsAddress && (text.isEmpty || text == _wroteAddress)) {
      _wroteAddress = place.address;
      _address.text = place.address;
    }
    setState(() => _point = _focus = LatLng(place.lat, place.lng));
  }

  Future<void> _useMyLocation() async {
    LatLng? found;
    if (await run(() async => found = await currentLocation()) && mounted && found != null) {
      _moveTo(found!);
    }
  }

  void _done() {
    final point = _point;
    final address = _address.text.trim();
    if (point == null) return say('حرّك الخريطة أو دوس عليها عشان تحدد المكان.');
    if (widget.needsAddress && address.length < 3) return say('اكتب العنوان بالتفصيل.');
    Navigator.pop(context, Place(lat: point.latitude, lng: point.longitude, address: address));
  }

  Widget _search(BuildContext context) {
    final typed = _query.text.trim().length >= 2;
    return Material(
      color: Colors.white,
      elevation: 3,
      shadowColor: const Color(0x330A1730),
      borderRadius: BorderRadius.circular(Brand.radius),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _query,
            focusNode: _queryFocus,
            onChanged: _searchSoonFor,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'دوّر على منطقة أو شارع',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'امسح',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _query.clear();
                        _searchSoonFor('');
                      },
                    ),
              filled: true,
              fillColor: Colors.white,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
          if (typed && _open) ...[
            const Divider(height: 1),
            if (_searching && _found.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator())
            else if (_found.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('مالقيناش مكان بالاسم ده. جرّب اسم تاني أو حرّك الخريطة.'),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final place in _found)
                      ListTile(
                        leading: const Icon(Icons.place_outlined, color: Brand.navy),
                        title: Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: place.address.isEmpty
                            ? null
                            : Text(place.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => _pick(place),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chosen = _point != null;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: TorodMap(
                      focus: _focus,
                      onTap: (p) {
                        _queryFocus.unfocus();
                        _open = false;
                        _moveTo(p);
                      },
                      onMoved: (p) => _moveTo(p, jump: false),
                    ),
                  ),
                  // The pin stands on the middle of the map.
                  IgnorePointer(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 52),
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 200),
                          opacity: chosen ? 1 : 0.55,
                          child: const DropPin(color: Brand.navy, label: 'المكان المختار'),
                        ),
                      ),
                    ),
                  ),
                  if (Geo.canSearch) Positioned(top: 12, left: 16, right: 16, child: _search(context)),
                  PositionedDirectional(
                    end: 16,
                    bottom: 16,
                    child: MapButton(
                      icon: Icons.my_location_rounded,
                      tooltip: 'مكاني دلوقتي',
                      onPressed: busy ? null : _useMyLocation,
                    ),
                  ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: const BoxDecoration(color: Colors.white, boxShadow: Brand.liftUp),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    Row(
                      spacing: 10,
                      children: [
                        Icon(
                          chosen ? Icons.check_circle_rounded : Icons.touch_app_outlined,
                          color: chosen ? Brand.good.$1 : Brand.muted,
                        ),
                        Expanded(
                          child: Text(
                            chosen ? 'تمام، المكان اتحدد' : 'حرّك الخريطة أو دوس على المكان بالظبط',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    if (widget.needsAddress)
                      TextField(
                        controller: _address,
                        maxLength: 200,
                        decoration: const InputDecoration(
                          labelText: 'العنوان بالتفصيل',
                          hintText: 'المنطقة، الشارع، رقم العمارة',
                          prefixIcon: Icon(Icons.home_work_outlined),
                          counterText: '',
                        ),
                      ),
                    FilledButton(onPressed: _done, child: const Text('تأكيد المكان')),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
