import 'package:material_ui/material_ui.dart';
import 'package:torod_core/torod_core.dart';

import 'device.dart' as device;

/// Opens the payment company's page.
Future<void> payOnline(BuildContext context, ({String url, Money amount}) due) async {
  final uri = Uri.parse(due.url);
  if (uri.hasScheme) return device.open(uri);
  // Only a development server answers with a path of its own.
  final api = context.api;
  final yes = await confirm(
    context,
    title: 'دفع تجريبي',
    text: 'السيرفر شغال على وضع التجربة. مفيش فلوس حقيقية هتتدفع. المبلغ: ${due.amount.label}',
    yes: 'ادفع',
  );
  if (yes) await api.send('POST', due.url);
}
