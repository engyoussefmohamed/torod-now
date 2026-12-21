import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:torod_core/torod_core.dart';
import 'package:url_launcher/url_launcher.dart';

/// Where the phone is, only if the user already allowed it. Never asks.
Future<LatLng?> knownLocation() async {
  try {
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.always && permission != LocationPermission.whileInUse) return null;
    // Browsers have no last known position.
    final at =
        (kIsWeb ? null : await Geolocator.getLastKnownPosition()) ??
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(timeLimit: Duration(seconds: 10)),
        );
    return LatLng(at.latitude, at.longitude);
  } catch (_) {
    // Anything at all: this is only a nicer starting point for the map.
    return null;
  }
}

Future<LatLng> currentLocation() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw const DeviceException('شغّل الـ GPS من إعدادات الموبايل، أو حدد المكان على الخريطة.');
  }
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
  if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
    throw const DeviceException('مفيش إذن للمكان. حدد المكان على الخريطة بإيدك.');
  }
  try {
    final at = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(timeLimit: Duration(seconds: 15)),
    );
    return LatLng(at.latitude, at.longitude);
  } on Exception {
    throw const DeviceException('مش قادرين نحدد مكانك. حدده على الخريطة.');
  }
}

/// Null when the user backs out.
Future<Uint8List?> takePhoto({required bool camera}) async {
  try {
    final photo = await ImagePicker().pickImage(
      source: camera && !kIsWeb ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    return await photo?.readAsBytes();
  } on PlatformException {
    throw const DeviceException('مش قادرين نفتح الكاميرا أو الصور. اتأكد من الإذن في إعدادات الموبايل.');
  }
}

Future<void> open(Uri uri) async {
  const failed = DeviceException('مش قادرين نفتح الرابط ده على الموبايل.');
  try {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) throw failed;
  } on PlatformException {
    throw failed;
  }
}

Future<void> call(String phone) => open(Uri(scheme: 'tel', path: phone));
