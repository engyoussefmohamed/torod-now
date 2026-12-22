import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

/// The price we suggest for this trip, with a button to use it. Says so when
/// the typed price is well under it, since few carriers will answer that.
class QuoteNote extends StatefulWidget {
  const QuoteNote({
    required this.from,
    required this.to,
    required this.vehicle,
    required this.price,
    this.onUse,
    this.onLoaded,
    this.carrier = false,
    super.key,
  });

  final Place from;
  final Place to;
  final VehicleKind vehicle;

  /// The field holding the price being asked or offered.
  final TextEditingController price;

  /// Puts the suggestion into the field. Hidden when null.
  final ValueChanged<Money>? onUse;
  final ValueChanged<Money>? onLoaded;

  /// Worded for a carrier making an offer.
  final bool carrier;

  @override
  State<QuoteNote> createState() => _QuoteNoteState();
}

class _QuoteNoteState extends State<QuoteNote> {
  ({double km, Money suggested})? _quote;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(QuoteNote old) {
    super.didUpdateWidget(old);
    if (old.vehicle != widget.vehicle || old.from != widget.from || old.to != widget.to) _load();
  }

  Future<void> _load() async {
    try {
      final quote = await context.api.quote(widget.from, widget.to, widget.vehicle);
      if (!mounted) return;
      setState(() => _quote = quote);
      widget.onLoaded?.call(quote.suggested);
    } on ApiException {
      // Only a help: the page works without it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final quote = _quote;
    if (quote == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: widget.price,
      builder: (context, _) {
        final typed = Money.parse(widget.price.text);
        final same = typed == quote.suggested;
        final low = typed != null && typed.piastres < quote.suggested.piastres * 0.8;
        // A node of its own, so it never joins the price field's label.
        return Semantics(
          container: true,
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            decoration: BoxDecoration(
              color: low ? Brand.held.$2 : Brand.good.$2,
              borderRadius: BorderRadius.circular(Brand.radius),
            ),
            child: Row(
              spacing: 12,
              children: [
                Icon(
                  low ? Icons.trending_down_rounded : Icons.lightbulb_outline_rounded,
                  color: low ? Brand.held.$1 : Brand.good.$1,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.carrier ? 'السعر المعتاد' : 'السعر المناسب'} ${quote.suggested.label}',
                        style: text.titleSmall?.bold.copyWith(color: low ? Brand.held.$1 : Brand.good.$1),
                      ),
                      Text(
                        low
                            ? (widget.carrier
                                  ? 'سعرك أقل من المعتاد للمسافة دي.'
                                  : 'سعرك أقل من المعتاد، العروض ممكن تتأخر.')
                            : (quote.km < 1
                                  ? 'مسافة أقل من كيلو بـ${widget.vehicle.label}.'
                                  : 'حوالي ${quote.km.toStringAsFixed(1)} كم بـ${widget.vehicle.label}.'),
                        style: text.bodySmall?.copyWith(color: low ? Brand.held.$1 : Brand.good.$1),
                      ),
                    ],
                  ),
                ),
                if (widget.onUse != null && !same)
                  TextButton(onPressed: () => widget.onUse!(quote.suggested), child: const Text('استخدمه')),
              ],
            ),
          ),
        );
      },
    );
  }
}
