import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;

/// Egyptian pounds kept as whole piastres, so sums never pick up fractions.
@immutable
class Money {
  const Money(this.piastres);

  final int piastres;

  /// Reads what a person typed, in Arabic or Latin digits. Null if it isn't an amount.
  static Money? parse(String typed) {
    final text = latinDigits(typed.trim()).replaceAll('٫', '.').replaceAll(RegExp('[,٬ ]'), '');
    final match = RegExp(r'^(\d{1,8})(?:\.(\d{1,2}))?$').firstMatch(text);
    if (match == null) return null;
    final rest = (match[2] ?? '').padRight(2, '0');
    return Money(int.parse(match[1]!) * 100 + int.parse(rest));
  }

  /// As it would be typed into a field.
  String get typed {
    final rest = piastres % 100;
    return '${piastres ~/ 100}${rest == 0 ? '' : '.${rest.toString().padLeft(2, '0')}'}';
  }

  String get label {
    final pounds = (piastres.abs() ~/ 100).toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (m) => '${m[1]},',
    );
    final rest = piastres.abs() % 100;
    final sign = piastres < 0 ? '-' : '';
    // The mark keeps a minus sign on the left of the number inside Arabic text.
    return '\u200E$sign$pounds${rest == 0 ? '' : '.${rest.toString().padLeft(2, '0')}'}\u200E جنيه';
  }

  @override
  bool operator ==(Object other) => other is Money && other.piastres == piastres;
  @override
  int get hashCode => piastres.hashCode;
  @override
  String toString() => label;
}

String latinDigits(String text) =>
    text.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}');

enum Tone { calm, held, good, bad }

enum ShipmentStatus {
  awaitingApproval('awaiting_approval', 'مستنية موافقة', Tone.calm),
  open('open', 'بتستقبل عروض', Tone.calm),
  awaitingPayment('awaiting_payment', 'مستنية الدفع', Tone.held),
  funded('funded', 'الفلوس محجوزة', Tone.held),
  headingToPickup('heading_to_pickup', 'الناقل رايح يستلم', Tone.calm),
  inTransit('in_transit', 'في الطريق', Tone.calm),
  atReceiver('at_receiver', 'الناقل وصل', Tone.held),
  returning('returning', 'راجعة للبايع', Tone.held),
  disputed('disputed', 'بلاغ تحت المراجعة', Tone.bad),
  delivered('delivered', 'اتسلمت', Tone.good),
  returned('returned', 'رجعت للبايع', Tone.calm),
  resolved('resolved', 'البلاغ اتقفل', Tone.calm),
  cancelled('cancelled', 'اتلغت', Tone.bad),
  expired('expired', 'انتهت مدتها', Tone.calm);

  const ShipmentStatus(this.code, this.label, this.tone);
  final String code;
  final String label;
  final Tone tone;

  static ShipmentStatus of(String code) => values.firstWhere((s) => s.code == code);

  /// The carrier is on the job: the others see where they are.
  bool get isTracked => const {headingToPickup, inTransit, atReceiver, returning}.contains(this);
  bool get isFinished => const {delivered, returned, resolved, cancelled, expired}.contains(this);
}

enum FeePayer {
  buyer('المستلم'),
  seller('المرسل'),
  split('بالنص');

  const FeePayer(this.label);
  final String label;
}

enum VehicleKind {
  motorcycle('موتوسيكل', 'لحد 20 كيلو'),
  car('عربية ملاكي', 'لحد 100 كيلو'),
  suzuki('سوزوكي', 'لحد 500 كيلو'),
  pickup('ربع نقل', 'لحد طن ونص'),
  jumbo('جامبو', 'لحد 5 طن'),
  truck('نقل كبير', 'لحد 10 طن'),
  trailer('تريلا', 'أكتر من 10 طن');

  const VehicleKind(this.label, this.hint);
  final String label;
  final String hint;
}

enum GoodsCategory {
  parcel('طرد'),
  furniture('عفش'),
  goods('بضاعة'),
  building('مواد بناء'),
  food('أكل وخضار'),
  other('حاجة تانية');

  const GoodsCategory(this.label);
  final String label;
}

/// How a withdrawal is received.
enum PayoutMethod {
  vodafone('vodafone', 'فودافون كاش'),
  etisalat('etisalat', 'اتصالات كاش'),
  orange('orange', 'أورنج كاش'),
  bankWallet('bank_wallet', 'محفظة بنك'),
  bank('instant_bank', 'حساب بنكي');

  const PayoutMethod(this.code, this.label);
  final String code;
  final String label;

  bool get isBank => this == bank;
  bool get needsHolder => this == bank || this == bankWallet;
}

/// Paymob's codes for the banks it can send to.
const banks = {
  'NBE': 'البنك الأهلي المصري',
  'MISR': 'بنك مصر',
  'CIB': 'البنك التجاري الدولي CIB',
  'QNB': 'بنك قطر الوطني QNB',
  'BDC': 'بنك القاهرة',
  'BOA': 'بنك الإسكندرية',
  'POST': 'البريد المصري',
  'AAIB': 'البنك العربي الأفريقي',
  'ADIB': 'مصرف أبوظبي الإسلامي',
  'ADCB': 'بنك أبوظبي التجاري',
  'FAB': 'بنك أبوظبي الأول',
  'FAIB': 'بنك فيصل الإسلامي',
  'ABRK': 'بنك البركة',
  'ARAB': 'البنك العربي',
  'ABE': 'البنك الزراعي المصري',
  'ABK': 'البنك الأهلي الكويتي',
  'NBK': 'بنك الكويت الوطني',
  'CAE': 'كريدي أجريكول',
  'HSBC': 'HSBC',
  'ENBD': 'الإمارات دبي الوطني',
  'MASH': 'بنك المشرق',
  'EGB': 'البنك المصري الخليجي',
  'EBE': 'البنك المصري لتنمية الصادرات',
  'EALB': 'البنك العقاري المصري العربي',
  'HDB': 'بنك التعمير والإسكان',
  'IDBD': 'بنك التنمية الصناعية',
  'SCB': 'بنك قناة السويس',
  'SAIB': 'بنك saib',
  'UB': 'المصرف المتحد',
  'MIDBANK': 'ميد بنك',
  'NSB': 'بنك ناصر الاجتماعي',
  'CITIBANK': 'سيتي بنك',
};

enum Role { buyer, seller, carrier }

T _pick<T extends Enum>(List<T> values, Object? name) => values.firstWhere((v) => v.name == name);
DateTime? _time(Object? value) => value == null ? null : DateTime.parse(value as String).toLocal();
Money? _money(Object? value) => value == null ? null : Money(value as int);

@immutable
class Me {
  Me.from(Json j)
    : id = j['id'] as int,
      phone = j['phone'] as String,
      name = j['name'] as String,
      role = j['role'] as String;

  final int id;
  final String phone;
  final String name;
  final String role;

  bool get isStaff => role != 'user';
  bool get isAdmin => role == 'admin';
}

@immutable
class Place {
  const Place({required this.lat, required this.lng, required this.address});
  Place.from(Json j)
    : lat = (j['lat'] as num).toDouble(),
      lng = (j['lng'] as num).toDouble(),
      address = j['address'] as String;

  final double lat;
  final double lng;
  final String address;

  Json toJson() => {'lat': lat, 'lng': lng, 'address': address};
}

/// What any carrier may see.
@immutable
class ShipmentSummary {
  ShipmentSummary.from(Json j)
    : id = j['id'] as int,
      status = ShipmentStatus.of(j['status'] as String),
      description = j['description'] as String,
      category = _pick(GoodsCategory.values, j['category']),
      weightKg = j['weightKg'] as int,
      vehicle = _pick(VehicleKind.values, j['vehicleKind']),
      goodsPrice = Money(j['goodsPrice'] as int),
      askedFee = Money(j['askedFee'] as int),
      feePayer = _pick(FeePayer.values, j['feePayer']),
      pickup = Place.from(j['pickup'] as Json),
      dropoff = Place.from(j['dropoff'] as Json),
      createdAt = _time(j['createdAt'])!,
      myRoles = {for (final r in j['myRoles'] as List? ?? const []) _pick(Role.values, r)},
      metres = j['metres'] as int?,
      myPrice = _money(j['myPrice']);

  final int id;
  final ShipmentStatus status;
  final String description;
  final GoodsCategory category;
  final int weightKg;
  final VehicleKind vehicle;
  final Money goodsPrice;
  final Money askedFee;
  final FeePayer feePayer;
  final Place pickup;
  final Place dropoff;
  final DateTime createdAt;
  final Set<Role> myRoles;

  /// Only in the nearby list: distance to the pickup.
  final int? metres;

  /// My offer, while the shipment is open and I made one.
  final Money? myPrice;

  bool get isSale => goodsPrice.piastres > 0;
}

@immutable
class Party {
  Party.from(Json j)
    : id = j['id'] as int,
      name = (j['name'] as String).isEmpty ? 'مستخدم' : j['name'] as String,
      phone = j['phone'] as String?;

  final int id;
  final String name;

  /// Hidden until the money is held.
  final String? phone;
}

@immutable
class DealMoney {
  DealMoney.from(Json j)
    : fee = Money(j['fee'] as int),
      buyerTotal = Money(j['buyerTotal'] as int),
      sellerGets = Money(j['sellerGets'] as int),
      carrierGets = Money(j['carrierGets'] as int),
      commission = Money(j['commission'] as int),
      cancelFee = Money(j['cancelFee'] as int),
      serviceFee = Money(j['serviceFee'] as int),
      paidFromWallet = j['paidFrom'] == 'wallet';

  final Money fee;
  final Money buyerTotal;
  final Money sellerGets;
  final Money carrierGets;
  final Money commission;
  final Money cancelFee;

  /// What paying online adds. The buyer's own balance pays without it.
  final Money serviceFee;
  final bool paidFromWallet;

  Money get cardTotal => Money(buyerTotal.piastres + serviceFee.piastres);
}

@immutable
class ShipmentEvent {
  ShipmentEvent.from(Json j)
    : to = ShipmentStatus.of(j['to'] as String),
      note = j['note'] as String?,
      at = _time(j['at'])!;

  final ShipmentStatus to;
  final String? note;
  final DateTime at;
}

/// A problem someone reported, with their photos of it.
@immutable
class Report {
  Report.from(Json j)
    : reason = j['reason'] as String,
      openedBy = j['openedBy'] as int?,
      photos = (j['photos'] as List).cast<String>(),
      at = _time(j['at'])!;

  final String reason;

  /// Null when the system opened it because time ran out.
  final int? openedBy;
  final List<String> photos;
  final DateTime at;
}

@immutable
class Shipment extends ShipmentSummary {
  Shipment.from(super.j)
    : photos = (j['photos'] as List).cast<String>(),
      needsMyApproval = j['needsMyApproval'] as bool? ?? false,
      unreadMessages = j['unreadMessages'] as int? ?? 0,
      chatOpen = j['chatOpen'] as bool? ?? false,
      ratedByMe = {...(j['ratedByMe'] as List? ?? const []).cast<int>()},
      buyer = _party(j['buyer']),
      seller = _party(j['seller']),
      carrier = _party(j['carrier']),
      money = j['money'] == null ? null : DealMoney.from(j['money'] as Json),
      payBefore = _time(j['payBefore']),
      deliverBefore = _time(j['deliverBefore']),
      carrierDueAt = _time(j['carrierDueAt']),
      carrierIsLate = j['carrierIsLate'] as bool? ?? false,
      pickupPhoto = j['pickupPhoto'] as String?,
      carrierAt = j['carrierAt'] == null
          ? null
          : (
              lat: ((j['carrierAt'] as Json)['lat'] as num).toDouble(),
              lng: ((j['carrierAt'] as Json)['lng'] as num).toDouble(),
              at: _time((j['carrierAt'] as Json)['at'])!,
            ),
      reports = [for (final r in j['reports'] as List? ?? const []) Report.from(r as Json)],
      events = [for (final e in j['events'] as List? ?? const []) ShipmentEvent.from(e as Json)],
      super.from();

  static Party? _party(Object? j) => j == null ? null : Party.from(j as Json);

  final List<String> photos;
  final bool needsMyApproval;

  /// Messages from the others I haven't opened yet.
  final int unreadMessages;

  /// I can write to the others on it now.
  final bool chatOpen;

  /// People on this shipment I already rated.
  final Set<int> ratedByMe;
  final Party? buyer;
  final Party? seller;
  final Party? carrier;
  final DealMoney? money;
  final DateTime? payBefore;
  final DateTime? deliverBefore;

  /// When the carrier promised to be at the pickup.
  final DateTime? carrierDueAt;

  /// That time passed and they haven't set off: the buyer can cancel at no cost.
  final bool carrierIsLate;
  final String? pickupPhoto;
  final ({double lat, double lng, DateTime at})? carrierAt;
  final List<Report> reports;
  final List<ShipmentEvent> events;

  /// Paid, and still on the way.
  bool get payIsHeld => const {
    ShipmentStatus.funded,
    ShipmentStatus.headingToPickup,
    ShipmentStatus.inTransit,
    ShipmentStatus.atReceiver,
  }.contains(status);

  bool get iAmBuyer => myRoles.contains(Role.buyer);
  bool get iAmSeller => myRoles.contains(Role.seller);
  bool get iAmCarrier => myRoles.contains(Role.carrier);

  /// Whoever pays the fee picks the offer; when it is split, the buyer does.
  bool get iChoose => feePayer == FeePayer.seller ? iAmSeller : iAmBuyer;
}

@immutable
class Offer {
  Offer.from(Json j)
    : id = j['id'] as int,
      price = Money(j['price'] as int),
      etaMinutes = j['etaMinutes'] as int,
      carrierName = (j['carrierName'] as String).isEmpty ? 'ناقل' : j['carrierName'] as String,
      rating = (j['rating'] as num?)?.toDouble(),
      trips = j['trips'] as int;

  final int id;
  final Money price;
  final int etaMinutes;
  final String carrierName;
  final double? rating;
  final int trips;
}

enum ReviewStatus {
  none('مش متوثق', Tone.calm),
  pending('تحت المراجعة', Tone.held),
  approved('متوثق', Tone.good),
  rejected('مرفوض', Tone.bad),
  suspended('موقوف', Tone.bad);

  const ReviewStatus(this.label, this.tone);
  final String label;
  final Tone tone;
}

@immutable
class Vehicle {
  Vehicle.from(Json j)
    : id = j['id'] as int,
      kind = _pick(VehicleKind.values, j['kind']),
      plate = j['plate'] as String,
      status = _pick(ReviewStatus.values, j['status']),
      licence = j['licence'] as String?;

  final int id;
  final VehicleKind kind;
  final String plate;
  final ReviewStatus status;

  /// Only staff get the paper's file id.
  final String? licence;
}

@immutable
class CarrierAccount {
  CarrierAccount.from(Json j)
    : status = _pick(ReviewStatus.values, j['status']),
      note = j['note'] as String?,
      vehicles = [for (final v in j['vehicles'] as List) Vehicle.from(v as Json)];

  final ReviewStatus status;
  final String? note;
  final List<Vehicle> vehicles;

  bool get canWork =>
      status == ReviewStatus.approved && vehicles.any((v) => v.status == ReviewStatus.approved);
}

@immutable
class WalletLine {
  WalletLine.from(Json j)
    : amount = Money(j['amount'] as int),
      shipmentId = j['shipmentId'] as int?,
      ref = j['ref'] as String,
      at = _time(j['at'])!;

  final Money amount;
  final int? shipmentId;
  final String ref;
  final DateTime at;

  String get label => switch (ref.split(':')) {
    ['shipment', ...] => 'شحنة رقم $shipmentId',
    ['payment', _, 'back'] => 'زيادة راجعة لوسيلة الدفع',
    ['payment', ...] when shipmentId == null => 'سددت اللي عليك',
    ['payment', ...] => 'دفعت شحنة رقم $shipmentId',
    ['transfer', _, 'back'] => 'سحب مانجحش ورجع',
    _ => 'سحب من الرصيد',
  };
}

@immutable
class TransferLine {
  TransferLine.from(Json j)
    : isRefund = j['kind'] == 'refund',
      method = PayoutMethod.values.where((m) => m.code == j['method']).firstOrNull,
      amount = Money(j['amount'] as int),
      status = j['status'] as String,
      at = _time(j['at'])!;

  final bool isRefund;
  final PayoutMethod? method;
  final Money amount;
  final String status;
  final DateTime at;

  String get label => isRefund
      ? 'فلوس راجعة لنفس وسيلة الدفع'
      : method == null
      ? 'سحب'
      : 'سحب على ${method!.label}';

  // Staff deal with a refund that didn't go through; the user has nothing to do.
  String get statusLabel => switch (status) {
    'done' => 'وصل',
    'failed' => isRefund ? 'بنراجعه' : 'اترفض ورجع لرصيدك',
    _ => 'في الطريق',
  };
  Tone get tone => switch (status) {
    'done' => Tone.good,
    'failed' => isRefund ? Tone.held : Tone.bad,
    _ => Tone.held,
  };
}

@immutable
class Wallet {
  Wallet.from(Json j)
    : balance = Money(j['balance'] as int),
      held = Money(j['held'] as int),
      history = [for (final l in j['history'] as List) WalletLine.from(l as Json)],
      transfers = [for (final t in j['transfers'] as List) TransferLine.from(t as Json)];

  final Money balance;

  /// My share of shipments that aren't finished yet.
  final Money held;
  final List<WalletLine> history;
  final List<TransferLine> transfers;
}

@immutable
class Notice {
  Notice.from(Json j)
    : id = j['id'] as int,
      shipmentId = j['shipmentId'] as int?,
      text = j['text'] as String,
      at = _time(j['at'])!;

  final int id;
  final int? shipmentId;
  final String text;
  final DateTime at;
}

/// One message between the people on a shipment.
@immutable
class Message {
  Message.from(Json j)
    : id = j['id'] as int,
      from = j['from'] as int,
      name = (j['name'] as String).isEmpty ? 'مستخدم' : j['name'] as String,
      text = j['text'] as String,
      mine = j['mine'] as bool,
      at = _time(j['at'])!;

  final int id;
  final int from;
  final String name;
  final String text;
  final bool mine;
  final DateTime at;
}
