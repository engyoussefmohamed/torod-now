namespace Torod.Api;

/// <summary>Account deletion and the public pages the app stores ask for.</summary>
public static class Account
{
    public static void Map(IEndpointRouteBuilder app)
    {
        app.MapGet("/health", async (Db db) =>
        {
            await db.Read(sql => sql.Value<int>("SELECT 1"));
            return new { ok = true };
        }).AllowAnonymous();

        app.MapDelete("/me", async (User me, Db db, AppConfig config, ILoggerFactory logs) =>
        {
            var files = await db.Tx(sql => Remove(sql, me));
            foreach (var id in files)
            {
                try
                {
                    File.Delete(Files.PathOf(config, id));
                }
                catch (IOException e)
                {
                    logs.CreateLogger("Account").LogError(e, "could not delete file {Id}", id);
                }
            }
            return Results.NoContent();
        });

        app.MapGet("/privacy", () => Page("سياسة الخصوصية", """
            <h2>البيانات اللي بنجمعها</h2>
            <ul>
              <li>رقم الموبايل والاسم، عشان الدخول والتواصل بين أطراف الشحنة.</li>
              <li>عناوين الشحنة وصورها ووصفها، عشان تنفيذ النقل.</li>
              <li>للناقلين: صورة البطاقة وصورة شخصية ورخصة العربية، للتوثيق بس.</li>
              <li>مكان الناقل وقت تنفيذ الشحنة والتطبيق مفتوح، ويظهر للبايع والمشتري.</li>
              <li>عمليات الدفع والسحب، ورقم المحفظة أو الحساب البنكي واسم صاحبه لو سحبت رصيدك. بيانات الكارت عند شركة الدفع، ومابتوصلناش.</li>
            </ul>
            <h2>مين يشوفها</h2>
            <p>رقمك يظهر لأطراف الشحنة بعد الدفع بس. أوراق التوثيق يشوفها فريق المراجعة بس. شركة الدفع بيوصلها اسمك ورقمك وبيانات السحب عشان تنفذ العملية، وشركة الرسايل بيوصلها رقمك. مابنبيعش بياناتك.</p>
            <h2>حذف بياناتك</h2>
            <p>من التطبيق: حسابي، وبعدها "حذف الحساب". <a href="/delete-account">التفاصيل هنا</a>.</p>
            """)).AllowAnonymous();

        // Where the payment page sends the buyer afterwards. It proves nothing, so it changes nothing.
        app.MapGet("/paid", () => Page("ارجع للتطبيق", """
            <p>ارجع لتطبيق Torod Now. حالة الشحنة هتتحدث لوحدها أول ما الدفع يتأكد.</p>
            """)).AllowAnonymous();

        app.MapGet("/terms", () => Page("شروط الاستخدام", """
            <ul>
              <li>المشتري بيدفع المبلغ مقدم، ويتحجز لحد ما يستلم.</li>
              <li>المشتري لازم يعاين قبل ما يدي كود الاستلام. بعد الكود الفلوس بتتحول فورًا.</li>
              <li>الدفع بالكارت أو المحافظ عليه رسوم خدمة بتظهر قبل الدفع. بترجع لو الشحنة ماتمتش، إلا لو المشتري هو اللي لغى أو رفض بضاعة سليمة. الدفع من رصيد التطبيق من غير رسوم خدمة.</li>
              <li>الفلوس بترجع بنفس الطريقة اللي اتدفعت بيها.</li>
              <li>رسوم التحويل عند السحب على صاحب الرصيد، وبتتخصم من المبلغ اللي بيوصله.</li>
              <li>الإلغاء مجاني قبل ما الناقل يتحرك، وبعدها فيه تعويض للناقل على اللي لغى.</li>
              <li>لو المشتري رفض بضاعة سليمة، أجرة النقل عليه والبضاعة ترجع للبايع.</li>
              <li>لو فيه خلاف، الفلوس تفضل محجوزة لحد قرار فريق المراجعة.</li>
              <li>ممنوع نقل أي حاجة مخالفة للقانون.</li>
            </ul>
            """)).AllowAnonymous();

        app.MapGet("/delete-account", () => Page("حذف حساب Torod Now", """
            <ol>
              <li>افتح تطبيق Torod Now وسجل دخولك.</li>
              <li>خلص أي شحنة شغالة، واسحب رصيدك.</li>
              <li>افتح "حسابي" واختار "حذف الحساب".</li>
            </ol>
            <p>بنمسح فورًا: الاسم، رقم الموبايل، أوراق التوثيق، والإشعارات.</p>
            <p>بنحتفظ بـ: سجل الشحنات المنتهية وحركات الفلوس من غير اسم أو رقم، لأنها جزء من حسابات الأطراف التانية.</p>
            """)).AllowAnonymous();
    }

    /// <summary>
    /// Removes everything that identifies the person, and returns the papers to delete from disk.
    /// Finished shipments and the ledger stay, without a name or phone, because other people's accounts depend on them.
    /// </summary>
    private static async Task<List<string>> Remove(Sql sql, User me)
    {
        var who = new { me.Id, me.Phone, Status.Finished, gone = $"deleted-{me.Id}", withdrawKey = Otp.Key(me.Phone, Otp.Withdraw) };
        await sql.Value<long>("SELECT id FROM users WHERE id = @Id FOR UPDATE", who);
        var busy = await sql.Value<bool>(
            """
            SELECT EXISTS (SELECT 1 FROM shipments
                WHERE (buyer_id = @Id OR seller_id = @Id OR carrier_id = @Id) AND status NOT IN @Finished)
              OR EXISTS (SELECT 1 FROM transfers
                WHERE user_id = @Id AND status <> 'done' AND NOT (kind = 'payout' AND status = 'failed'))
            """, who);
        if (busy || await Ledger.Balance(sql, me.Id) != 0) throw new AppError("account_in_use");
        var papers = await sql.All<string>(
            """
            SELECT id FROM files WHERE owner_id = @Id AND id IN (
              SELECT id_front_file FROM carrier_profiles WHERE user_id = @Id
              UNION SELECT id_back_file FROM carrier_profiles WHERE user_id = @Id
              UNION SELECT selfie_file FROM carrier_profiles WHERE user_id = @Id
              UNION SELECT licence_file FROM vehicles WHERE user_id = @Id)
            """, who);
        await sql.Run(
            """
            DELETE FROM carrier_profiles WHERE user_id = @Id;
            DELETE FROM vehicles WHERE user_id = @Id;
            UPDATE offers SET status = 'withdrawn' WHERE carrier_id = @Id AND status = 'active';
            DELETE FROM notifications WHERE user_id = @Id;
            DELETE FROM sessions WHERE user_id = @Id;
            DELETE FROM otps WHERE phone IN (@Phone, @withdrawKey);
            DELETE FROM otp_sends WHERE phone = @Phone;
            UPDATE transfers SET destination = NULL, holder = NULL WHERE user_id = @Id;
            UPDATE shipments SET counterparty_phone = NULL WHERE counterparty_phone = @Phone AND status IN @Finished;
            UPDATE users SET phone = @gone, name = '', role = 'user', blocked = TRUE WHERE id = @Id;
            """, who);
        return papers;
    }

    /// <summary>Draft texts. A lawyer must review them, and the company's contact details added, before launch.</summary>
    private static IResult Page(string title, string body) => Results.Content($$"""
        <!doctype html>
        <html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>{{title}}</title><style>
        body{font:17px/1.8 system-ui,sans-serif;max-width:42rem;margin:0 auto;padding:2rem 1.25rem;color:#14284b;background:#fff}
        h1{font-size:1.6rem}h2{font-size:1.15rem;margin-top:2rem}a{color:#14284b}</style></head>
        <body><h1>{{title}}</h1>{{body}}</body></html>
        """, "text/html; charset=utf-8");
}
