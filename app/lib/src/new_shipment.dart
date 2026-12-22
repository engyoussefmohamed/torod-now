import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart';
import 'icons.dart';
import 'map.dart';
import 'quote.dart';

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
            preferredSize: const Size.fromHeight(36),
            child: Semantics(
              label: 'خطوة ${_step + 1} من 3',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: Row(
                  spacing: 6,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 250),
                          height: 6,
                          decoration: BoxDecoration(
                            color: i <= _step ? Brand.navy : Brand.line,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    const SizedBox(width: 6),
                    Text('${_step + 1} من 3', style: Theme.of(context).textTheme.labelLarge?.bold.muted),
                  ],
                ),
              ),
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
    spacing: 4,
    children: [
      Text(title, style: Theme.of(context).textTheme.headlineSmall),
      if (more != null) Text(more, style: Theme.of(context).textTheme.bodyLarge?.muted),
    ],
  );

  Widget _heading(String text) => Text(text, style: Theme.of(context).textTheme.titleMedium?.bold);

  List<Widget> _where() {
    final text = Theme.of(context).textTheme;
    Widget place(String title, Place? value, {required bool pickup}) => MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: () => _pick(pickup: pickup),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(
              spacing: 14,
              children: [
                pickup
                    ? Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Brand.navy, width: 5),
                        ),
                      )
                    : const Icon(Icons.location_on_rounded, color: Brand.red, size: 22),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(title, style: text.bodySmall?.muted),
                      Text(
                        value?.address ?? 'دوس عشان تحدد على الخريطة',
                        style: value == null
                            ? text.bodyLarge?.copyWith(color: Brand.muted)
                            : text.bodyLarge?.bold,
                      ),
                    ],
                  ),
                ),
                Icon(
                  value == null ? Icons.add_location_alt_outlined : Icons.edit_outlined,
                  color: Brand.navy,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return [
      _title('من فين لفين؟', 'حدد المكانين على الخريطة واكتب العنوان بالتفصيل.'),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            place('مكان الاستلام', _pickup, pickup: true),
            const Divider(indent: 48),
            place('مكان التسليم', _dropoff, pickup: false),
          ],
        ),
      ),
      if (_pickup != null && _dropoff != null)
        const NoteBox(
          'تمام. الناقلين القريبين من مكان الاستلام هيشوفوا شحنتك.',
          tone: Tone.good,
          icon: Icons.check_circle_outline_rounded,
        ),
    ];
  }

  /// Choices as tiles, three to a row.
  Widget _tiles<T>(
    List<T> values,
    T chosen,
    String Function(T) label,
    IconData Function(T) icon,
    ValueChanged<T> pick, {
    String Function(T)? hint,
  }) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - 16) / 3;
      final text = Theme.of(context).textTheme;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final v in values)
            SizedBox(
              width: width,
              child: MergeSemantics(
                child: Semantics(
                  selected: v == chosen,
                  button: true,
                  child: Material(
                    color: v == chosen ? Brand.navy : Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Brand.radius),
                      side: BorderSide(color: v == chosen ? Brand.navy : Brand.line, width: 1.5),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => setState(() => pick(v)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                        child: Column(
                          spacing: 4,
                          children: [
                            Icon(icon(v), color: v == chosen ? Colors.white : Brand.navy),
                            Text(
                              label(v),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.bold.copyWith(
                                color: v == chosen ? Colors.white : Brand.navy,
                              ),
                            ),
                            if (hint != null)
                              Text(
                                hint(v),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.labelSmall?.copyWith(
                                  color: v == chosen ? Colors.white70 : Brand.muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  List<Widget> _goods() {
    return [
      _title('هتنقل إيه؟', 'الوصف والصور الواضحة بتجيب أسعار أحسن.'),
      TextField(
        controller: _what,
        maxLength: 300,
        decoration: const InputDecoration(
          labelText: 'وصف الشحنة',
          hintText: 'مثلًا: تلاجة 12 قدم',
          prefixIcon: Icon(Icons.edit_note_rounded),
          counterText: '',
        ),
      ),
      _heading('النوع'),
      _tiles(GoodsCategory.values, _category, (c) => c.label, (c) => c.icon, (c) => _category = c),
      TextField(
        controller: _weight,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: 'الوزن التقريبي',
          suffixText: 'كيلو',
          prefixIcon: Icon(Icons.scale_outlined),
        ),
      ),
      _heading('محتاج عربية إيه؟'),
      _tiles(
        VehicleKind.values,
        _vehicle,
        (v) => v.label,
        (v) => v.icon,
        (v) => _vehicle = v,
        hint: (v) => v.hint,
      ),
      _heading('صور الشحنة'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final photo in _photos)
            PhotoThumb(photo.bytes, onRemove: () => setState(() => _photos.remove(photo))),
        ],
      ),
      if (_photos.length < 8)
        Row(
          spacing: 10,
          children: [
            Expanded(
              child: AddPhotoTile(
                icon: Icons.photo_camera_outlined,
                label: 'صوّر',
                onTap: busy ? null : () => _addPhoto(camera: true),
              ),
            ),
            Expanded(
              child: AddPhotoTile(
                icon: Icons.photo_library_outlined,
                label: 'من الصور',
                onTap: busy ? null : () => _addPhoto(camera: false),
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
    decoration: InputDecoration(
      labelText: label,
      suffixText: 'جنيه',
      helperText: helper,
      helperMaxLines: 2,
      prefixIcon: const Icon(Icons.sell_outlined),
    ),
  );

  void _setFee(Money fee) => setState(() => _fee.text = fee.typed);

  Widget _feeField({String? helper}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      PriceStepper(
        controller: _fee,
        label: 'سعر النقل المقترح',
        helper: helper,
        onChanged: () => setState(() {}),
      ),
      QuoteNote(
        from: _pickup!,
        to: _dropoff!,
        vehicle: _vehicle,
        price: _fee,
        onUse: _setFee,
        // Starts from the usual price when nothing was typed yet.
        onLoaded: (suggested) {
          if (_fee.text.trim().isEmpty) _setFee(suggested);
        },
      ),
    ],
  );

  List<Widget> _money() {
    if (!_isSale) {
      return [
        _title('تحب تدفع كام في النقل؟', 'ده سعر مبدئي. الناقلين ممكن يقبلوه أو يبعتوا سعر تاني.'),
        _feeField(),
      ];
    }
    final receiving = widget.kind == ShipmentKind.receive;
    final price = Money.parse(_price.text);
    final fee = Money.parse(_fee.text);
    final text = Theme.of(context).textTheme;
    return [
      _title('الفلوس', 'المشتري بيدفع مقدم، والمبلغ بيتحجز لحد ما يستلم.'),
      _amount(_price, 'تمن البضاعة'),
      TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: receiving ? 'موبايل البايع' : 'موبايل المشتري',
          prefixIcon: const Icon(Icons.phone_iphone_rounded),
        ),
      ),
      _feeField(helper: 'الناقلين ممكن يقبلوه أو يبعتوا سعر تاني.'),
      _heading('مين يدفع النقل؟'),
      SegmentedButton<FeePayer>(
        segments: [for (final p in FeePayer.values) ButtonSegment(value: p, label: Text(p.label))],
        selected: {_payer},
        showSelectedIcon: false,
        onSelectionChanged: (p) => setState(() => _payer = p.single),
      ),
      if (price != null && fee != null)
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Brand.calm.$2,
            borderRadius: BorderRadius.circular(Brand.radius + 4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                spacing: 8,
                children: [
                  const Icon(Icons.receipt_long_outlined, color: Brand.navy),
                  Text('لو النقل طلع بالسعر ده', style: text.titleMedium?.bold),
                ],
              ),
              InfoRow('المشتري هيدفع', Money(price.piastres + fee.piastres - _sellerShare(fee)).label),
              const Divider(color: Color(0xFFC9D3E6)),
              InfoRow('البايع هياخد', Money(price.piastres - _sellerShare(fee)).label, strong: true),
            ],
          ),
        ),
    ];
  }

  int _sellerShare(Money fee) => switch (_payer) {
    FeePayer.buyer => 0,
    FeePayer.seller => fee.piastres,
    FeePayer.split => fee.piastres ~/ 2,
  };
}
