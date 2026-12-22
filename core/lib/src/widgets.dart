import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'models.dart';
import 'session.dart';
import 'theme.dart';

(Color, Color) toneColors(Tone tone) => switch (tone) {
  Tone.calm => Brand.calm,
  Tone.held => Brand.held,
  Tone.good => Brand.good,
  Tone.bad => Brand.bad,
};

/// Scrolling content with the main actions pinned at the bottom, in easy reach.
class PageBody extends StatelessWidget {
  const PageBody({required this.children, this.actions = const [], this.onRefresh, super.key});

  final List<Widget> children;
  final List<Widget> actions;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    Widget list = ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: children.length,
      separatorBuilder: (_, _) => const SizedBox(height: 16),
      itemBuilder: (_, index) => children[index],
    );
    if (onRefresh != null) list = RefreshIndicator(onRefresh: onRefresh!, child: list);
    return SafeArea(
      child: Column(
        children: [
          Expanded(child: list),
          if (actions.isNotEmpty) ActionBar(actions),
        ],
      ),
    );
  }
}

/// The main actions of a page, pinned at the bottom.
class ActionBar extends StatelessWidget {
  const ActionBar(this.actions, {super.key});

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(color: Colors.white, boxShadow: Brand.liftUp),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(spacing: 8, children: actions),
    ),
  );
}

class SectionCard extends StatelessWidget {
  const SectionCard({required this.children, this.title, this.icon, super.key});

  final String? title;
  final IconData? icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            if (title != null)
              Row(
                spacing: 10,
                children: [
                  if (icon != null) IconBadge(icon!, size: 34),
                  Expanded(child: Text(title!, style: Theme.of(context).textTheme.titleMedium?.bold)),
                ],
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

extension BoldText on TextStyle {
  TextStyle get bold => copyWith(fontWeight: FontWeight.w700);
  TextStyle get muted => copyWith(color: Brand.muted);
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {this.strong = false, super.key});

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text(label, style: (strong ? text.bodyLarge : text.bodyMedium)?.muted),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: (strong ? text.titleLarge : text.bodyLarge)?.copyWith(
              fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// An icon in a soft tinted square, the way list rows and cards lead.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {this.tone = Tone.calm, this.size = 40, this.round = false, super.key});

  final IconData icon;
  final Tone tone;
  final double size;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final (ink, ground) = toneColors(tone);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: ground,
        shape: round ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: round ? null : BorderRadius.circular(size * 0.3),
      ),
      child: Icon(icon, color: ink, size: size * 0.55),
    );
  }
}

class ToneChip extends StatelessWidget {
  const ToneChip(this.label, this.tone, {this.icon, super.key});

  final String label;
  final Tone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (ink, ground) = toneColors(tone);
    return DecoratedBox(
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (icon != null) Icon(icon, size: 15, color: ink),
            Text(
              label,
              style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// One thing the user should know right now.
class NoteBox extends StatelessWidget {
  const NoteBox(this.text, {this.title, this.tone = Tone.calm, this.icon, super.key});

  final String? title;
  final String text;
  final Tone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (ink, ground) = toneColors(tone);
    final style = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(Brand.radius)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (icon != null) Icon(icon, color: ink, size: 22),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  if (title != null) Text(title!, style: style.titleMedium?.bold.copyWith(color: ink)),
                  Text(text, style: style.bodyMedium?.copyWith(color: ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where a shipment stands and what happens next, at the top of its page.
class StatusHeader extends StatelessWidget {
  const StatusHeader({
    required this.title,
    required this.text,
    required this.tone,
    required this.icon,
    this.label,
    super.key,
  });

  final String title;
  final String text;
  final Tone tone;
  final IconData icon;

  /// The status in two or three words, shown small above the title.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final (ink, _) = toneColors(tone);
    final style = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          IconBadge(icon, tone: tone, size: 52, round: true),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                if (label != null)
                  Text(
                    label!,
                    style: style.labelLarge?.copyWith(color: ink, fontWeight: FontWeight.w700),
                  ),
                Text(title, style: style.headlineSmall?.copyWith(fontSize: 22)),
                Text(text, style: style.bodyMedium?.muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Paid, heading to pickup, on the way, delivered: like the ride stages of a taxi app.
class ProgressSteps extends StatelessWidget {
  const ProgressSteps(this.status, {super.key});

  final ShipmentStatus status;

  static const _names = ['اتدفع', 'رايح يستلم', 'في السكة', 'وصلت'];

  /// Null when the shipment isn't on this road.
  static int? stage(ShipmentStatus s) => switch (s) {
    ShipmentStatus.funded => 0,
    ShipmentStatus.headingToPickup => 1,
    ShipmentStatus.inTransit || ShipmentStatus.atReceiver => 2,
    ShipmentStatus.delivered => 3,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final at = stage(status);
    if (at == null) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.labelMedium;
    return Semantics(
      label: 'المرحلة ${at + 1} من 4: ${_names[at]}',
      excludeSemantics: true,
      child: Column(
        spacing: 6,
        children: [
          Row(
            spacing: 4,
            children: [
              for (var i = 0; i < 4; i++)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    height: 5,
                    decoration: BoxDecoration(
                      color: i <= at
                          ? (status == ShipmentStatus.delivered ? Brand.good.$1 : Brand.navy)
                          : Brand.line,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
            ],
          ),
          Row(
            children: [
              for (var i = 0; i < 4; i++)
                Expanded(
                  child: Text(
                    _names[i],
                    textAlign: TextAlign.center,
                    style: style?.copyWith(
                      color: i <= at ? Brand.navy : Brand.muted,
                      fontWeight: i == at ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A person, as the first letter of their name.
class Avatar extends StatelessWidget {
  const Avatar(this.name, {this.size = 44, super.key});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final letter = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Brand.navy, Brand.navyDeep],
          ),
        ),
        child: Text(
          letter,
          style: TextStyle(color: Colors.white, fontSize: size * 0.42, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/// One row of a settings-like list.
class ActionTile extends StatelessWidget {
  const ActionTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.tone = Tone.calm,
    this.trailing,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Tone tone;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    final ink = tone == Tone.bad ? Brand.bad.$1 : Brand.navy;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          spacing: 14,
          children: [
            IconBadge(icon, tone: tone),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: style.bodyLarge?.copyWith(fontWeight: FontWeight.w600, color: ink),
                  ),
                  if (subtitle != null) Text(subtitle!, style: style.bodySmall?.muted),
                ],
              ),
            ),
            trailing ??
                (onTap == null
                    ? const SizedBox.shrink()
                    : const Icon(Icons.chevron_left, color: Brand.muted)),
          ],
        ),
      ),
    );
  }
}

/// Rows in one rounded card, with lines between them.
class ListGroup extends StatelessWidget {
  const ListGroup(this.children, {this.title, super.key});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      if (title != null)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: Text(title!, style: Theme.of(context).textTheme.titleSmall?.bold.muted),
        ),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) const Divider(indent: 70), children[i]],
          ],
        ),
      ),
    ],
  );
}

/// A rounded box drawn with a dashed line: room for a photo still to add.
class DashedBox extends StatelessWidget {
  const DashedBox({
    required this.child,
    this.radius = Brand.radius,
    this.color = const Color(0xFFB4BED0),
    super.key,
  });

  final Widget child;
  final double radius;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _DashPainter(color, radius), child: child);
}

class _DashPainter extends CustomPainter {
  const _DashPainter(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.8));
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 11) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color || old.radius != radius;
}

/// An amount with big digits, and buttons to step it down and up.
class PriceStepper extends StatefulWidget {
  const PriceStepper({
    required this.controller,
    required this.label,
    this.step = 500,
    this.least = 100,
    this.helper,
    this.error,
    this.onChanged,
    super.key,
  });

  final TextEditingController controller;
  final String label;

  /// In piastres.
  final int step;
  final int least;
  final String? helper;
  final String? error;
  final VoidCallback? onChanged;

  @override
  State<PriceStepper> createState() => _PriceStepperState();
}

class _PriceStepperState extends State<PriceStepper> {
  void _by(int sign) {
    final now = Money.parse(widget.controller.text)?.piastres ?? 0;
    // Lands on a round number first, then moves a whole step.
    final rounded = sign > 0
        ? (now ~/ widget.step + 1) * widget.step
        : ((now - 1) ~/ widget.step) * widget.step;
    final next = rounded < widget.least ? widget.least : rounded;
    widget.controller.text = Money(next).typed;
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final pounds = widget.step ~/ 100;
    Widget button(IconData icon, String tip, int sign) => IconButton.filledTonal(
      tooltip: tip,
      iconSize: 26,
      style: IconButton.styleFrom(
        fixedSize: const Size(52, 52),
        backgroundColor: Brand.calm.$2,
        foregroundColor: Brand.navy,
      ),
      onPressed: () => _by(sign),
      icon: Icon(icon),
    );
    return Semantics(
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: button(Icons.remove, 'أقل $pounds جنيه', -1),
          ),
          Expanded(
            child: TextField(
              controller: widget.controller,
              textAlign: TextAlign.center,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [LengthLimitingTextInputFormatter(12)],
              onChanged: (_) => widget.onChanged?.call(),
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: Brand.navy),
              decoration: InputDecoration(
                labelText: widget.label,
                suffixText: 'جنيه',
                suffixStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Brand.muted),
                helperText: widget.helper,
                helperMaxLines: 2,
                errorText: widget.error,
                errorMaxLines: 3,
                floatingLabelAlignment: FloatingLabelAlignment.center,
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.only(top: 6), child: button(Icons.add, 'زود $pounds جنيه', 1)),
        ],
      ),
    );
  }
}

/// A six-digit code, typed in big spaced digits.
class CodeField extends StatelessWidget {
  const CodeField({
    required this.controller,
    required this.label,
    this.error,
    this.onSubmitted,
    this.autofocus = false,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final String? error;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    keyboardType: TextInputType.number,
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
    autofillHints: const [AutofillHints.oneTimeCode],
    inputFormatters: [LengthLimitingTextInputFormatter(6)],
    onSubmitted: onSubmitted,
    style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 14, color: Brand.navy),
    decoration: InputDecoration(
      labelText: label,
      hintText: '••••••',
      hintStyle: const TextStyle(fontSize: 28, letterSpacing: 14, color: Brand.line),
      errorText: error,
      errorMaxLines: 3,
      floatingLabelAlignment: FloatingLabelAlignment.center,
    ),
  );
}

/// The inside of a bottom sheet: a title, then its parts, above the keyboard.
class SheetBody extends StatelessWidget {
  const SheetBody({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 22)),
        ...children,
      ],
    ),
  );
}

/// A photo to take or pick, drawn as an empty dashed tile.
class AddPhotoTile extends StatelessWidget {
  const AddPhotoTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.height = 96,
    this.semanticLabel,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double height;

  /// What a screen reader says, when the label alone doesn't say which photo.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      button: true,
      enabled: onTap != null,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      onTap: semanticLabel == null ? null : onTap,
      child: DashedBox(
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(Brand.radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: height,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 6,
                children: [
                  Icon(icon, color: onTap == null ? Brand.line : Brand.navy, size: 28),
                  Text(label, style: Theme.of(context).textTheme.bodyMedium?.bold),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A photo just taken, with a button to drop it.
class PhotoThumb extends StatelessWidget {
  const PhotoThumb(this.bytes, {required this.onRemove, this.size = 96, super.key});

  final Uint8List bytes;
  final VoidCallback? onRemove;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      children: [
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Brand.radius),
            child: Image.memory(bytes, fit: BoxFit.cover),
          ),
        ),
        PositionedDirectional(
          top: 4,
          end: 4,
          child: IconButton.filled(
            tooltip: 'شيل الصورة',
            iconSize: 16,
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xCC0A1730),
              minimumSize: const Size(30, 30),
              fixedSize: const Size(30, 30),
              padding: EdgeInsets.zero,
            ),
            onPressed: onRemove,
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ],
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({required this.icon, required this.title, required this.text, this.action, super.key});

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          IconBadge(icon, size: 76, round: true),
          const SizedBox(height: 4),
          Text(title, style: style.titleMedium?.bold, textAlign: TextAlign.center),
          Text(text, style: style.bodyMedium?.muted, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 4), action!],
        ],
      ),
    );
  }
}

/// A private photo from the server.
class ServerImage extends StatelessWidget {
  const ServerImage(this.id, {this.size = 88, this.label = 'صورة الشحنة', super.key});

  final String id;
  final double size;
  final String label;

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    Widget image(BoxFit fit, {double? side}) => Image.network(
      '${api.url('/files/$id')}',
      headers: api.authHeaders,
      width: side,
      height: side,
      fit: fit,
      semanticLabel: label,
      errorBuilder: (_, _, _) => SizedBox.square(
        dimension: size,
        child: const Icon(Icons.broken_image_outlined, color: Brand.muted),
      ),
    );
    return InkWell(
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => Dialog(child: InteractiveViewer(child: image(BoxFit.contain))),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: image(BoxFit.cover, side: size),
      ),
    );
  }
}

/// Loads a value, keeps it fresh while the page is being looked at, and keeps
/// showing the last good value if a refresh fails.
class Live<T> extends StatefulWidget {
  const Live({required this.load, required this.builder, this.every = const Duration(seconds: 6), super.key});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T value, Future<void> Function() refresh) builder;
  final Duration every;

  @override
  State<Live<T>> createState() => _LiveState<T>();
}

class _LiveState<T> extends State<Live<T>> with WidgetsBindingObserver {
  Timer? _timer;
  T? _value;
  bool _loaded = false;
  String? _problem;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(widget.every, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      final visible = state == null || state == AppLifecycleState.resumed;
      if (visible && TickerMode.valuesOf(context).enabled && (ModalRoute.of(context)?.isCurrent ?? true)) {
        _refresh();
      }
    });
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final request = ++_request;
    try {
      final value = await widget.load();
      // A slower, older answer must not replace a newer one.
      if (!mounted || request != _request) return;
      setState(() {
        _value = value;
        _loaded = true;
        _problem = null;
      });
    } on ApiException catch (e) {
      if (!mounted || request != _request) return;
      setState(() => _problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loaded) return widget.builder(context, _value as T, _refresh);
    if (_problem case final problem?) {
      return Center(
        child: SizedBox(
          width: 320,
          child: EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'مش قادرين نحمّل الصفحة',
            text: problem,
            action: OutlinedButton(onPressed: _refresh, child: const Text('جرب تاني')),
          ),
        ),
      );
    }
    return const Center(
      child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()),
    );
  }
}

/// Short messages under the app bar, so they never cover the main actions.
class MessageHost extends StatefulWidget {
  const MessageHost({required this.child, super.key});

  final Widget child;

  static MessageHostState of(BuildContext context) => context.findAncestorStateOfType<MessageHostState>()!;

  @override
  State<MessageHost> createState() => MessageHostState();
}

class MessageHostState extends State<MessageHost> {
  String? _message;
  Timer? _timer;

  void show(String message) {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 5), _hide);
    setState(() => _message = message);
  }

  void _hide() {
    _timer?.cancel();
    if (mounted && _message != null) setState(() => _message = null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Listener(onPointerDown: (_) => _hide(), child: widget.child),
        if (_message case final message?)
          Positioned(
            top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
            left: 16,
            right: 16,
            child: IgnorePointer(
              child: Semantics(
                liveRegion: true,
                child: Material(
                  color: Brand.navyDeep,
                  elevation: 8,
                  shadowColor: const Color(0x660A1730),
                  borderRadius: BorderRadius.circular(Brand.radius),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      spacing: 12,
                      children: [
                        const Icon(Icons.info_outline_rounded, color: Colors.white, size: 22),
                        Expanded(
                          child: Text(
                            message,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A failure of a phone feature, in words for the user.
class DeviceException implements Exception {
  const DeviceException(this.message);
  final String message;
}

/// Runs a user action once at a time and shows failures in plain words.
mixin ActionRunner<T extends StatefulWidget> on State<T> {
  bool busy = false;

  void say(String message) => MessageHost.of(context).show(message);

  /// True when [action] finished without an error.
  Future<bool> run(Future<void> Function() action) async {
    if (busy) return false;
    setState(() => busy = true);
    String? problem;
    try {
      await action();
    } on ApiException catch (e) {
      problem = e.message;
    } on DeviceException catch (e) {
      problem = e.message;
    } catch (error, stack) {
      problem = 'حصلت مشكلة. جرب تاني.';
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack, library: 'torod'));
    }
    if (!mounted) return problem == null;
    setState(() => busy = false);
    if (problem != null) say(problem);
    return problem == null;
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String yes,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('رجوع')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
          ],
        ),
      ) ??
      false;
}

/// Asks for a few words. Null when the user backs out.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String hint,
  required String yes,
}) => showDialog<String>(
  context: context,
  builder: (_) => _AskText(title: title, hint: hint, yes: yes),
);

class _AskText extends StatefulWidget {
  const _AskText({required this.title, required this.hint, required this.yes});
  final String title;
  final String hint;
  final String yes;

  @override
  State<_AskText> createState() => _AskTextState();
}

class _AskTextState extends State<_AskText> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _text,
        autofocus: true,
        minLines: 2,
        maxLines: 4,
        maxLength: 500,
        decoration: InputDecoration(labelText: widget.hint),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('رجوع')),
        ListenableBuilder(
          listenable: _text,
          builder: (context, _) => TextButton(
            onPressed: _text.text.trim().length < 3 ? null : () => Navigator.pop(context, _text.text.trim()),
            child: Text(widget.yes),
          ),
        ),
      ],
    );
  }
}

String timeLabel(DateTime t) {
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final clock = '$hour:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'ص' : 'م'}';
  final now = DateTime.now();
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  return sameDay ? 'النهارده $clock' : '${t.day}/${t.month}/${t.year} $clock';
}
