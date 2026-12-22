import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'models.dart';

/// A failure the user can read and act on.
class ApiException implements Exception {
  const ApiException(this.code, this.message);
  static const offline = ApiException('offline', 'مفيش نت. اتأكد من الاتصال وجرب تاني.');

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// The only way the apps talk to the server.
class Api {
  Api(this.base, {http.Client? client}) : _http = client ?? http.Client();

  final Uri base;
  final http.Client _http;
  String? token;

  /// Called when the server no longer accepts [token].
  VoidCallback? onSignedOut;

  /// Called when staff stopped this account.
  VoidCallback? onBlocked;

  Map<String, String> get authHeaders => {'authorization': 'Bearer $token'};
  Uri url(String path) => base.resolve(path.startsWith('/') ? path.substring(1) : path);

  Future<dynamic> send(String method, String path, [Object? body]) async {
    final request = http.Request(method, url(path));
    if (token != null) request.headers.addAll(authHeaders);
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    return _read(request);
  }

  Future<dynamic> _read(http.BaseRequest request) async {
    final sentToken = token;
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(const Duration(seconds: 30)),
      ).timeout(const Duration(seconds: 30));
    } on http.ClientException {
      throw ApiException.offline;
    } on TimeoutException {
      throw ApiException.offline;
    }
    Object? body;
    try {
      body = response.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    if (response.statusCode < 300) return body;
    final code = body is Json ? body['code'] as String? : null;
    if (response.statusCode == 401 && code == 'login_required' && sentToken == token) {
      onSignedOut?.call();
    }
    if (code == 'blocked' && sentToken != null && sentToken == token) onBlocked?.call();
    throw ApiException(
      code ?? 'server',
      code == null ? 'السيرفر مش بيرد صح. جرب تاني بعد شوية.' : (body! as Json)['message'] as String,
    );
  }

  Future<String> upload(Uint8List bytes) async {
    final request = http.MultipartRequest('POST', url('/files'))
      ..headers.addAll(authHeaders)
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'photo'));
    return ((await _read(request)) as Json)['id'] as String;
  }

  Future<List<T>> _list<T>(String path, T Function(Json) from) async => [
    for (final j in await send('GET', path) as List) from(j as Json),
  ];

  // Account
  Future<String?> startLogin(String phone) async =>
      ((await send('POST', '/auth/start', {'phone': phone})) as Json)['devCode'] as String?;
  Future<String> verifyLogin(String phone, String code) async =>
      ((await send('POST', '/auth/verify', {'phone': phone, 'code': code})) as Json)['token'] as String;
  Future<Me> me() async => Me.from(await send('GET', '/me') as Json);
  Future<Me> rename(String name) async => Me.from(await send('PATCH', '/me', {'name': name}) as Json);
  Future<void> logout() => send('POST', '/auth/logout');
  Future<void> deleteAccount() => send('DELETE', '/me');
  Future<List<Notice>> notices() => _list('/notifications', Notice.from);
  Future<int> unreadNotices() async => ((await send('GET', '/notifications/unread')) as Json)['count'] as int;
  Future<void> sawNotices(int newest) => send('POST', '/notifications/seen', {'id': newest});

  /// The support team's WhatsApp number, if there is one.
  Future<String?> support() async => ((await send('GET', '/support')) as Json)['whatsapp'] as String?;

  // Shipments
  Future<List<ShipmentSummary>> shipments() => _list('/shipments', ShipmentSummary.from);
  Future<Shipment> shipment(int id) async => Shipment.from(await send('GET', '/shipments/$id') as Json);
  Future<Shipment> create(Json draft) async => Shipment.from(await send('POST', '/shipments', draft) as Json);
  Future<void> answer(int id, {required bool accept}) =>
      send('POST', '/shipments/$id/answer', {'accept': accept});
  Future<List<Offer>> offers(int id) => _list('/shipments/$id/offers', Offer.from);
  Future<void> choose(int id, Offer offer) =>
      send('POST', '/shipments/$id/choose', {'offerId': offer.id, 'price': offer.price.piastres});
  Future<({String url, Money amount})> pay(int id) async {
    return _page(await send('POST', '/shipments/$id/pay') as Json);
  }

  ({String url, Money amount}) _page(Json j) => (url: j['url'] as String, amount: Money(j['amount'] as int));

  /// What moving from [from] to [to] usually costs, and the road distance.
  Future<({double km, Money suggested})> quote(Place from, Place to, VehicleKind vehicle) async {
    final j = await send(
      'GET',
      '/quote?fromLat=${from.lat}&fromLng=${from.lng}&toLat=${to.lat}&toLng=${to.lng}&vehicle=${vehicle.name}',
    ) as Json;
    return (km: (j['km'] as num).toDouble(), suggested: Money(j['suggested'] as int));
  }

  /// Offers carriers more, while the shipment is open.
  Future<void> raise(int id, Money askedFee) =>
      send('POST', '/shipments/$id/raise', {'askedFee': askedFee.piastres});

  Future<void> payFromWallet(int id) => send('POST', '/shipments/$id/pay-from-wallet');

  Future<String> code(int id, {bool renew = false}) async =>
      ((await send(renew ? 'POST' : 'GET', '/shipments/$id/code')) as Json)['code'] as String;

  /// Refused if the shipment moved on from [seen], because cancelling may cost something else now.
  Future<void> cancel(int id, ShipmentStatus seen) => send('POST', '/shipments/$id/cancel?seen=${seen.code}');
  Future<void> refuse(
    int id, {
    required bool goodsAreFine,
    required String reason,
    List<String> photos = const [],
  }) => send('POST', '/shipments/$id/refuse', {
    'goodsAreFine': goodsAreFine,
    'reason': reason,
    'photos': photos,
  });
  Future<void> dispute(int id, String reason, List<String> photos) =>
      send('POST', '/shipments/$id/dispute', {'reason': reason, 'photos': photos});
  Future<void> rate(int id, {required int to, required int stars}) =>
      send('POST', '/shipments/$id/ratings', {'to': to, 'stars': stars});

  // Messages
  ({bool open, List<Message> messages}) _chat(Json j) =>
      (open: j['open'] as bool, messages: [for (final m in j['messages'] as List) Message.from(m as Json)]);

  /// Reading them marks them read.
  Future<({bool open, List<Message> messages})> messages(int id) async =>
      _chat(await send('GET', '/shipments/$id/messages') as Json);
  Future<({bool open, List<Message> messages})> sendMessage(int id, String text) async =>
      _chat(await send('POST', '/shipments/$id/messages', {'text': text}) as Json);

  // Carrying
  Future<CarrierAccount> carrier() async => CarrierAccount.from(await send('GET', '/carrier') as Json);
  Future<void> applyAsCarrier({required String idFront, required String idBack, required String selfie}) =>
      send('POST', '/carrier', {'idFront': idFront, 'idBack': idBack, 'selfie': selfie});
  Future<void> addVehicle({required VehicleKind kind, required String plate, required String licence}) =>
      send('POST', '/carrier/vehicles', {'kind': kind.name, 'plate': plate, 'licence': licence});
  Future<List<ShipmentSummary>> nearby(double lat, double lng, {int km = 50}) =>
      _list('/shipments/nearby?lat=$lat&lng=$lng&km=$km', ShipmentSummary.from);
  Future<void> offer(int id, {required Money price, required int etaMinutes}) =>
      send('POST', '/shipments/$id/offers', {'price': price.piastres, 'etaMinutes': etaMinutes});
  Future<void> withdrawOffer(int id) => send('DELETE', '/shipments/$id/offers');
  Future<void> head(int id) => send('POST', '/shipments/$id/head');
  Future<void> pickUp(int id, {required String code, required String photo}) =>
      send('POST', '/shipments/$id/pickup', {'code': code, 'photo': photo});
  Future<void> arrive(int id) => send('POST', '/shipments/$id/arrive');
  Future<void> deliver(int id, String code) => send('POST', '/shipments/$id/deliver', {'code': code});
  Future<void> confirmReturn(int id, String code) => send('POST', '/shipments/$id/returned', {'code': code});

  /// Shows where I am to everyone I'm carrying for now. Returns how many shipments that is.
  Future<int> sendLocation(double lat, double lng) async =>
      ((await send('POST', '/carrier/location', {'lat': lat, 'lng': lng})) as Json)['active'] as int;

  // Wallet
  Future<Wallet> wallet() async => Wallet.from(await send('GET', '/wallet') as Json);

  /// Opens a page to pay what I owe.
  Future<({String url, Money amount})> payDebt() async =>
      _page(await send('POST', '/wallet/pay-debt') as Json);

  /// Sends the code a withdrawal needs. Only a development server returns it.
  Future<String?> withdrawCode() async =>
      ((await send('POST', '/wallet/code')) as Json)['devCode'] as String?;
  Future<void> withdraw({
    required String key,
    required Money amount,
    required PayoutMethod method,
    required String number,
    required String code,
    String? holder,
    String? bank,
  }) => send('POST', '/wallet/withdraw', {
    'key': key,
    'amount': amount.piastres,
    'method': method.code,
    'number': number,
    'code': code,
    'holder': ?holder,
    'bank': ?bank,
  });
}
