import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart';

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
  const TorodMap({this.pickup, this.dropoff, this.carrier, this.me, this.onTap, super.key});

  final LatLng? pickup;
  final LatLng? dropoff;
  final LatLng? carrier;

  /// Where this phone is. The map follows it when it changes.
  final LatLng? me;
  final ValueChanged<LatLng>? onTap;

  @override
  State<TorodMap> createState() => _TorodMapState();
}

class _TorodMapState extends State<TorodMap> {
  final _controller = MapController();

  /// A tile that fails leaves a blank square and is asked for again later.
  final _tiles = NetworkTileProvider(silenceExceptions: true);

  List<LatLng> get _ends => [?widget.pickup, ?widget.dropoff];

  @override
  void didUpdateWidget(TorodMap old) {
    super.didUpdateWidget(old);
    if (widget.me case final me? when me != old.me) _controller.move(me, 15);
    if (_ends.length == 1 && (old.pickup != widget.pickup || old.dropoff != widget.dropoff)) {
      _controller.move(_ends.single, _controller.camera.zoom < 14 ? 15 : _controller.camera.zoom);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Marker _pin(LatLng point, IconData icon, Color color, String label) => Marker(
    point: point,
    width: 44,
    height: 44,
    alignment: Alignment.topCenter,
    child: Icon(icon, size: 44, color: color, semanticLabel: label),
  );

  @override
  Widget build(BuildContext context) {
    final ends = _ends;
    return FlutterMap(
      mapController: _controller,
      options: MapOptions(
        initialCenter: ends.firstOrNull ?? widget.me ?? cairo,
        initialZoom: ends.isEmpty && widget.me == null ? 11 : 15,
        initialCameraFit: ends.length == 2 && ends.first != ends.last
            ? CameraFit.coordinates(
                coordinates: ends,
                padding: const EdgeInsets.fromLTRB(48, 64, 48, 32),
                maxZoom: 15,
              )
            : null,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onTap: widget.onTap == null ? null : (_, point) => widget.onTap!(point),
      ),
      children: [
        TileLayer(urlTemplate: _tileUrl, userAgentPackageName: 'com.torodnow.app', tileProvider: _tiles),
        if (ends.length == 2)
          PolylineLayer(
            polylines: [Polyline(points: ends, strokeWidth: 4, color: Brand.navy)],
          ),
        MarkerLayer(
          markers: [
            if (widget.pickup case final p?) _pin(p, Icons.location_on, Brand.navy, 'مكان الاستلام'),
            if (widget.dropoff case final p?) _pin(p, Icons.flag, Brand.red, 'مكان التسليم'),
            if (widget.me case final p?)
              Marker(
                point: p,
                width: 22,
                height: 22,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF2F6FED),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 6)],
                  ),
                  child: Semantics(label: 'مكانك'),
                ),
              ),
            if (widget.carrier case final p?)
              Marker(
                point: p,
                width: 40,
                height: 40,
                child: const DecoratedBox(
                  decoration: BoxDecoration(color: Brand.navy, shape: BoxShape.circle),
                  child: Icon(Icons.local_shipping, color: Colors.white, size: 22, semanticLabel: 'الناقل'),
                ),
              ),
          ],
        ),
        SimpleAttributionLayer.singleLink(text: 'OpenStreetMap contributors'),
      ],
    );
  }
}

/// Drop a pin, then describe the place in words for the carrier.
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
  late final _address = TextEditingController(text: widget.initial?.address);

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _useMyLocation() async {
    LatLng? found;
    if (await run(() async => found = await currentLocation()) && mounted) setState(() => _point = found);
  }

  void _done() {
    final point = _point;
    final address = _address.text.trim();
    if (point == null) return say('دوس على الخريطة عشان تحدد المكان.');
    if (widget.needsAddress && address.length < 3) return say('اكتب العنوان بالتفصيل.');
    Navigator.pop(context, Place(lat: point.latitude, lng: point.longitude, address: address));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: TorodMap(pickup: _point, onTap: (p) => setState(() => _point = p)),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                spacing: 8,
                children: [
                  if (_point == null)
                    Text(
                      'دوس على الخريطة في المكان بالظبط',
                      style: Theme.of(context).textTheme.bodyMedium?.muted,
                    ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : _useMyLocation,
                    icon: const Icon(Icons.my_location),
                    label: const Text('مكاني دلوقتي'),
                  ),
                  if (widget.needsAddress)
                    TextField(
                      controller: _address,
                      maxLength: 200,
                      decoration: const InputDecoration(
                        labelText: 'العنوان بالتفصيل',
                        hintText: 'المنطقة، الشارع، رقم العمارة',
                        counterText: '',
                      ),
                    ),
                  FilledButton(onPressed: _done, child: const Text('تأكيد المكان')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
