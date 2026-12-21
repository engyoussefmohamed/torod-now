using System.Collections.Concurrent;
using System.Text;
using System.Text.Json;

namespace Torod.Api;

public sealed record PaymentNews(string PaymentId, long Amount, bool Ok, string Ref);

/// <param name="Error">Set for a final no. Anything uncertain, like a timeout, must be thrown: it is tried again with the same key.</param>
public sealed record TransferResult(string? Error = null);

/// <summary>Everything the system asks of the licensed payment company.</summary>
public interface IPaymentProvider
{
    /// <summary>The address of the page where the buyer pays.</summary>
    Task<string> Checkout(string paymentId, long amount);

    /// <summary>Checks the signature; null if it isn't genuine.</summary>
    PaymentNews? ReadWebhook(byte[] raw, string signature);

    Task<TransferResult> Refund(string key, string paymentRef, long amount);
    Task<TransferResult> Payout(string key, string destination, long amount);
}

public sealed class FakePaymentProvider(AppConfig config) : IPaymentProvider
{
    /// <summary>What "left" through the company, by key. Tests read it.</summary>
    public ConcurrentDictionary<string, long> Sent { get; } = new();
    public Func<TransferResult>? NextTransfer { get; set; }

    public Task<string> Checkout(string paymentId, long amount) => Task.FromResult($"/dev/pay/{paymentId}");

    public string Sign(string raw) => Auth.Hmac($"webhook:{config.Secret}", raw);

    public PaymentNews? ReadWebhook(byte[] raw, string signature)
    {
        var text = Encoding.UTF8.GetString(raw);
        return Auth.Same(Sign(text), signature) ? JsonSerializer.Deserialize<PaymentNews>(text, JsonSerializerOptions.Web) : null;
    }

    private Task<TransferResult> Transfer(string key, long amount)
    {
        var next = NextTransfer;
        NextTransfer = null;
        var result = next?.Invoke() ?? new TransferResult();
        if (result.Error is null) Sent[key] = amount;
        return Task.FromResult(result);
    }

    public Task<TransferResult> Refund(string key, string paymentRef, long amount) => Transfer(key, amount);
    public Task<TransferResult> Payout(string key, string destination, long amount) => Transfer(key, amount);
}

public sealed class PaymentService(Db db, ShipmentService shipments, IPaymentProvider provider, ILogger<PaymentService> log)
{
    private sealed record PaymentRow(string Id, long ShipmentId, long OfferId, long Amount, string Status);

    public async Task<object> Pay(User me, long shipmentId)
    {
        var (id, amount) = await db.Tx(async sql =>
        {
            var s = await shipments.Lock(sql, shipmentId);
            if (s.BuyerId != me.Id) throw new AppError("not_found");
            if (s.Status != "awaiting_payment") throw new AppError("wrong_status", new { status = s.Status });
            var due = new { s.Id, s.OfferId, s.BuyerTotal, fresh = Guid.NewGuid().ToString() };
            var open = await sql.Value<string>(
                """
                SELECT id FROM payments
                WHERE shipment_id = @Id AND offer_id = @OfferId AND amount = @BuyerTotal AND status = 'pending' LIMIT 1
                """, due);
            if (open is null)
                await sql.Run("INSERT INTO payments (id, shipment_id, offer_id, amount) VALUES (@fresh, @Id, @OfferId, @BuyerTotal)", due);
            return (open ?? due.fresh, s.BuyerTotal!.Value);
        });
        return new { paymentId = id, amount, url = await provider.Checkout(id, amount) };
    }

    public async Task Webhook(byte[] raw, string signature)
    {
        var news = provider.ReadWebhook(raw, signature) ?? throw new AppError("bad_signature");
        var shipmentId = await db.Read(sql => sql.Value<long?>(
            "SELECT shipment_id FROM payments WHERE id = @PaymentId", new { news.PaymentId })) ?? throw new AppError("not_found");
        await db.Tx(async sql =>
        {
            var s = await shipments.Lock(sql, shipmentId);
            var p = (await sql.One<PaymentRow>(
                "SELECT id, shipment_id, offer_id, amount, status FROM payments WHERE id = @PaymentId FOR UPDATE", new { news.PaymentId }))!;
            if (p.Status == "succeeded") return; // the same news again
            if (news.Ok) Check.That(news.Amount > 0, "amount", "more than zero");
            await sql.Run("UPDATE payments SET status = @status, provider_ref = @Ref WHERE id = @Id",
                new { status = news.Ok ? "succeeded" : "failed", news.Ref, p.Id });
            if (!news.Ok) return;

            await Ledger.Write(sql, $"payment:{p.Id}:in", s.Id,
                [new Post("provider", null, -news.Amount), new Post("escrow", s.Id, news.Amount)]);
            if (s.Status == "awaiting_payment" && s.OfferId == p.OfferId && news.Amount == p.Amount && news.Amount == s.BuyerTotal)
            {
                await shipments.Funded(sql, s, p.Id);
                return;
            }
            // Paid too late, twice, or the wrong amount: it goes straight back.
            await Ledger.Write(sql, $"payment:{p.Id}:back", s.Id,
                [new Post("escrow", s.Id, -news.Amount), new Post("provider", null, news.Amount)]);
            await ShipmentService.Refund(sql, s.BuyerId, p.Id, news.Amount);
        });
    }

    public Task<object> Wallet(User me) => db.Read<object>(async sql => new
    {
        balance = await Ledger.Balance(sql, me.Id),
        history = await sql.Rows(
            """
            SELECT t.ref, t.shipment_id AS shipmentId, e.amount, t.created_at AS at FROM ledger_entries e
            JOIN ledger_txns t ON t.id = e.txn_id
            WHERE e.account = 'user' AND e.owner_id = @Id ORDER BY e.id DESC LIMIT 100
            """, new { me.Id }),
        transfers = await sql.Rows(
            """
            SELECT id, kind, amount, status, created_at AS at FROM transfers
            WHERE user_id = @Id ORDER BY created_at DESC LIMIT 50
            """, new { me.Id }),
    });

    private sealed record Earlier(long? UserId, long Amount, string? Destination);

    /// <summary>The key comes from the app, so pressing twice or retrying on a bad network withdraws once.</summary>
    public async Task<object> Withdraw(User me, Guid key, long amount, string destination)
    {
        Check.Amount(amount, "amount", 1000);
        var to = Check.Text(destination, "destination", 8, 120);
        var id = key.ToString();
        await db.Tx(async sql =>
        {
            await sql.Value<long>("SELECT id FROM users WHERE id = @Id FOR UPDATE", new { me.Id });
            var earlier = await sql.One<Earlier>("SELECT user_id, amount, destination FROM transfers WHERE id = @id", new { id });
            if (earlier is not null)
            {
                Check.That(earlier == new Earlier(me.Id, amount, to), "key", "already used");
                return;
            }
            if (await Ledger.Balance(sql, me.Id) < amount) throw new AppError("low_balance");
            await Ledger.Write(sql, $"transfer:{id}:out", null, [new Post("user", me.Id, -amount), new Post("provider", null, amount)]);
            await sql.Run("INSERT INTO transfers (id, kind, user_id, destination, amount) VALUES (@id, 'payout', @me, @to, @amount)",
                new { id, me = me.Id, to, amount });
        });
        return await Wallet(me);
    }

    private sealed record TransferRow(string Id, string Kind, long? UserId, string? Destination, long Amount, string? ProviderRef);

    /// <summary>Sends refunds and withdrawals. A row stuck for 5 minutes is sent again with the same key.</summary>
    public async Task SendTransfers()
    {
        const string due = "(status = 'pending' OR (status = 'processing' AND claimed_at < NOW(3) - INTERVAL 5 MINUTE))";
        foreach (var id in await db.Read(sql => sql.All<string>($"SELECT id FROM transfers WHERE {due} LIMIT 50")))
        {
            var claimed = await db.Read(sql => sql.Run(
                $"UPDATE transfers SET status = 'processing', claimed_at = NOW(3) WHERE id = @id AND {due}", new { id }));
            if (claimed == 0) continue;
            var t = (await db.Read(sql => sql.One<TransferRow>(
                """
                SELECT t.id, t.kind, t.user_id, t.destination, t.amount, p.provider_ref
                FROM transfers t LEFT JOIN payments p ON p.id = t.payment_id WHERE t.id = @id
                """, new { id })))!;
            TransferResult result;
            try
            {
                result = t.Kind == "refund"
                    ? await provider.Refund(id, t.ProviderRef!, t.Amount)
                    : await provider.Payout(id, t.Destination!, t.Amount);
            }
            catch (Exception e)
            {
                log.LogWarning(e, "transfer {Id} is unsure and will be tried again", id);
                await db.Read(sql => sql.Run("UPDATE transfers SET error = LEFT(@error, 300) WHERE id = @id", new { error = e.Message, id }));
                continue;
            }
            await db.Tx(sql => Finish(sql, t, result));
        }
    }

    private static async Task Finish(Sql sql, TransferRow t, TransferResult result)
    {
        var status = await sql.Value<string>("SELECT status FROM transfers WHERE id = @Id FOR UPDATE", new { t.Id });
        if (status != "processing") return;
        await sql.Run("UPDATE transfers SET status = @status, error = LEFT(@Error, 300) WHERE id = @Id",
            new { status = result.Error is null ? "done" : "failed", result.Error, t.Id });
        // A refused withdrawal returns to the balance. A refused refund waits for staff.
        if (result.Error is not null && t.Kind == "payout")
            await Ledger.Write(sql, $"transfer:{t.Id}:back", null,
                [new Post("provider", null, -t.Amount), new Post("user", t.UserId, t.Amount)]);
    }
}

public static class PaymentEndpoints
{
    public sealed record Withdrawal(Guid Key, long Amount, string Destination);

    public static void Map(IEndpointRouteBuilder app, AppConfig config)
    {
        app.MapPost("/webhooks/payment", async (HttpRequest request, PaymentService payments) =>
        {
            using var raw = new MemoryStream();
            await request.Body.CopyToAsync(raw);
            await payments.Webhook(raw.ToArray(), request.Headers["x-signature"].ToString());
            return Results.NoContent();
        }).AllowAnonymous();

        app.MapGet("/wallet", (User me, PaymentService payments) => payments.Wallet(me));
        app.MapPost("/wallet/withdraw", (User me, Withdrawal b, PaymentService payments) =>
            payments.Withdraw(me, b.Key, b.Amount, b.Destination));

        if (!config.DevMode) return;
        // Stands in for the payment company's page.
        app.MapPost("/dev/pay/{id:guid}", async (Guid id, User me, Db db, PaymentService payments, IPaymentProvider provider) =>
        {
            var amount = await db.Read(sql => sql.Value<long?>(
                """
                SELECT p.amount FROM payments p JOIN shipments s ON s.id = p.shipment_id
                WHERE p.id = @id AND s.buyer_id = @me
                """, new { id = id.ToString(), me = me.Id }));
            if (amount is null || provider is not FakePaymentProvider fake) throw new AppError("not_found");
            var raw = JsonSerializer.Serialize(new PaymentNews(id.ToString(), amount.Value, true, $"fake-{id}"), JsonSerializerOptions.Web);
            await payments.Webhook(Encoding.UTF8.GetBytes(raw), fake.Sign(raw));
            return Results.NoContent();
        });
    }
}
