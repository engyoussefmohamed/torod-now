import { HttpException } from '@nestjs/common';

const errors = {
  bad_input: [400, 'البيانات ناقصة أو غلط.'],
  login_required: [401, 'سجل دخولك الأول.'],
  wrong_code: [400, 'الكود غلط.'],
  code_locked: [429, 'محاولات كتير غلط. اطلب كود جديد.'],
  too_soon: [429, 'استنى دقيقة قبل ما تطلب كود تاني.'],
  blocked: [403, 'الحساب موقوف.'],
  forbidden: [403, 'مش مسموحلك بالخطوة دي.'],
  not_found: [404, 'مش موجود.'],
  wrong_status: [409, 'الخطوة دي مش متاحة دلوقتي.'],
  offer_gone: [409, 'العرض ده مبقاش متاح.'],
  not_carrier: [403, 'لازم توثق حسابك وعربيتك الأول.'],
  over_cap: [403, 'تمن البضاعة أعلى من الحد المسموح لحسابك.'],
  fee_over_goods: [400, 'نصيب البايع من الشحن أكبر من تمن البضاعة.'],
  low_balance: [409, 'الرصيد مش كفاية.'],
  account_in_use: [409, 'خلص شحناتك الشغالة واسحب رصيدك قبل حذف الحساب.'],
  bad_signature: [401, 'توقيع غير صحيح.'],
  conflict_of_interest: [403, 'ماينفعش تحكم في شحنة أنت طرف فيها.'],
} as const;

export type ErrorCode = keyof typeof errors;

export class AppError extends HttpException {
  constructor(readonly code: ErrorCode, detail?: unknown) {
    const [status, message] = errors[code];
    super({ code, message, detail }, status);
  }
}
