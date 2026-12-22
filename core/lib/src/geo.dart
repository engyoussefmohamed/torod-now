import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

typedef FoundPlace = ({String name, String address, double lat, double lng});
typedef Road = ({List<(double lat, double lng)> points, double km, int minutes});

/// Places found by name, and roads between two points.
///
/// The defaults are the public OpenStreetMap services, for development only, like the map tiles.
/// Release builds pass paid ones: --dart-define=GEOCODE_URL=https://.../ --dart-define=ROUTE_URL=https://.../
/// An empty value turns the feature off, and the app works as before without it.
abstract final class Geo {
  static const _searchUrl = String.fromEnvironment(
    'GEOCODE_URL',
    defaultValue: 'https://nominatim.openstreetmap.org/',
  );
  static const _routeUrl = String.fromEnvironment(
    'ROUTE_URL',
    defaultValue: 'https://router.project-osrm.org/route/v1/driving/',
  );

  static bool get canSearch => _searchUrl.isNotEmpty;
  static bool get canRoute => _routeUrl.isNotEmpty;

  static final _client = http.Client();
  static const _wait = Duration(seconds: 8);

  // A browser sets its own; the public services ask apps to name themselves.
  static Map<String, String> get _headers => kIsWeb ? const {} : const {'User-Agent': 'TorodNow/1.0'};

  static final _roads = <String, Future<Road?>>{};

  static Future<Object?> _get(Uri uri) async {
    try {
      final response = await _client.get(uri, headers: _headers).timeout(_wait);
      if (response.statusCode != 200) return null;
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on Exception {
      return null;
    }
  }

  /// Places in Egypt matching [query], best first. Empty when nothing matches or the service is down.
  static Future<List<FoundPlace>> search(String query) async {
    if (!canSearch || query.trim().length < 2) return const [];
    final found = await _get(
      Uri.parse('${_searchUrl}search').replace(
        queryParameters: {
          'q': query.trim(),
          'format': 'jsonv2',
          'countrycodes': 'eg',
          'accept-language': 'ar',
          'limit': '6',
        },
      ),
    );
    if (found is! List) return const [];
    return [
      for (final p in found.whereType<Map<String, dynamic>>())
        if (double.tryParse('${p['lat']}') case final lat?)
          if (double.tryParse('${p['lon']}') case final lng?)
            (
              name: (p['name'] as String?)?.trim().isNotEmpty ?? false
                  ? p['name'] as String
                  : (p['display_name'] as String).split(',').first,
              address: _short(p['display_name'] as String? ?? ''),
              lat: lat,
              lng: lng,
            ),
    ];
  }

  /// The words for a point on the map, or null.
  static Future<String?> address(double lat, double lng) async {
    if (!canSearch) return null;
    final found = await _get(
      Uri.parse('${_searchUrl}reverse').replace(
        queryParameters: {
          'lat': '$lat',
          'lon': '$lng',
          'format': 'jsonv2',
          'accept-language': 'ar',
          'zoom': '18',
        },
      ),
    );
    if (found is! Map<String, dynamic>) return null;
    final text = _short(found['display_name'] as String? ?? '');
    return text.isEmpty ? null : text;
  }

  /// "Street, district, city", without the postcode and the country.
  static String _short(String full) => full
      .split(',')
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty && p != 'مصر' && !RegExp(r'^\d+$').hasMatch(p))
      .take(3)
      .join('، ');

  /// The road between two points, asked once for each pair.
  static Future<Road?> road(double fromLat, double fromLng, double toLat, double toLng) {
    if (!canRoute) return Future.value();
    final key = '$fromLat,$fromLng;$toLat,$toLng';
    return _roads[key] ??= _fetchRoad(fromLat, fromLng, toLat, toLng).then((road) {
      if (road == null) _roads.remove(key); // asked again next time
      return road;
    });
  }

  static Future<Road?> _fetchRoad(double fromLat, double fromLng, double toLat, double toLng) async {
    final found = await _get(
      Uri.parse('$_routeUrl$fromLng,$fromLat;$toLng,$toLat')
          .replace(queryParameters: {'overview': 'full', 'geometries': 'geojson'}),
    );
    if (found is! Map<String, dynamic> || found['code'] != 'Ok') return null;
    final routes = found['routes'];
    if (routes is! List || routes.isEmpty) return null;
    final best = routes.first as Map<String, dynamic>;
    final line = (best['geometry'] as Map<String, dynamic>?)?['coordinates'];
    if (line is! List || line.length < 2) return null;
    return (
      points: [
        for (final p in line.whereType<List>())
          if (p.length >= 2) ((p[1] as num).toDouble(), (p[0] as num).toDouble()),
      ],
      km: (best['distance'] as num) / 1000,
      minutes: ((best['duration'] as num) / 60).ceil(),
    );
  }
}
