namespace Torod.Api;

/// <summary>A refusal the app shows to the user. The code is for the app, the message for the person.</summary>
public sealed class AppError(string code, object? detail = null) : Exception(code)
{
    private static readonly Dictionary<string, (int Status, string Message)> Known = new()
    {
        ["bad_input"] = (400, "البيانات ناقصة أو غلط."),
        ["login_required"] = (401, "سجل دخولك الأول."),
        ["wrong_code"] = (400, "الكود غلط."),
        ["code_locked"] = (429, "محاولات كتير غلط. اطلب كود جديد."),
        ["too_soon"] = (429, "استنى دقيقة قبل ما تطلب كود تاني."),
        ["too_many"] = (429, "طلبات كتير من عندك. جرب تاني بعد شوية."),
        ["blocked"] = (403, "الحساب موقوف."),
        ["forbidden"] = (403, "مش مسموحلك بالخطوة دي."),
        ["not_found"] = (404, "مش موجود."),
        ["wrong_status"] = (409, "الخطوة دي مش متاحة دلوقتي."),
        ["offer_gone"] = (409, "العرض ده مبقاش متاح."),
        ["not_carrier"] = (403, "لازم توثق حسابك وعربيتك الأول."),
        ["over_cap"] = (403, "تمن البضاعة أعلى من الحد المسموح لحسابك."),
        ["fee_over_goods"] = (400, "نصيب البايع من الشحن أكبر من تمن البضاعة."),
        ["paused"] = (503, "الخدمة دي واقفة مؤقتًا. جرب تاني بعد شوية."),
        ["closed"] = (403, "التطبيق لسه في تجربة محدودة، ورقمك مش من ضمنها."),
        ["sms_failed"] = (502, "مش قادرين نبعت الرسالة دلوقتي. جرب تاني."),
        ["pay_failed"] = (502, "شركة الدفع مش بترد دلوقتي. جرب تاني بعد شوية."),
        ["low_balance"] = (409, "الرصيد مش كفاية."),
        ["nothing_owed"] = (409, "مفيش عليك حاجة."),
        ["account_in_use"] = (409, "خلص شحناتك الشغالة واسحب رصيدك قبل حذف الحساب."),
        ["bad_signature"] = (401, "توقيع غير صحيح."),
        ["conflict_of_interest"] = (403, "ماينفعش تحكم في شحنة أنت طرف فيها."),
    };

    public string Code { get; } = code;
    public object? Detail { get; } = detail;

    public static AppError BadField(string field, string problem) =>
        new("bad_input", new[] { new { field, problem } });

    public async Task Write(HttpContext http)
    {
        var (status, message) = Known[Code];
        http.Response.StatusCode = status;
        await http.Response.WriteAsJsonAsync(new { code = Code, message, detail = Detail });
    }
}

public sealed class ErrorMiddleware(RequestDelegate next, ILogger<ErrorMiddleware> log)
{
    public async Task Invoke(HttpContext http)
    {
        try
        {
            await next(http);
        }
        catch (Exception e) when (!http.Response.HasStarted)
        {
            if (http.RequestAborted.IsCancellationRequested) return;
            switch (e)
            {
                case AppError refusal:
                    await refusal.Write(http);
                    break;
                case BadHttpRequestException:
                    await new AppError("bad_input").Write(http);
                    break;
                default:
                    log.LogError(e, "{Method} {Path}", http.Request.Method, http.Request.Path);
                    http.Response.StatusCode = 500;
                    break;
            }
        }
    }
}
