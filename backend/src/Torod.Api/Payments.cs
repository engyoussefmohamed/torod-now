using System.Collections.Concurrent;
using System.Text;
using System.Text.Json;

namespace Torod.Api;

/// <param name="PaymentId">Ours. Null when the company only gave its own order number.</param>
/// <param name="Ref">The company's number for the money that moved; a refund needs it.</param>
public sealed record PaymentNews(string? PaymentId, long Amount, bool Ok, string Ref, string? OrderRef = null);

/// <param name="Genuine">False when the signature is wrong.</param>
/// <param name="News">Null for genuine messages that change nothing, such as "still pending".</param>
public sealed record WebhookReading(bool Genuine, PaymentNews? News = null);

/// <param name="ShipmentId">Null when paying off a debt.</param>
public sealed record CheckoutFor(string PaymentId, long? ShipmentId, long Amount, string Phone, string Name, TimeSpan OpenFor);

/// <param name="OrderRef">The company's own order number. It is inside their signature; our id isn't.</param>
public sealed record Checkout(string Url, string OrderRef);

/// <param name="Error">Set for a final no. Anything uncertain, like a timeout, must be thrown or be waiting.</param>
/// <param name="Waiting">Not finished yet: it is asked about again later. The text is for staff.</param>
public sealed record TransferResult(string? Error = null, string? Waiting = null);

public sealed record PaymentState(long Amount, long Refunded, bool Ok);

/// <summary>Everything the system asks of the licensed payment company.</summary>
public interface IPaymentProvider
{
    Task<Checkout> Checkout(CheckoutFor order);
    WebhookReading ReadWebhook(byte[] raw, string signature);

    /// <summary>Asks about an order whose news may have been lost. Null when there is nothing to tell yet.</summary>
    Task<PaymentNews?> FindPayment(string orderRef);
    Task<PaymentState?> LookAtPayment(string paymentRef);

    /// <summary>With <paramref name="again"/>, first makes sure the earlier try didn't go through.</summary>
    Task<TransferResult> Refund(string key, string paymentRef, long amount, bool again);
    Task<TransferResult> Payout(string key, PayoutTo to, long amount, bool again);

    /// <summary>Null when the company has no record of it.</summary>
    Task<TransferResult?> FindPayout(string key, string method);

    /// <summary>What is left for withdrawals, in piastres. Null when unknown.</summary>
    Task<long?> PayoutBudget();
}

public sealed class FakePaymentProvider(AppConfig config) : IPaymentProvider
{
    /// <summary>What "left" through the company, by key. Tests read it.</summary>
    public ConcurrentDictionary<string, long> Sent { get; } = new();
    public Func<TransferResult>? NextTransfer { get; set; }

    /// <summary>Payments whose news got lost on the way to us, by order number.</summary>
    public ConcurrentDictionary<string, PaymentNews> Unheard { get; } = new();

    public Task<Checkout> Checkout(CheckoutFor order) =>
        Task.FromResult(new Checkout($"/dev/pay/{order.PaymentId}", $"fake-{order.PaymentId}"));

    public string Sign(string raw) => Auth.Hmac($"webhook:{config.Secret}", raw);

    public WebhookReading ReadWebhook(byte[] raw, string signature)
    {
        var text = Encoding.UTF8.GetString(raw);
        return Auth.Same(Sign(text), signature)
            ? new WebhookReading(true, JsonSerializer.Deserialize<PaymentNews>(text, JsonSerializerOptions.Web))
            : new WebhookReading(false);
    }

    private Task<TransferResult> Transfer(string key, long amount)
    {
        var next = NextTransfer;
        NextTransfer = null;
        var result = next?.Invoke() ?? new TransferResult();
        if (result is { Error: null, Waiting: null }) Sent[key] = amount;
        return Task.FromResult(result);
    }

    public Task<PaymentNews?> FindPayment(string orderRef) => Task.FromResult(Unheard.GetValueOrDefault(orderRef));
    public Task<PaymentState?> LookAtPayment(string paymentRef) => Task.FromResult<PaymentState?>(null);
    public Task<TransferResult> Refund(string key, string paymentRef, long amount, bool again) => Transfer(key, amount);
    public Task<TransferResult> Payout(string key, PayoutTo to, long amount, bool again) => Transfer(key, amount);
    public Task<TransferResult?> FindPayout(string key, string method) =>
        Task.FromResult(Sent.ContainsKey(key) ? new TransferResult() : null);
    public Task<long?> PayoutBudget() => Task.FromResult<long?>(null);
}

public sealed class PaymentService(Db db, ShipmentService shipments, IPaymentProvider provider, Otp otp, ILogger<PaymentService> log)
{
    // ---- money in ----

    private const string PaymentColumns = "id, shipment_id, offer_id, payer_id, amount, status, provider_ref";
    private sealed record PaymentRow(string Id, long? ShipmentId, long? OfferId, long? PayerId, long Amount, string Status, string? ProviderRef);

    /// <summary>The page where the buyer pays by card or mobile wallet.</summary>
    public async Task<object> Pay(User me, long shipmentId)
    {
        var (id, amount, minutes) = await db.Tx(async sql =>
        {
            var s = await Payable(sql, me, shipmentId);
            var minutes = (await Settings.Read(sql)).PayMinutes;
            var due = new { s.Id, s.OfferId, s.CardTotal, minutes, fresh = Guid.NewGuid().ToString() };
            // An older page may have closed by itself, so it isn't offered again.
            var open = await sql.Value<string>(
                """
                SELECT id FROM payments WHERE shipment_id = @Id AND offer_id = @OfferId AND amount = @CardTotal
                  AND status = 'pending' AND source = 'card' AND created_at > NOW(3) - INTERVAL @minutes MINUTE LIMIT 1
                """, due);
            if (open is null)
                await sql.Run("INSERT INTO payments (id, shipment_id, offer_id, amount) VALUES (@fresh, @Id, @OfferId, @CardTotal)", due);
            return (open ?? due.fresh, s.CardTotal, minutes);
        });
        var url = await UrlOf(new CheckoutFor(id, shipmentId, amount, me.Phone, me.Name ?? "", TimeSpan.FromMinutes(minutes)));
        return new { paymentId = id, amount, url };
    }

    /// <summary>The page where someone pays exactly what they owe us. The cost of taking it is on us.</summary>
    public async Task<object> PayDebt(User me)
    {
        var (id, amount, minutes) = await db.Tx(async sql =>
        {
            await LockWallet(sql, me.Id);
            var settings = await Settings.Read(sql);
            if (!settings.PaymentsOn) throw new AppError("paused");
            var owed = -await Ledger.Balance(sql, me.Id);
            if (owed <= 0) throw new AppError("nothing_owed");
            var due = new { me.Id, owed, minutes = settings.PayMinutes, fresh = Guid.NewGuid().ToString() };
            var open = await sql.Value<string>(
                """
                SELECT id FROM payments WHERE payer_id = @Id AND amount = @owed AND status = 'pending'
                  AND created_at > NOW(3) - INTERVAL @minutes MINUTE LIMIT 1
                """, due);
            if (open is null) await sql.Run("INSERT INTO payments (id, payer_id, amount) VALUES (@fresh, @Id, @owed)", due);
            return (open ?? due.fresh, owed, due.minutes);
        });
        var url = await UrlOf(new CheckoutFor(id, null, amount, me.Phone, me.Name ?? "", TimeSpan.FromMinutes(minutes)));
        return new { paymentId = id, amount, url };
    }

    private async Task<string> UrlOf(CheckoutFor order)
    {
        Task<string?> Saved() => db.Read(sql => sql.Value<string>("SELECT url FROM payments WHERE id = @PaymentId", order));
        if (await Saved() is { } earlier) return earlier;
        Checkout page;
        try
        {
            page = await provider.Checkout(order);
        }
        catch (Exception e)
        {
            log.LogError(e, "could not open a payment page for {Id}", order.PaymentId);
            throw new AppError("pay_failed");
        }
        // Two presses at once make two pages. Only the saved one is ever shown, so only it can be paid.
        await db.Read(sql => sql.Run("UPDATE payments SET url = @Url, order_ref = @OrderRef WHERE id = @PaymentId AND order_ref IS NULL",
            new { page.Url, page.OrderRef, order.PaymentId }));
        return (await Saved())!;
    }

    private async Task<Shipment> Payable(Sql sql, User me, long shipmentId)
    {
        var s = await shipments.Lock(sql, shipmentId);
        if (s.BuyerId != me.Id) throw new AppError("not_found");
        if (s.Status != "awaiting_payment") throw new AppError("wrong_status", new { status = s.Status });
        if (!(await Settings.Read(sql)).PaymentsOn) throw new AppError("paused");
        return s;
    }

    /// <summary>Pays with money already earned here. No company is involved, so there is no service fee.</summary>
    public async Task<object> PayFromWallet(User me, long shipmentId)
    {
        await db.Tx(async sql =>
        {
            var s = await Payable(sql, me, shipmentId);
            await LockWallet(sql, me.Id);
            var amount = s.BuyerTotal!.Value;
            if (await Ledger.Balance(sql, me.Id) < amount) throw new AppError("low_balance");
            var key = Guid.NewGuid().ToString();
            await sql.Run(
                """
                INSERT INTO payments (id, shipment_id, offer_id, amount, status, source)
                VALUES (@key, @Id, @OfferId, @amount, 'succeeded', 'wallet')
                """, new { key, s.Id, s.OfferId, amount });
            await Ledger.Write(sql, $"payment:{key}:in", s.Id, [new Post("user", me.Id, -amount), new Post("escrow", s.Id, amount)]);
            await shipments.Funded(sql, s, key, fromWallet: true);
        });
        return await shipments.View(me, shipmentId);
    }

    /// <summary>Everything that spends a balance takes this lock, so the same money can't be spent twice.</summary>
    private static Task LockWallet(Sql sql, long userId) =>
        sql.Value<long>("SELECT id FROM users WHERE id = @userId FOR UPDATE", new { userId });

    public async Task Webhook(byte[] raw, string signature)
    {
        var reading = provider.ReadWebhook(raw, signature);
        if (!reading.Genuine) throw new AppError("bad_signature");
        if (reading.News is not null) await Record(reading.News);
    }

    private async Task Record(PaymentNews news)
    {
        var found = await db.Read(sql => sql.One<PaymentRow>(
            $"SELECT {PaymentColumns} FROM payments WHERE id = @PaymentId OR order_ref = @OrderRef",
            new { news.PaymentId, news.OrderRef })) ?? throw new AppError("not_found");
        await db.Tx(async sql =>
        {
            if (found.PayerId is { } payer)
            {
                await LockWallet(sql, payer);
                if (await IsNewMoney(sql, found.Id, news)) await TakeDebt(sql, found.Id, payer, news.Amount);
                return;
            }
            var s = await shipments.Lock(sql, found.ShipmentId!.Value);
            if (!await IsNewMoney(sql, found.Id, news)) return;
            var p = found;
            await Ledger.Write(sql, $"payment:{p.Id}:in", s.Id,
                [new Post("provider", null, -news.Amount), new Post("escrow", s.Id, news.Amount)]);
            if (s.Status == "awaiting_payment" && s.OfferId == p.OfferId && news.Amount == p.Amount && news.Amount == s.CardTotal)
            {
                await shipments.Funded(sql, s, p.Id, fromWallet: false);
                return;
            }
            // Paid too late, twice, or the wrong amount: it goes straight back.
            await Ledger.Write(sql, $"payment:{p.Id}:back", s.Id,
                [new Post("escrow", s.Id, -news.Amount), new Post("provider", null, news.Amount)]);
            await ShipmentService.Refund(sql, s.BuyerId, p.Id, news.Amount);
        });
    }

    /// <summary>Saves the news. False when no money came in, or it was counted before.</summary>
    private async Task<bool> IsNewMoney(Sql sql, string id, PaymentNews news)
    {
        var p = (await sql.One<PaymentRow>($"SELECT {PaymentColumns} FROM payments WHERE id = @id FOR UPDATE", new { id }))!;
        if (p.Status == "succeeded")
        {
            if (news.Ok && news.Ref != p.ProviderRef)
                log.LogCritical("payment {Id} was charged twice: {First} and {Second}. Refund the second by hand", p.Id, p.ProviderRef, news.Ref);
            return false; // otherwise the same news again
        }
        if (news.Ok) Check.That(news.Amount > 0, "amount", "more than zero");
        await sql.Run("UPDATE payments SET status = @status, provider_ref = @Ref WHERE id = @id",
            new { status = news.Ok ? "succeeded" : "failed", news.Ref, id });
        return news.Ok;
    }

    private static async Task TakeDebt(Sql sql, string id, long payer, long amount)
    {
        var owed = Math.Max(0, -await Ledger.Balance(sql, payer));
        await Ledger.Write(sql, $"payment:{id}:in", null, [new Post("provider", null, -amount), new Post("user", payer, amount)]);
        // New earnings may have paid it off meanwhile. A balance is never topped up, so the rest goes back.
        if (amount <= owed) return;
        var extra = amount - owed;
        await Ledger.Write(sql, $"payment:{id}:back", null, [new Post("user", payer, -extra), new Post("provider", null, extra)]);
        await ShipmentService.Refund(sql, payer, id, extra);
    }

    /// <summary>Asks about payments we heard nothing of, in case the company's message got lost.</summary>
    public async Task FindLostPayments()
    {
        // Often in the first hour, while someone may be looking at the screen. A failed one can still be paid on the same page.
        var due = await db.Read(sql => sql.All<(string Id, string OrderRef)>(
            """
            SELECT id, order_ref FROM payments
            WHERE status <> 'succeeded' AND source = 'card' AND order_ref IS NOT NULL AND created_at > NOW(3) - INTERVAL 1 DAY
              AND (checked_at IS NULL OR checked_at < NOW(3) - INTERVAL IF(created_at > NOW(3) - INTERVAL 1 HOUR, 20, 600) SECOND)
            ORDER BY checked_at LIMIT 20
            """));
        foreach (var (id, orderRef) in due)
        {
            await db.Read(sql => sql.Run("UPDATE payments SET checked_at = NOW(3) WHERE id = @id", new { id }));
            try
            {
                if (await provider.FindPayment(orderRef) is { } news) await Record(news);
            }
            catch (Exception e)
            {
                log.LogWarning(e, "could not check payment {Id}", id);
            }
        }
    }

    // ---- the wallet ----

    public Task<object> Wallet(User me) => db.Read<object>(async sql => new
    {
        balance = await Ledger.Balance(sql, me.Id),
        // What deals still on the road will add, if they end well.
        held = await sql.Value<long>(
            """
            SELECT CAST(COALESCE(SUM(IF(seller_id = @Id, buyer_total - fee, 0)
                + IF(carrier_id = @Id, fee - commission, 0)), 0) AS SIGNED)
            FROM shipments WHERE (seller_id = @Id OR carrier_id = @Id) AND status IN @held
            """, new { me.Id, held = Status.OnTheJob.Append("disputed") }),
        history = await sql.Rows(
            """
            SELECT t.ref, t.shipment_id AS shipmentId, e.amount, t.created_at AS at FROM ledger_entries e
            JOIN ledger_txns t ON t.id = e.txn_id
            WHERE e.account = 'user' AND e.owner_id = @Id ORDER BY e.id DESC LIMIT 100
            """, new { me.Id }),
        transfers = await sql.Rows(
            """
            SELECT id, kind, amount, status, method, destination, created_at AS at FROM transfers
            WHERE user_id = @Id ORDER BY created_at DESC LIMIT 50
            """, new { me.Id }),
    });

    private sealed record Earlier(long? UserId, long Amount, string? Method, string? Destination);

    /// <summary>The key comes from the app, so pressing twice or retrying on a bad network withdraws once.</summary>
    public async Task<object> Withdraw(User me, Guid key, long amount, PayoutTo to, string code)
    {
        Check.Amount(amount, "amount", 1000);
        Check.Code(code);
        var where = to.Checked(amount);
        var id = key.ToString();
        var refusal = await db.Tx<string?>(async sql =>
        {
            await LockWallet(sql, me.Id);
            var earlier = await sql.One<Earlier>("SELECT user_id, amount, method, destination FROM transfers WHERE id = @id", new { id });
            if (earlier is not null)
            {
                Check.That(earlier == new Earlier(me.Id, amount, where.Method, where.Number), "key", "already used");
                return null;
            }
            if (!(await Settings.Read(sql)).WithdrawalsOn) throw new AppError("paused");
            if (await Ledger.Balance(sql, me.Id) < amount) throw new AppError("low_balance");
            // An unlocked phone in the wrong hands must not be enough to empty the wallet.
            if (await otp.Use(sql, me.Phone, Otp.Withdraw, code) is { } wrong) return wrong;
            await Ledger.Write(sql, $"transfer:{id}:out", null, [new Post("user", me.Id, -amount), new Post("provider", null, amount)]);
            await sql.Run(
                """
                INSERT INTO transfers (id, kind, user_id, method, destination, holder, bank, amount)
                VALUES (@id, 'payout', @me, @Method, @Number, @Holder, @Bank, @amount)
                """, new { id, me = me.Id, where.Method, where.Number, where.Holder, where.Bank, amount });
            return null;
        });
        return refusal is null ? await Wallet(me) : throw new AppError(refusal);
    }

    // ---- money out ----

    private sealed record TransferRow(string Id, string Kind, long? UserId, string? Method, string? Destination, string? Holder,
        string? Bank, long Amount, int Tries, string? ProviderRef);

    /// <summary>Sends refunds and withdrawals. One that isn't settled after 5 minutes is taken up again.</summary>
    public async Task SendTransfers()
    {
        const string due = "(status = 'pending' OR (status = 'processing' AND claimed_at < NOW(3) - INTERVAL 5 MINUTE))";
        var ids = await db.Read(async sql =>
        {
            var on = (await Settings.Read(sql)).WithdrawalsOn;
            return await sql.All<string>($"SELECT id FROM transfers WHERE {due} AND (@on OR kind = 'refund') ORDER BY created_at LIMIT 50", new { on });
        });
        foreach (var id in ids)
        {
            var claimed = await db.Read(sql => sql.Run(
                $"UPDATE transfers SET status = 'processing', claimed_at = NOW(3), tries = tries + 1 WHERE id = @id AND {due}", new { id }));
            if (claimed == 0) continue;
            var t = (await db.Read(sql => sql.One<TransferRow>(
                """
                SELECT t.id, t.kind, t.user_id, t.method, t.destination, t.holder, t.bank, t.amount, t.tries, p.provider_ref
                FROM transfers t LEFT JOIN payments p ON p.id = t.payment_id WHERE t.id = @id
                """, new { id })))!;
            TransferResult result;
            try
            {
                var again = t.Tries > 1;
                result = t.Kind == "refund"
                    ? await provider.Refund(id, t.ProviderRef!, t.Amount, again)
                    // Withdrawals from before there was a choice were all to Vodafone Cash.
                    : await provider.Payout(id, new PayoutTo(t.Method ?? "vodafone", t.Destination!, t.Holder, t.Bank), t.Amount, again);
            }
            catch (Exception e)
            {
                log.LogWarning(e, "transfer {Id} is unsure and will be tried again", id);
                result = new TransferResult(Waiting: "unsure: " + e.Message);
            }
            await db.Tx(sql => Finish(sql, t, result));
        }
    }

    private static async Task Finish(Sql sql, TransferRow t, TransferResult result)
    {
        var status = await sql.Value<string>("SELECT status FROM transfers WHERE id = @Id FOR UPDATE", new { t.Id });
        if (status != "processing") return;
        await sql.Run("UPDATE transfers SET status = @status, error = LEFT(@error, 300) WHERE id = @Id", new
        {
            status = result.Waiting is not null ? "processing" : result.Error is null ? "done" : "failed",
            error = result.Waiting ?? result.Error, t.Id,
        });
        // A refused withdrawal returns to the balance. A refused refund waits for staff.
        if (result is { Waiting: null, Error: not null } && t.Kind == "payout")
            await Ledger.Write(sql, $"transfer:{t.Id}:back", null,
                [new Post("provider", null, -t.Amount), new Post("user", t.UserId, t.Amount)]);
    }

    /// <summary>After staff fixed what stopped a refund, such as an empty balance at the company.</summary>
    public Task RetryRefund(User staff, Guid id) => db.Tx(async sql =>
    {
        var found = await sql.Run(
            "UPDATE transfers SET status = 'pending' WHERE id = @id AND kind = 'refund' AND status = 'failed'", new { id = id.ToString() });
        if (found == 0) throw new AppError("not_found");
        await ShipmentService.Audit(sql, staff, "refund.retry", $"transfer:{id}", new { });
    });

    /// <summary>Null when unknown.</summary>
    public async Task<long?> Budget()
    {
        try
        {
            return await provider.PayoutBudget();
        }
        catch (Exception e)
        {
            log.LogWarning(e, "could not read the payout balance");
            return null;
        }
    }

    // ---- comparing with the company ----

    private sealed record Paid(string Id, string? ProviderRef, long Amount, long Refunded);
    private sealed record PaidOut(string Id, string Method, string Status);

    /// <summary>Compares yesterday with the company's own records, once, some hours after it ended.</summary>
    public async Task CheckYesterday()
    {
        var day = DateTime.UtcNow.AddHours(-3).Date.AddDays(-1);
        if (!await db.Read(sql => sql.Value<bool>("SELECT EXISTS (SELECT 1 FROM daily_checks WHERE day = @day)", new { day })))
            await CheckDay(day);
    }

    public async Task<List<string>> CheckDay(DateTime day)
    {
        var args = new { from = day, to = day.AddDays(1) };
        var problems = new List<string>();
        var paid = await db.Read(sql => sql.All<Paid>(
            """
            SELECT p.id, p.provider_ref, -e.amount AS amount,
              (SELECT CAST(COALESCE(SUM(r.amount), 0) AS SIGNED) FROM transfers r WHERE r.payment_id = p.id AND r.status = 'done') AS refunded
            FROM payments p JOIN ledger_txns t ON t.ref = CONCAT('payment:', p.id, ':in')
            JOIN ledger_entries e ON e.txn_id = t.id AND e.account = 'provider'
            WHERE p.source = 'card' AND p.created_at >= @from AND p.created_at < @to
            """, args));
        var sent = await db.Read(sql => sql.All<PaidOut>(
            """
            SELECT id, COALESCE(method, 'vodafone') AS method, status FROM transfers
            WHERE kind = 'payout' AND status IN ('done', 'failed') AND created_at >= @from AND created_at < @to
            """, args));
        foreach (var p in paid)
            await Compare($"دفعة {p.Id}", async () => await provider.LookAtPayment(p.ProviderRef!) switch
            {
                null => "مش موجودة عند الشركة",
                { Ok: false } => "عندنا مدفوعة، وعند الشركة لأ",
                var s when s.Amount != p.Amount => $"المبلغ عندنا {p.Amount} قرش وعندهم {s.Amount}",
                var s when s.Refunded != p.Refunded => $"الراجع عندنا {p.Refunded} قرش وعندهم {s.Refunded}",
                _ => null,
            });
        foreach (var t in sent)
            await Compare($"سحب {t.Id}", async () => await provider.FindPayout(t.Id, t.Method) switch
            {
                null => t.Status == "done" ? "عندنا اتحول، ومش موجود عند الشركة" : null,
                { Waiting: not null } => "عندنا خلص، وعند الشركة لسه",
                var r => (r.Error is null) == (t.Status == "done") ? null
                    : t.Status == "done" ? "عندنا اتحول، وعند الشركة اترفض" : "عندنا اترفض، وعند الشركة اتحول",
            });
        await db.Read(sql => sql.Run("REPLACE INTO daily_checks (day, checked, problems) VALUES (@day, @total, @json)",
            new { day, total = paid.Count + sent.Count, json = JsonSerializer.Serialize(problems) }));
        if (problems.Count > 0) log.LogError("{Count} differences with the payment company on {Day:yyyy-MM-dd}", problems.Count, day);
        return problems;

        async Task Compare(string what, Func<Task<string?>> look)
        {
            string? problem;
            try
            {
                problem = await look();
            }
            catch (Exception e)
            {
                log.LogWarning(e, "could not compare {What}", what);
                problem = "ماقدرناش نسأل الشركة";
            }
            if (problem is not null) problems.Add($"{what}: {problem}");
        }
    }
}

public static class PaymentEndpoints
{
    public sealed record Withdrawal(Guid Key, long Amount, string Method, string Number, string Code, string? Holder = null, string? Bank = null);

    public static void Map(IEndpointRouteBuilder app, AppConfig config)
    {
        app.MapPost("/webhooks/payment", async (HttpRequest request, PaymentService payments) =>
        {
            using var raw = new MemoryStream();
            await request.Body.CopyToAsync(raw);
            // Paymob puts its signature in the address.
            var signature = request.Query["hmac"].FirstOrDefault() ?? request.Headers["x-signature"].ToString();
            await payments.Webhook(raw.ToArray(), signature);
            return Results.NoContent();
        }).AllowAnonymous();

        app.MapGet("/wallet", (User me, PaymentService payments) => payments.Wallet(me));
        app.MapPost("/wallet/pay-debt", (User me, PaymentService payments) => payments.PayDebt(me));
        app.MapPost("/wallet/code", async (User me, Otp otp) => Auth.Sent(await otp.Send(me.Phone, Otp.Withdraw)))
            .RequireRateLimiting("login");
        app.MapPost("/wallet/withdraw", (User me, Withdrawal b, PaymentService payments) =>
            payments.Withdraw(me, b.Key, b.Amount, new PayoutTo(b.Method, b.Number, b.Holder, b.Bank), b.Code));

        if (!config.DevMode || !config.FakePayments) return;
        // Stands in for the payment company's page.
        app.MapPost("/dev/pay/{id:guid}", async (Guid id, User me, Db db, PaymentService payments, IPaymentProvider provider) =>
        {
            var amount = await db.Read(sql => sql.Value<long?>(
                """
                SELECT p.amount FROM payments p LEFT JOIN shipments s ON s.id = p.shipment_id
                WHERE p.id = @id AND @me IN (s.buyer_id, p.payer_id)
                """, new { id = id.ToString(), me = me.Id }));
            if (amount is null || provider is not FakePaymentProvider fake) throw new AppError("not_found");
            var raw = JsonSerializer.Serialize(new PaymentNews(id.ToString(), amount.Value, true, $"fake-{id}"), JsonSerializerOptions.Web);
            await payments.Webhook(Encoding.UTF8.GetBytes(raw), fake.Sign(raw));
            return Results.NoContent();
        });
    }
}
