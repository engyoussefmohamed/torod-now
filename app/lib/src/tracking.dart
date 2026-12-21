import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart' as device;

/// Shows the carrier's place to the people they carry for, from setting off until the
/// shipment ends, also behind other apps and with the screen locked. Closing the app
/// for good stops it; opening it again carries on.
class Tracker with WidgetsBindingObserver {
  Tracker(this._api) {
    current = this;
    WidgetsBinding.instance.addObserver(this);
  }

  /// The logged in person's.
  static Tracker? current;
  static final sharing = ValueNotifier(false);

  static const _every = Duration(seconds: 15);

  final Api _api;
  StreamSubscription<Position>? _places;
  Timer? _again;
  DateTime _sent = DateTime(0);
  bool _checking = false;

  /// Starts or stops, by whether there is a trip now. Only asks for permission with [ask].
  Future<void> check({bool ask = false}) async {
    if (_checking || current != this) return;
    _checking = true;
    try {
      final all = await _api.shipments();
      final onTheJob = all.any((s) => s.myRoles.contains(Role.carrier) && s.status.isTracked);
      if (current != this) return;
      if (!onTheJob) return _stop();
      // Keeps trying if the GPS is off, and notices an end that came from someone else.
      _again ??= Timer.periodic(const Duration(minutes: 1), (_) => check());
      if (_places == null) await _start(ask);
      // The notification is how the carrier knows. Android hides one from before it was allowed, so it starts over.
      if (ask && _places != null && await device.allowNotifications() && _places != null) {
        _pause();
        await _start(false);
      }
    } on ApiException {
      // No network: looked at again in a minute, or when the app is opened.
    } on DeviceException {
      // No permission or no GPS: the trip goes on, and the shipment's page says so.
    } finally {
      _checking = false;
    }
  }

  Future<void> _start(bool ask) async {
    // Android refuses to start this from behind another app.
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) return;
    if (ask) {
      await device.allowLocation();
    } else if (!await device.locationAllowed()) {
      return;
    }
    if (current != this) return;
    _places = Geolocator.getPositionStream(locationSettings: _settings())
        .listen(_send, onError: (_) => _pause());
    sharing.value = true;
  }

  static LocationSettings _settings() {
    if (kIsWeb) return const LocationSettings();
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => AndroidSettings(
        intervalDuration: _every,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'بتوصّل شحنة دلوقتي',
          notificationText: 'البايع والمشتري شايفين مكانك لحد ما الشحنة تخلص.',
          notificationChannelName: 'مكانك وقت التوصيل',
          notificationIcon: AndroidResource(name: 'ic_trip'),
          enableWakeLock: true,
          setOngoing: true,
        ),
      ),
      TargetPlatform.iOS => AppleSettings(
        activityType: ActivityType.automotiveNavigation,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
        distanceFilter: 20,
      ),
      _ => const LocationSettings(),
    };
  }

  Future<void> _send(Position at) async {
    final now = DateTime.now();
    if (now.difference(_sent) < _every - const Duration(seconds: 2)) return;
    _sent = now;
    try {
      if (await _api.sendLocation(at.latitude, at.longitude) == 0) _stop();
    } on ApiException {
      // The next one is seconds away.
    }
  }

  void _pause() {
    _places?.cancel();
    _places = null;
    sharing.value = false;
  }

  void _stop() {
    _again?.cancel();
    _again = null;
    _pause();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (current == this) current = null;
    // After this frame: the notifier may have listeners that are being built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _stop());
  }
}

/// Tells the carrier whether the others see them now.
class SharingNote extends StatefulWidget {
  const SharingNote({super.key});

  @override
  State<SharingNote> createState() => _SharingNoteState();
}

class _SharingNoteState extends State<SharingNote> with ActionRunner {
  Future<void> _share() => run(() async {
    try {
      await device.allowLocation();
    } on DeviceException {
      throw const DeviceException('شغّل الـ GPS، واسمح للتطبيق بالمكان من إعدادات الموبايل.');
    }
    await Tracker.current?.check(ask: true);
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Tracker.sharing,
    builder: (context, on, _) => on
        ? const NoteBox(
            'البايع والمشتري شايفين مكانك لحد ما الشحنة تخلص، حتى لو فتحت تطبيق تاني.',
            icon: Icons.my_location,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              const NoteBox(
                'مكانك مش ظاهر للبايع والمشتري.',
                tone: Tone.held,
                icon: Icons.location_off_outlined,
              ),
              OutlinedButton(onPressed: busy ? null : _share, child: const Text('شارك مكاني')),
            ],
          ),
  );
}
