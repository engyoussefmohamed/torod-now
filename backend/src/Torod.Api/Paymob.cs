using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Torod.Api;

/// <summary>
/// Paymob: "Accept" takes the money in, and "Payouts", a separate account with its own balance, sends it out.
/// Docs: https://developers.paymob.com/paymob-docs
/// </summary>
public sealed partial class PaymobProvider : IPaymentProvider
{
    private readonly PaymobConfig _paymob;
    private readonly string _publicUrl;
    private readonly HttpClient _accept;
    private readonly HttpClient _payouts;
    private readonly Token _acceptToken;
    private readonly Token _payoutsToken;

    public PaymobProvider(AppConfig config, HttpMessageHandler? handler = null)
    {
        _paymob = config.Paymob;
        _publicUrl = config.PublicUrl.TrimEnd('/');
        HttpClient Client(string address) => new(handler ?? new SocketsHttpHandler { PooledConnectionLifetime = TimeSpan.FromMinutes(5) })
        {
            BaseAddress = new Uri(address), Timeout = TimeSpan.FromSeconds(30),
        };
        _accept = Client("https://accept.paymob.com/");
        _payouts = Client(_paymob.PayoutsUrl.TrimEnd('/') + "/");
        _acceptToken = new Token(async () =>
        {
            using var request = Request(HttpMethod.Post, "api/auth/tokens", new { api_key = _paymob.ApiKey });
            return Text(Ok(await Send(_accept, request)), "token");
        });
        _payoutsToken = new Token(async () =>
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, "api/secure/o/token/");
            request.Content = new FormUrlEncodedContent(new Dictionary<string, string>
            {
                ["client_id"] = _paymob.PayoutsClientId, ["client_secret"] = _paymob.PayoutsClientSecret,
                ["username"] = _paymob.PayoutsUsername, ["password"] = _paymob.PayoutsPassword, ["grant_type"] = "password",
            });
            return Text(Ok(await Send(_payouts, request)), "access_token");
        });
    }

    // ---- money in ----

    public async Task<Checkout> Checkout(CheckoutFor order)
    {
        var name = order.Name.Split(' ', 2, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        static string Short(string text) => text.Length > 50 ? text[..50] : text;
        var body = new Dictionary<string, object>
        {
            ["amount"] = order.Amount, ["currency"] = "EGP", ["payment_methods"] = _paymob.Integrations,
            ["items"] = new[] { new { name = order.ShipmentId is null ? "Torod Now balance" : $"Torod Now shipment {order.ShipmentId}", amount = order.Amount, quantity = 1 } },
            ["billing_data"] = new
            {
                first_name = Short(name.ElementAtOrDefault(0) ?? "Torod"), last_name = Short(name.ElementAtOrDefault(1) ?? "Now"),
                phone_number = order.Phone, email = _paymob.BillingEmail,
            },
            // Different every time: a try that timed out here may still exist on their side.
            ["special_reference"] = $"{order.PaymentId}-{Guid.NewGuid().ToString("N")[..8]}",
            ["expiration"] = (int)order.OpenFor.TotalSeconds,
        };
        if (_publicUrl.StartsWith("https://"))
        {
            body["notification_url"] = $"{_publicUrl}/webhooks/payment";
            body["redirection_url"] = $"{_publicUrl}/paid";
        }
        using var request = WithSecretKey("v1/intention/", body);
        var made = Ok(await Send(_accept, request));
        string secret = Text(made, "client_secret"), orderRef = Text(made, "intention_order_id");
        // Without the order number we could never tell which payment the news is about.
        if (secret == "" || orderRef == "") throw new HttpRequestException("Paymob's reply has no payment page");
        return new Checkout("https://accept.paymob.com/unifiedcheckout/" +
            $"?publicKey={Uri.EscapeDataString(_paymob.PublicKey)}&clientSecret={Uri.EscapeDataString(secret)}", orderRef);
    }

    /// <summary>The signed fields, in Paymob's order.</summary>
    private static readonly string[] Signed =
    [
        "amount_cents", "created_at", "currency", "error_occured", "has_parent_transaction", "id", "integration_id", "is_3d_secure",
        "is_auth", "is_capture", "is_refunded", "is_standalone_payment", "is_voided", "order.id", "owner", "pending",
        "source_data.pan", "source_data.sub_type", "source_data.type", "success",
    ];

    public static string SignedText(JsonElement transaction) => string.Concat(Signed.Select(f => Text(transaction, f)));

    public WebhookReading ReadWebhook(byte[] raw, string signature)
    {
        try
        {
            using var json = JsonDocument.Parse(raw);
            var transaction = json.RootElement.GetProperty("obj");
            var expected = Convert.ToHexStringLower(HMACSHA512.HashData(
                Encoding.UTF8.GetBytes(_paymob.HmacSecret), Encoding.UTF8.GetBytes(SignedText(transaction))));
            return Auth.Same(expected, signature.ToLowerInvariant())
                ? new WebhookReading(true, NewsFrom(transaction))
                : new WebhookReading(false);
        }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException)
        {
            return new WebhookReading(false);
        }
    }

    /// <summary>Uses signed fields only: our own reference in the message isn't covered by the signature.</summary>
    private PaymentNews? NewsFrom(JsonElement t)
    {
        // Refunds and voids are transactions of their own, with a parent.
        if (Is(t, "pending") || Is(t, "has_parent_transaction") || Is(t, "is_voided") || Is(t, "is_auth")) return null;
        if (Text(t, "currency") != "EGP" || !_paymob.Integrations.Contains(Number(t, "integration_id"))) return null;
        return new PaymentNews(null, Number(t, "amount_cents"), Is(t, "success") && !Is(t, "error_occured"), Text(t, "id"), Text(t, "order.id"));
    }

    public async Task<PaymentNews?> FindPayment(string orderRef)
    {
        // This one wants the token in the body.
        using var request = Request(HttpMethod.Post, "api/ecommerce/orders/transaction_inquiry",
            new { auth_token = await _acceptToken.Get(), order_id = orderRef });
        var reply = await Send(_accept, request);
        if (reply.Status == HttpStatusCode.Unauthorized) _acceptToken.Forget();
        // Nobody tried to pay this order yet.
        if (reply.Status == HttpStatusCode.NotFound) return null;
        var news = NewsFrom(Ok(reply));
        return news?.OrderRef == orderRef ? news : null;
    }

    public async Task<PaymentState?> LookAtPayment(string paymentRef)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, $"api/acceptance/transactions/{Uri.EscapeDataString(paymentRef)}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", await _acceptToken.Get());
        var reply = await Send(_accept, request);
        if (reply.Status == HttpStatusCode.Unauthorized) _acceptToken.Forget();
        if (reply.Status == HttpStatusCode.NotFound) return null;
        var t = Ok(reply);
        return new PaymentState(Number(t, "amount_cents"), Number(t, "refunded_amount_cents"), Is(t, "success"));
    }

    // ---- money out ----

    public async Task<TransferResult> Refund(string key, string paymentRef, long amount, bool again)
    {
        // Their refund has no key against repeats. We make at most one refund per payment,
        // so money already returned on it means our earlier try worked.
        if (again)
        {
            var state = await LookAtPayment(paymentRef) ?? throw new HttpRequestException("the payment is not found");
            if (state.Refunded >= amount) return new TransferResult();
        }
        using var request = WithSecretKey("api/acceptance/void_refund/refund", new { transaction_id = paymentRef, amount_cents = amount });
        var reply = await Send(_accept, request);
        if (Refused(reply)) return new TransferResult(Error: Cut(reply.Raw));
        var t = Ok(reply);
        if (Is(t, "pending")) return new TransferResult(Waiting: "Paymob is still working on it");
        return Is(t, "success") ? new TransferResult() : new TransferResult(Error: Cut(reply.Raw));
    }

    public async Task<TransferResult> Payout(string key, PayoutTo to, long amount, bool again)
    {
        if (again && await FindPayout(key, to.Method) is { } earlier) return earlier;
        // Asked first, so a withdrawal waits for a top-up instead of being refused.
        if (await PayoutBudget() is { } budget && budget < amount)
            return new TransferResult(Waiting: "the Payouts balance is too low, top it up");
        var body = new Dictionary<string, object>
        {
            ["issuer"] = to.Method, ["amount"] = (amount / 100m).ToString("0.00", CultureInfo.InvariantCulture),
            ["client_reference_id"] = key, ["customer_bears_fees"] = true,
        };
        if (to.Method == PayoutTo.BankTransfer)
        {
            body["bank_card_number"] = to.Number;
            body["bank_code"] = to.Bank!;
        }
        else
        {
            body["msisdn"] = "0" + to.Number[^10..]; // 01xxxxxxxxx
        }
        if (to.Holder is not null) body["full_name"] = to.Holder;
        _budget = null;
        var reply = await PayoutsCall(HttpMethod.Post, "api/secure/disburse/", body);
        // The refusal may be about a repeat of a transfer that did go through.
        if (Refused(reply)) return await FindPayout(key, to.Method) ?? new TransferResult(Error: Cut(reply.Raw));
        return ResultOf(Ok(reply));
    }

    public async Task<TransferResult?> FindPayout(string key, string method)
    {
        var body = new { references_list = new[] { key }, bank_transactions = method == PayoutTo.BankTransfer };
        var found = Ok(await PayoutsCall(HttpMethod.Get, "api/secure/transaction/inquire/by-reference/", body)).GetProperty("results");
        return found.GetArrayLength() == 0 ? null : ResultOf(found[0]);
    }

    private static TransferResult ResultOf(JsonElement t)
    {
        var code = Text(t, "status_code");
        var text = Cut($"{Text(t, "disbursement_status")} {code} {Text(t, "status_description")}");
        return Text(t, "disbursement_status").ToLowerInvariant() switch
        {
            "success" or "successful" => new TransferResult(),
            // With these codes even "failed" means "we don't know": the money may have arrived.
            "failed" when code is not ("408" or "424" or "442" or "500" or "501" or "504" or "1705") => new TransferResult(Error: text),
            _ => new TransferResult(Waiting: text),
        };
    }

    private (DateTime At, long Amount)? _budget;

    public async Task<long?> PayoutBudget()
    {
        // They allow this question about once a minute.
        if (_budget is { } known && DateTime.UtcNow - known.At < TimeSpan.FromMinutes(1)) return known.Amount;
        var reply = await PayoutsCall(HttpMethod.Get, "api/secure/budget/inquire/", null);
        if (reply.Status == HttpStatusCode.TooManyRequests) return null;
        // "Your current budget is 888.25 LE"
        var match = AnAmount().Match(Text(Ok(reply), "current_budget"));
        if (!match.Success) return null;
        var amount = (long)(decimal.Parse(match.Value.Replace(",", ""), CultureInfo.InvariantCulture) * 100);
        _budget = (DateTime.UtcNow, amount);
        return amount;
    }

    [GeneratedRegex(@"\d[\d,]*(\.\d+)?")]
    private static partial Regex AnAmount();

    private async Task<Reply> PayoutsCall(HttpMethod method, string path, object? body)
    {
        using var request = Request(method, path, body);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", await _payoutsToken.Get());
        var reply = await Send(_payouts, request);
        if (reply.Status == HttpStatusCode.Unauthorized) _payoutsToken.Forget();
        return reply;
    }

    // ---- calling ----

    private sealed record Reply(HttpStatusCode Status, string Raw);

    /// <summary>Sent whole rather than in chunks, which some gateways refuse.</summary>
    private static HttpRequestMessage Request(HttpMethod method, string path, object? body) => new(method, path)
    {
        Content = body is null ? null : new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json"),
    };

    private HttpRequestMessage WithSecretKey(string path, object body)
    {
        var request = Request(HttpMethod.Post, path, body);
        request.Headers.Authorization = new AuthenticationHeaderValue("Token", _paymob.SecretKey);
        return request;
    }

    private static async Task<Reply> Send(HttpClient client, HttpRequestMessage request)
    {
        using var response = await client.SendAsync(request);
        return new Reply(response.StatusCode, await response.Content.ReadAsStringAsync());
    }

    /// <summary>A clear no: asking the same again would get the same answer.</summary>
    private static bool Refused(Reply r) =>
        r.Status is HttpStatusCode.BadRequest or HttpStatusCode.NotFound or HttpStatusCode.NotAcceptable or HttpStatusCode.UnprocessableEntity;

    private static JsonElement Ok(Reply r)
    {
        if ((int)r.Status is < 200 or > 299) throw new HttpRequestException($"Paymob answered {(int)r.Status}: {Cut(r.Raw)}");
        using var json = JsonDocument.Parse(r.Raw);
        return json.RootElement.Clone();
    }

    private static string Cut(string text) => text.Length > 200 ? text[..200] : text;

    /// <summary>A value as Paymob signs it: true, 100000, some text. The path may go one level down.</summary>
    private static string Text(JsonElement from, string path)
    {
        foreach (var part in path.Split('.'))
        {
            // "order" is sometimes only the number itself.
            if (from.ValueKind != JsonValueKind.Object) return part == "id" ? from.ToString() : "";
            if (!from.TryGetProperty(part, out from)) return "";
        }
        return from.ValueKind switch
        {
            JsonValueKind.String => from.GetString()!,
            JsonValueKind.Null => "",
            _ => from.GetRawText(),
        };
    }

    private static bool Is(JsonElement from, string name) => Text(from, name).Equals("true", StringComparison.OrdinalIgnoreCase);

    private static long Number(JsonElement from, string name) =>
        decimal.TryParse(Text(from, name), CultureInfo.InvariantCulture, out var n) ? (long)n : 0;

    /// <summary>A login token, kept for most of its hour.</summary>
    private sealed class Token(Func<Task<string>> ask)
    {
        private readonly SemaphoreSlim _one = new(1);
        private string _value = "";
        private DateTime _until;

        public async Task<string> Get()
        {
            await _one.WaitAsync();
            try
            {
                if (_until < DateTime.UtcNow)
                {
                    _value = await ask();
                    _until = DateTime.UtcNow.AddMinutes(45);
                }
                return _value;
            }
            finally
            {
                _one.Release();
            }
        }

        public void Forget() => _until = default;
    }
}
