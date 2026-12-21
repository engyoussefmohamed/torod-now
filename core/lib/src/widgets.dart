import 'dart:async';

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
      padding: const EdgeInsets.all(16),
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
          if (actions.isNotEmpty)
            DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Brand.line)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(spacing: 8, children: actions),
              ),
            ),
        ],
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({required this.children, this.title, super.key});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (title != null) Text(title!, style: Theme.of(context).textTheme.titleMedium?.bold),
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
        Text(label, style: text.bodyMedium?.muted),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: (strong ? text.titleMedium : text.bodyLarge)?.copyWith(
              fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class ToneChip extends StatelessWidget {
  const ToneChip(this.label, this.tone, {super.key});

  final String label;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final (ink, ground) = toneColors(tone);
    return DecoratedBox(
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w600),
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
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (icon != null) Icon(icon, color: ink),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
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
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
      child: Column(
        spacing: 8,
        children: [
          Icon(icon, size: 48, color: Brand.muted),
          Text(title, style: style.titleMedium?.bold, textAlign: TextAlign.center),
          Text(text, style: style.bodyMedium?.muted, textAlign: TextAlign.center),
          ?action,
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
                  color: Brand.navy,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(message, style: const TextStyle(color: Colors.white, fontSize: 15)),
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
