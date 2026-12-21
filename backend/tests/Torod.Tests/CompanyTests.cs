using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using MySqlConnector;
using Torod.Api;
using Xunit;

namespace Torod.Tests;

/// <summary>Answers like Paymob or SMS Misr would, from their documentation, and remembers what was asked.</summary>
internal sealed class Company : HttpMessageHandler
{
    private readonly Dictionary<string, Queue<Func<HttpResponseMessage>>> _replies = [];
    public List<(string Path, string? Auth, string Body)> Calls { get; } = [];

    public Company Reply(string path, string json, int status = 200)
    {
        On(path).Enqueue(() => new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(json) });
        return this;
    }

    public Company TimesOut(string path)
    {
        On(path).Enqueue(() => throw new TaskCanceledException("timeout"));
        return this;
    }

    private Queue<Func<HttpResponseMessage>> On(string path)
    {
        if (!_replies.TryGetValue(path, out var queue)) _replies[path] = queue = new();
        return queue;
    }

    public int Times(string path) => Calls.Count(c => c.Path == path);

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
    {
        var path = request.RequestUri!.AbsolutePath;
        Calls.Add((path, request.Headers.Authorization?.ToString(), request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancel)));
        Assert.True(_replies.TryGetValue(path, out var queue) && queue.Count > 0, $"unexpected call to {path}");
        return queue!.Dequeue()();
    }
}

public sealed class CompanyTests
{
    private const string Refund = "/api/acceptance/void_refund/refund", Payment = "/api/acceptance/transactions/77",
        Send = "/api/secure/disburse/", Find = "/api/secure/transaction/inquire/by-reference/", Budget = "/api/secure/budget/inquire/",
        Lost = "/api/ecommerce/orders/transaction_inquiry";
    private static readonly PayoutTo Wallet = new("vodafone", "+201012345678", null, null);

    private static AppConfig Config(string? secretKey = null, bool live = false, bool dev = false) => new()
    {
        Secret = "a-real-secret-a-real-secret-a-real-secret", Sms = "smsmisr", Payments = "paymob", PublicUrl = "https://api.example.com",
        Live = live, DevMode = dev,
        SmsMisr = new SmsMisrConfig { Username = "u", Password = "p", Sender = "s", Template = "t" },
        Paymob = new PaymobConfig
        {
            SecretKey = secretKey ?? "egy_sk_test_1", PublicKey = "egy_pk_test_1", ApiKey = "k", HmacSecret = "hmac-secret",
            Integrations = [4097558, 5], BillingEmail = "pay@example.com", PayoutsUrl = "https://payouts.example.com",
            PayoutsClientId = "i", PayoutsClientSecret = "s", PayoutsUsername = "u", PayoutsPassword = "p",
        },
    };

    private static (Company, PaymobProvider) Paymob()
    {
        var company = new Company().Reply("/api/auth/tokens", """{"token":"T"}""", 201)
            .Reply("/api/secure/o/token/", """{"access_token":"P","expires_in":3600}""");
        return (company, new PaymobProvider(Config(), company));
    }

    /// <summary>The example in Paymob's documentation.</summary>
    private static JsonObject Transaction() => new()
    {
        ["id"] = 192036465, ["pending"] = false, ["amount_cents"] = 100000, ["success"] = true, ["is_auth"] = false, ["is_capture"] = false,
        ["is_standalone_payment"] = true, ["is_voided"] = false, ["is_refunded"] = false, ["is_3d_secure"] = true,
        ["integration_id"] = 4097558, ["has_parent_transaction"] = false, ["order"] = new JsonObject { ["id"] = 217503754 },
        ["created_at"] = "2024-06-13T11:33:44.592345", ["currency"] = "EGP", ["error_occured"] = false, ["owner"] = 302852,
        ["source_data"] = new JsonObject { ["pan"] = "2346", ["type"] = "card", ["sub_type"] = "MasterCard" },
    };

    private static WebhookReading Read(PaymobProvider paymob, JsonObject t, string? signature = null)
    {
        using var parsed = System.Text.Json.JsonDocument.Parse(t.ToJsonString());
        signature ??= Convert.ToHexString(HMACSHA512.HashData("hmac-secret"u8, Encoding.UTF8.GetBytes(PaymobProvider.SignedText(parsed.RootElement))));
        return paymob.ReadWebhook(Encoding.UTF8.GetBytes(new JsonObject { ["type"] = "TRANSACTION", ["obj"] = t.DeepClone() }.ToJsonString()), signature);
    }

    [Fact]
    public void The_signed_text_matches_paymobs_documentation()
    {
        using var t = System.Text.Json.JsonDocument.Parse(Transaction().ToJsonString());
        Assert.Equal(
            "1000002024-06-13T11:33:44.592345EGPfalsefalse1920364654097558truefalsefalsefalsetruefalse217503754302852false2346MasterCardcardtrue",
            PaymobProvider.SignedText(t.RootElement));
    }

    [Fact]
    public void Paid_news_is_read_and_forged_news_refused()
    {
        var (_, paymob) = Paymob();
        Assert.Equal(new PaymentNews(null, 100_000, true, "192036465", "217503754"), Read(paymob, Transaction()).News);
        Assert.False(Read(paymob, Transaction(), new string('a', 128)).Genuine);
        Assert.False(Read(paymob, Transaction(), "").Genuine);
        Assert.False(paymob.ReadWebhook("not json"u8.ToArray(), "").Genuine);
        Assert.False(paymob.ReadWebhook("[]"u8.ToArray(), "").Genuine);
        var failed = Transaction();
        failed["success"] = false;
        Assert.False(Read(paymob, failed).News!.Ok);
    }

    [Theory]
    [InlineData("pending", "true"), InlineData("has_parent_transaction", "true"), InlineData("is_voided", "true"), InlineData("is_auth", "true")]
    [InlineData("currency", "\"USD\""), InlineData("integration_id", "999")]
    public void Genuine_messages_that_are_not_a_payment_to_us_change_nothing(string field, string value)
    {
        var (_, paymob) = Paymob();
        var t = Transaction();
        t[field] = JsonNode.Parse(value);
        Assert.Equal(new WebhookReading(true), Read(paymob, t));
    }

    [Fact]
    public async Task A_payment_page_is_opened()
    {
        var (company, paymob) = Paymob();
        company.Reply("/v1/intention/", """{"id":"pi_test_1","intention_order_id":217503754,"client_secret":"egy_csk_test_x"}""", 201);
        var page = await paymob.Checkout(new CheckoutFor("p1", 9, 112_500, "+201012345678", "منى", TimeSpan.FromMinutes(15)));
        Assert.Equal(new Checkout("https://accept.paymob.com/unifiedcheckout/?publicKey=egy_pk_test_1&clientSecret=egy_csk_test_x", "217503754"), page);
        var (_, auth, body) = Assert.Single(company.Calls);
        Assert.Equal("Token egy_sk_test_1", auth);
        var sent = JsonNode.Parse(body)!;
        Assert.Equal((112_500, 112_500, 900), ((long)sent["amount"]!, (long)sent["items"]![0]!["amount"]!, (int)sent["expiration"]!));
        Assert.StartsWith("p1-", (string)sent["special_reference"]!);
        Assert.Equal("https://api.example.com/webhooks/payment", (string)sent["notification_url"]!);
        Assert.Equal(("منى", "Now"), ((string)sent["billing_data"]!["first_name"]!, (string)sent["billing_data"]!["last_name"]!));
    }

    [Fact]
    public async Task Lost_news_is_found_by_order()
    {
        var (company, paymob) = Paymob();
        company.Reply(Lost, """{"detail":"Not found."}""", 404).Reply(Lost, Transaction().ToJsonString()).Reply(Lost, Transaction().ToJsonString());
        Assert.Null(await paymob.FindPayment("217503754"));
        Assert.Equal("192036465", (await paymob.FindPayment("217503754"))!.Ref);
        Assert.Null(await paymob.FindPayment("another"));
        Assert.Equal(1, company.Times("/api/auth/tokens"));
    }

    [Fact]
    public async Task A_refund_that_timed_out_is_not_sent_twice()
    {
        var (company, paymob) = Paymob();
        company.TimesOut(Refund).Reply(Payment, """{"success":true,"amount_cents":1000,"refunded_amount_cents":600}""");
        await Assert.ThrowsAnyAsync<Exception>(() => paymob.Refund("k", "77", 600, again: false));
        Assert.Equal(new TransferResult(), await paymob.Refund("k", "77", 600, again: true));
        Assert.Equal(1, company.Times(Refund));

        company.Reply(Payment, """{"success":true,"amount_cents":1000,"refunded_amount_cents":0}""")
            .Reply(Refund, """{"success":true,"pending":false}""", 201);
        Assert.Equal(new TransferResult(), await paymob.Refund("k", "77", 600, again: true));
        company.Reply(Refund, """{"message":"insufficient balance"}""", 400);
        Assert.NotNull((await paymob.Refund("k", "77", 600, again: false)).Error);
        company.Reply(Refund, "oops", 502);
        await Assert.ThrowsAnyAsync<Exception>(() => paymob.Refund("k", "77", 600, again: false));
    }

    [Fact]
    public async Task A_payout_that_timed_out_is_not_sent_twice()
    {
        var (company, paymob) = Paymob();
        company.Reply(Budget, """{"current_budget":"Your current budget is 1,888.25 LE"}""").TimesOut(Send)
            .Reply(Find, """{"results":[{"disbursement_status":"successful","status_code":"200"}]}""");
        Assert.Equal(188_825, await paymob.PayoutBudget());
        await Assert.ThrowsAnyAsync<Exception>(() => paymob.Payout("k", Wallet, 9_056, again: false));
        Assert.Equal(new TransferResult(), await paymob.Payout("k", Wallet, 9_056, again: true));
        Assert.Equal(1, company.Times(Send));
        var sent = JsonNode.Parse(company.Calls.Single(c => c.Path == Send).Body)!;
        Assert.Equal(("90.56", "01012345678", "k"), ((string)sent["amount"]!, (string)sent["msisdn"]!, (string)sent["client_reference_id"]!));
        Assert.True((bool)sent["customer_bears_fees"]!);
    }

    [Theory]
    [InlineData("""{"disbursement_status":"success","status_code":"200"}""", "done")]
    [InlineData("""{"disbursement_status":"failed","status_code":"618","status_description":"no wallet"}""", "refused")]
    [InlineData("""{"disbursement_status":"failed","status_code":"504"}""", "waiting")]
    [InlineData("""{"disbursement_status":"pending","status_code":"8000"}""", "waiting")]
    [InlineData("""{"surprise":true}""", "waiting")]
    public async Task A_payout_reply_is_final_only_when_it_is_clear(string reply, string expected)
    {
        var (company, paymob) = Paymob();
        company.Reply(Budget, """{"current_budget":"Your current budget is 1000 LE"}""").Reply(Send, reply);
        var r = await paymob.Payout("k", new PayoutTo("instant_bank", "EG380019000500000000263180002", "Mona Ahmed", "NBE"), 50_000, again: false);
        Assert.Equal(expected, r.Waiting is not null ? "waiting" : r.Error is not null ? "refused" : "done");
    }

    [Fact]
    public async Task An_empty_payouts_account_makes_withdrawals_wait()
    {
        var (company, paymob) = Paymob();
        company.Reply(Budget, """{"current_budget":"Your current budget is 10.00 LE"}""");
        Assert.NotNull((await paymob.Payout("k", Wallet, 9_000, again: false)).Waiting);
        Assert.Equal(0, company.Times(Send));
    }

    [Fact]
    public async Task A_refused_repeat_of_a_payout_that_went_through_counts_as_done()
    {
        var (company, paymob) = Paymob();
        company.Reply(Budget, "", 429).Reply(Send, """{"client_reference_id":["already exists"]}""", 400)
            .Reply(Find, """{"results":[{"disbursement_status":"successful"}]}""");
        Assert.Equal(new TransferResult(), await paymob.Payout("k", Wallet, 9_000, again: false));
    }

    [Fact]
    public async Task A_message_counts_as_sent_only_with_their_success_code()
    {
        var company = new Company().Reply("/api/OTP/", """{"code":4901,"SMSID":"1"}""").Reply("/api/OTP/", """{"Code":"4903"}""")
            .Reply("/api/OTP/", "<html>").TimesOut("/api/OTP/");
        var sms = new SmsMisrSender(Config(), company);
        await sms.Send("+201012345678", "123456");
        Assert.Contains("environment=2", company.Calls[0].Body);
        Assert.Contains("mobile=201012345678", company.Calls[0].Body);
        for (var i = 0; i < 3; i++) await Assert.ThrowsAnyAsync<Exception>(() => sms.Send("+201012345678", "123456"));
    }

    [Fact]
    public void Unsafe_settings_stop_the_server_from_starting()
    {
        Config().Validate(production: true);
        Config("egy_sk_live_1", live: true).Validate(production: true);
        void Refused(string about, AppConfig c, bool production = true) =>
            Assert.Contains(about, Assert.Throws<InvalidOperationException>(() => c.Validate(production)).Message);
        Refused("test key", Config(live: true));
        Refused("live key", Config("egy_sk_live_1"));
        Refused("DevMode", Config(dev: true));
        Refused("real companies", new AppConfig { Secret = Config().Secret });
        Refused("SecretKey", Config(" "));
    }

    [Fact]
    public async Task A_database_from_before_real_money_is_updated_and_keeps_its_data()
    {
        const string server = "Server=127.0.0.1;Port=3307;User ID=root", name = "torod_test_old";
        async Task Old(string sql, string database = "")
        {
            await using var connection = new MySqlConnection($"{server};Database={database}");
            await connection.OpenAsync();
            await using var command = new MySqlCommand(sql, connection);
            await command.ExecuteNonQueryAsync();
        }
        await Old($"DROP DATABASE IF EXISTS {name}; CREATE DATABASE {name} CHARACTER SET utf8mb4");
        using var schema = new StreamReader(typeof(Db).Assembly.GetManifestResourceStream("schema.sql")!);
        await Old(await schema.ReadToEndAsync(TestContext.Current.CancellationToken), name);
        await Old("""
            INSERT INTO users (id, phone) VALUES (1, '+201000000001');
            INSERT INTO transfers (id, kind, user_id, destination, amount) VALUES ('old', 'payout', 1, '01012345678', 5000)
            """, name);
        // Two servers start at once, and one starts again later.
        var both = await Task.WhenAll(Db.Open($"{server};Database={name}"), Db.Open($"{server};Database={name}"));
        foreach (var opened in both) await opened.DisposeAsync();
        await using (var db = await Db.Open($"{server};Database={name}"))
        {
            Assert.Equal(5000, await db.Read(sql => sql.Value<long>("SELECT amount FROM transfers WHERE id = 'old' AND tries = 0 AND method IS NULL")));
            Assert.Equal(Migrations.All.Length, await db.Read(sql => sql.Value<int>("SELECT COUNT(*) FROM migrations")));
        }
        await Old($"DROP DATABASE {name}");
    }
}
