import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

/// Messages between the people on one shipment, newest at the bottom.
class ChatPage extends StatelessWidget {
  const ChatPage(this.shipmentId, {super.key});

  final int shipmentId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('رسايل شحنة رقم $shipmentId')),
      body: Live<({bool open, List<Message> messages})>(
        load: () => context.api.messages(shipmentId),
        every: const Duration(seconds: 4),
        builder: (context, chat, refresh) => _Chat(shipmentId, chat: chat, refresh: refresh),
      ),
    );
  }
}

class _Chat extends StatefulWidget {
  const _Chat(this.shipmentId, {required this.chat, required this.refresh});

  final int shipmentId;
  final ({bool open, List<Message> messages}) chat;
  final Future<void> Function() refresh;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> with ActionRunner {
  static const _quick = ['أنا في الطريق', 'وصلت', 'تمام', 'محتاج ٥ دقايق'];
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send([String? quick]) async {
    final text = (quick ?? _text.text).trim();
    if (text.isEmpty) return;
    final api = context.api;
    if (await run(() => api.sendMessage(widget.shipmentId, text))) {
      if (quick == null) _text.clear();
      await widget.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.chat.messages;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? const Center(
                    child: EmptyState(
                      icon: Icons.chat_bubble_outline_rounded,
                      title: 'لسه مفيش رسايل',
                      text: 'اتفقوا على الميعاد والمكان هنا. كل اللي على الشحنة بيشوفوا الرسايل.',
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.all(16),
                    itemCount: messages.length,
                    itemBuilder: (_, i) {
                      final m = messages[messages.length - 1 - i];
                      final before = i + 1 < messages.length ? messages[messages.length - 2 - i] : null;
                      return _Bubble(m, showName: !m.mine && before?.from != m.from);
                    },
                  ),
          ),
          if (widget.chat.open)
            DecoratedBox(
              decoration: const BoxDecoration(color: Colors.white, boxShadow: Brand.liftUp),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  spacing: 8,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: 8,
                        children: [
                          for (final q in _quick)
                            ActionChip(label: Text(q), onPressed: busy ? null : () => _send(q)),
                        ],
                      ),
                    ),
                    Row(
                      spacing: 8,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _text,
                            minLines: 1,
                            maxLines: 4,
                            maxLength: 1000,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: InputDecoration(
                              labelText: 'اكتب رسالة',
                              counterText: '',
                              floatingLabelBehavior: FloatingLabelBehavior.never,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(28),
                                borderSide: const BorderSide(color: Brand.line, width: 1.5),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(28),
                                borderSide: const BorderSide(color: Brand.line, width: 1.5),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(28),
                                borderSide: const BorderSide(color: Brand.navy, width: 2),
                              ),
                            ),
                          ),
                        ),
                        IconButton.filled(
                          tooltip: 'ابعت',
                          style: IconButton.styleFrom(fixedSize: const Size(52, 52)),
                          onPressed: busy ? null : _send,
                          icon: const Icon(Icons.send_rounded, textDirection: TextDirection.rtl),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else
            Container(
              width: double.infinity,
              color: Brand.ground,
              padding: const EdgeInsets.all(16),
              child: Text(
                'الشحنة خلصت، فالرسايل اتقفلت.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.muted,
              ),
            ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.message, {required this.showName});

  final Message message;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final text = Theme.of(context).textTheme;
    const corner = Radius.circular(18);
    return Align(
      // Mine on the far side, like every messaging app.
      alignment: m.mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Padding(
        padding: EdgeInsets.only(top: showName ? 12 : 4),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.75),
          child: Column(
            crossAxisAlignment: m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            spacing: 4,
            children: [
              if (showName)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(m.name, style: text.labelMedium?.bold.muted),
                ),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                decoration: BoxDecoration(
                  color: m.mine ? Brand.navy : Colors.white,
                  border: m.mine ? null : Border.all(color: Brand.line),
                  borderRadius: BorderRadiusDirectional.only(
                    topStart: corner,
                    topEnd: corner,
                    bottomStart: m.mine ? corner : const Radius.circular(4),
                    bottomEnd: m.mine ? const Radius.circular(4) : corner,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(m.text, style: text.bodyLarge?.copyWith(color: m.mine ? Colors.white : Brand.navy)),
                    Text(
                      timeLabel(m.at).replaceFirst('النهارده ', ''),
                      style: text.labelSmall?.copyWith(color: m.mine ? Colors.white60 : Brand.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
