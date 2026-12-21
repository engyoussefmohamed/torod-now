import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart';
import 'map.dart';

enum ShipmentKind {
  send('أرسل طرد'),
  receive('أستلم طرد'),
  own('أنقل حاجتي');

  const ShipmentKind(this.title);
  final String title;
}

/// Three short steps: where, what, and the money.
class NewShipmentPage extends StatefulWidget {
  const NewShipmentPage(this.kind, {super.key});

  final ShipmentKind kind;

  @override
  State<NewShipmentPage> createState() => _NewShipmentPageState();
}

class _NewShipmentPageState extends State<NewShipmentPage> with ActionRunner {
  final _what = TextEditingController();
  final _weight = TextEditingController();
  final _price = TextEditingController();
  final _fee = TextEditingController();
  final _phone = TextEditingController();
  late final _fields = [_what, _weight, _price, _fee, _phone];

  int _step = 0;
  Place? _pickup;
  Place? _dropoff;
  GoodsCategory _category = GoodsCategory.parcel;
  VehicleKind _vehicle = VehicleKind.motorcycle;
  FeePayer _payer = FeePayer.buyer;

  /// Each photo with its id on the server once it is uploaded.
  final List<({Uint8List bytes, String id})> _photos = [];

  bool get _isSale => widget.kind != ShipmentKind.own;

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _pick({required bool pickup}) async {
    final place = await Navigator.push(
      context,
      MaterialPageRoute<Place>(
        builder: (_) => PlacePickerPage(
          title: pickup ? 'الاستلام منين؟' : 'التسليم فين؟',
          initial: pickup ? _pickup : _dropoff,
        ),
      ),
    );
    if (place != null && mounted) setState(() => pickup ? _pickup = place : _dropoff = place);
  }

  Future<void> _addPhoto({required bool camera}) => run(() async {
    final api = context.api;
    final bytes = await takePhoto(camera: camera);
    if (bytes == null) return;
    final id = await api.upload(bytes);
    if (mounted) setState(() => _photos.add((bytes: bytes, id: id)));
  });

  int? get _kilos {
    final kilos = int.tryParse(latinDigits(_weight.text.trim()));
    return kilos != null && kilos >= 1 && kilos <= 60000 ? kilos : null;
  }

  /// What is missing on the current step, in words.
  String? get _missing {
    switch (_step) {
      case 0:
        if (_pickup == null) return 'حدد مكان الاستلام.';
        if (_dropoff == null) return 'حدد مكان التسليم.';
      case 1:
        if (_what.text.trim().length < 3) return 'اكتب وصف الشحنة.';
        if (_kilos == null) return 'اكتب الوزن التقريبي بالكيلو.';
        if (_photos.isEmpty) return 'ضيف صورة واحدة على الأقل.';
      case 2:
        final fee = Money.parse(_fee.text);
        if (_isSale) {
          if ((Money.parse(_price.text)?.piastres ?? 0) <= 0) return 'اكتب تمن البضاعة.';
          if (latinDigits(_phone.text).replaceAll(RegExp(r'\D'), '').length < 10) {
            return 'اكتب رقم موبايل الطرف التاني.';
          }
        }
        if (fee == null || fee.piastres < 100) return 'اكتب السعر اللي تحب تدفعه في النقل.';
    }
    return null;
  }

  void _next() {
    final missing = _missing;
    if (missing != null) return say(missing);
    if (_step < 2) {
      setState(() => _step++);
    } else {
      _send();
    }
  }

  Future<void> _send() async {
    int? id;
    await run(() async {
      final made = await context.api.create({
        'role': widget.kind == ShipmentKind.receive ? 'buyer' : 'seller',
        if (_isSale) 'otherPhone': _phone.text,
        'pickup': _pickup!.toJson(),
        'dropoff': _dropoff!.toJson(),
        'description': _what.text.trim(),
        'category': _category.name,
        'weightKg': _kilos,
        'vehicleKind': _vehicle.name,
        'goodsPrice': _isSale ? Money.parse(_price.text)!.piastres : 0,
        'askedFee': Money.parse(_fee.text)!.piastres,
        'feePayer': _isSale ? _payer.name : 'buyer',
        'photos': [for (final p in _photos) p.id],
      });
      id = made.id;
    });
    if (id != null && mounted) Navigator.pop(context, id);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _step--);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.kind.title),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(4),
            child: LinearProgressIndicator(
              value: (_step + 1) / 3,
              backgroundColor: Brand.line,
              semanticsLabel: 'خطوة ${_step + 1} من 3',
            ),
          ),
        ),
        body: PageBody(
          key: ValueKey(_step),
          actions: [
            FilledButton(
              onPressed: busy ? null : _next,
              child: Text(switch (_step) {
                2 => _isSale ? 'ابعت للطرف التاني يوافق' : 'اطلب عروض أسعار',
                _ => 'التالي',
              }),
            ),
          ],
          children: switch (_step) {
            0 => _where(),
            1 => _goods(),
            _ => _money(),
          },
        ),
      ),
    );
  }

  Widget _title(String title, [String? more]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.headlineSmall?.bold),
      if (more != null) Text(more, style: Theme.of(context).textTheme.bodyLarge?.muted),
    ],
  );

  List<Widget> _where() {
    Widget place(String title, Place? value, {required bool pickup}) => Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        minTileHeight: 72,
        leading: Icon(pickup ? Icons.trip_origin : Icons.location_on, color: pickup ? Brand.navy : Brand.red),
        title: Text(title),
        subtitle: Text(value?.address ?? 'دوس عشان تحدد على الخريطة'),
        trailing: Icon(value == null ? Icons.add_location_alt_outlined : Icons.edit_outlined),
        onTap: () => _pick(pickup: pickup),
      ),
    );
    return [
      _title('من فين لفين؟'),
      place('مكان الاستلام', _pickup, pickup: true),
      place('مكان التسليم', _dropoff, pickup: false),
    ];
  }

  Widget _choices<T>(List<T> values, T chosen, String Function(T) label, ValueChanged<T> pick) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final v in values)
        ChoiceChip(label: Text(label(v)), selected: v == chosen, onSelected: (_) => setState(() => pick(v))),
    ],
  );

  List<Widget> _goods() {
    final heading = Theme.of(context).textTheme.titleMedium?.bold;
    return [
      _title('هتنقل إيه؟', 'الوصف والصور الواضحة بتجيب أسعار أحسن.'),
      TextField(
        controller: _what,
        maxLength: 300,
        decoration: const InputDecoration(
          labelText: 'وصف الشحنة',
          hintText: 'مثلًا: تلاجة 12 قدم',
          counterText: '',
        ),
      ),
      Text('النوع', style: heading),
      _choices(GoodsCategory.values, _category, (c) => c.label, (c) => _category = c),
      TextField(
        controller: _weight,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'الوزن التقريبي', suffixText: 'كيلو'),
      ),
      Text('محتاج عربية إيه؟', style: heading),
      _choices(VehicleKind.values, _vehicle, (v) => v.label, (v) => _vehicle = v),
      Text(_vehicle.hint, style: Theme.of(context).textTheme.bodyMedium?.muted),
      Text('صور الشحنة', style: heading),
      if (_photos.isNotEmpty)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final photo in _photos)
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(photo.bytes, width: 96, height: 96, fit: BoxFit.cover),
                  ),
                  PositionedDirectional(
                    top: 0,
                    end: 0,
                    child: IconButton.filled(
                      tooltip: 'شيل الصورة',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => _photos.remove(photo)),
                    ),
                  ),
                ],
              ),
          ],
        ),
      if (_photos.length < 8)
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: busy ? null : () => _addPhoto(camera: true),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('صوّر'),
              ),
            ),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: busy ? null : () => _addPhoto(camera: false),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('من الصور'),
              ),
            ),
          ],
        ),
    ];
  }

  Widget _amount(TextEditingController field, String label, {String? helper}) => TextField(
    controller: field,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [LengthLimitingTextInputFormatter(12)],
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(labelText: label, suffixText: 'جنيه', helperText: helper, helperMaxLines: 2),
  );

  List<Widget> _money() {
    if (!_isSale) {
      return [
        _title('تحب تدفع كام في النقل؟', 'ده سعر مبدئي. الناقلين ممكن يقبلوه أو يبعتوا سعر تاني.'),
        _amount(_fee, 'سعر النقل المقترح'),
      ];
    }
    final receiving = widget.kind == ShipmentKind.receive;
    final price = Money.parse(_price.text);
    final fee = Money.parse(_fee.text);
    return [
      _title('الفلوس', 'المشتري بيدفع مقدم، والمبلغ بيتحجز لحد ما يستلم.'),
      _amount(_price, 'تمن البضاعة'),
      TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: receiving ? 'موبايل البايع' : 'موبايل المشتري'),
      ),
      _amount(_fee, 'سعر النقل المقترح', helper: 'الناقلين ممكن يقبلوه أو يبعتوا سعر تاني.'),
      Text('مين يدفع النقل؟', style: Theme.of(context).textTheme.titleMedium?.bold),
      SegmentedButton<FeePayer>(
        segments: [for (final p in FeePayer.values) ButtonSegment(value: p, label: Text(p.label))],
        selected: {_payer},
        showSelectedIcon: false,
        onSelectionChanged: (p) => setState(() => _payer = p.single),
      ),
      if (price != null && fee != null)
        SectionCard(
          title: 'لو النقل طلع بالسعر ده',
          children: [
            InfoRow('المشتري هيدفع', Money(price.piastres + fee.piastres - _sellerShare(fee)).label),
            InfoRow('البايع هياخد', Money(price.piastres - _sellerShare(fee)).label),
          ],
        ),
    ];
  }

  int _sellerShare(Money fee) => switch (_payer) {
    FeePayer.buyer => 0,
    FeePayer.seller => fee.piastres,
    FeePayer.split => fee.piastres ~/ 2,
  };
}
