using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using MySqlConnector;
using Torod.Api;
using Xunit;

namespace Torod.Tests;

public sealed record Person(long Id, string Phone, string Token);
public sealed record Reply(int Status, JsonNode? Body);
public sealed record Deal(long Id, Person Seller, Person Buyer, Person Carrier, long Amount = 0);
public sealed record Ending(long Refund, long Seller, long Carrier, long Platform, long Held);

/// <summary>The real app on a database only tests use, and the steps people take in it.</summary>
public sealed class World : WebApplicationFactory<Program>, IAsyncLifetime
{
    // Always the project's own MySQL on port 3307.
    private const string MySql = "Server=127.0.0.1;Port=3307;User ID=root";
    private const string Name = "torod_test";
    public const long Goods = 100_000, Fee = 10_000;

    public string Uploads { get; } = Directory.CreateTempSubdirectory("torod-").FullName;
    public HttpClient Http { get; private set; } = null!;
    public Person Staff { get; private set; } = null!;
    public Db Db => Services.GetRequiredService<Db>();
    public ShipmentService Shipments => Services.GetRequiredService<ShipmentService>();
    public PaymentService Payments => Services.GetRequiredService<PaymentService>();
    public FakePaymentProvider Provider => (FakePaymentProvider)Services.GetRequiredService<IPaymentProvider>();
    private int _nextPhone = 10_000_000;

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Testing");
        builder.UseSetting("ConnectionStrings:Db", $"{MySql};Database={Name}");
        builder.UseSetting("App:DevMode", "true");
        builder.UseSetting("App:Secret", "test-secret-test-secret-test-secret");
        builder.UseSetting("App:UploadDir", Uploads);
        builder.UseSetting("App:LoginsPerIp", "100000");
        builder.UseSetting("App:Workers", "false"); // tests run the jobs themselves
    }

    public async ValueTask InitializeAsync()
    {
        await using (var connection = new MySqlConnection(MySql))
        {
            await connection.OpenAsync();
            await using var drop = new MySqlCommand($"DROP DATABASE IF EXISTS {Name}", connection);
            await drop.ExecuteNonQueryAsync();
        }
        Http = CreateClient();
        Staff = await WithRole("staff");
    }

    public override async ValueTask DisposeAsync()
    {
        await base.DisposeAsync();
        Directory.Delete(Uploads, recursive: true);
    }

    // ---- calls ----

    public async Task<HttpResponseMessage> Send(Person? who, string method, string path, HttpContent? content = null)
    {
        using var request = new HttpRequestMessage(new HttpMethod(method), path) { Content = content };
        if (who is not null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", who.Token);
        return await Http.SendAsync(request);
    }

    public async Task<Reply> Call(Person? who, string method, string path, object? body = null)
    {
        using var response = await Send(who, method, path, body is null ? null : JsonContent.Create(body));
        var text = await response.Content.ReadAsStringAsync();
        return new Reply((int)response.StatusCode, text.Length == 0 ? null : JsonNode.Parse(text));
    }

    public async Task<JsonNode> Ok(Person? who, string method, string path, object? body = null)
    {
        var r = await Call(who, method, path, body);
        Assert.True(r.Status < 300, $"{method} {path} -> {r.Status} {r.Body}");
        return r.Body ?? new JsonObject();
    }

    public async Task Fails(string code, Person? who, string method, string path, object? body = null)
    {
        var r = await Call(who, method, path, body);
        Assert.True((string?)r.Body?["code"] == code, $"expected {code}: {method} {path} -> {r.Status} {r.Body}");
    }

    public Task<int> Sql(string sql, object? args = null) => Db.Read(s => s.Run(sql, args));
    public Task<T?> Value<T>(string sql, object? args = null) => Db.Read(s => s.Value<T>(sql, args));

    // ---- people ----

    public string NewPhone(string start = "010") => start + Interlocked.Increment(ref _nextPhone);

    public async Task<Person> Person()
    {
        var phone = NewPhone();
        var code = (string)(await Ok(null, "POST", "/auth/start", new { phone }))["devCode"]!;
        var token = (string)(await Ok(null, "POST", "/auth/verify", new { phone, code }))["token"]!;
        var me = new Person(0, phone, token);
        return me with { Id = (long)(await Ok(me, "GET", "/me"))["id"]! };
    }

    public async Task<Person> WithRole(string role)
    {
        var p = await Person();
        await Sql("UPDATE users SET role = @role WHERE id = @Id", new { role, p.Id });
        return p;
    }

    private static readonly byte[] Png = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3];

    public async Task<Reply> Upload(Person who, byte[]? bytes = null)
    {
        using var form = new MultipartFormDataContent { { new ByteArrayContent(bytes ?? Png), "file", "x.png" } };
        using var response = await Send(who, "POST", "/files", form);
        return new Reply((int)response.StatusCode, JsonNode.Parse(await response.Content.ReadAsStringAsync()));
    }

    public async Task<string> Photo(Person who) => (string)(await Upload(who)).Body!["id"]!;

    public async Task<Person> NewCarrier()
    {
        var c = await Person();
        var file = await Photo(c);
        await Ok(c, "POST", "/carrier", new { idFront = file, idBack = file, selfie = file });
        var mine = await Ok(c, "POST", "/carrier/vehicles", new { kind = "suzuki", plate = "س ص ع 123", licence = file });
        await Ok(Staff, "PATCH", $"/admin/carriers/{c.Id}", new { status = "approved" });
        await Ok(Staff, "PATCH", $"/admin/vehicles/{mine["vehicles"]![0]!["id"]}", new { status = "approved" });
        return c;
    }

    // ---- deals ----

    public async Task<Dictionary<string, object?>> Draft(Person seller, Person? buyer, string payer, long goods = Goods)
    {
        var draft = new Dictionary<string, object?>
        {
            ["role"] = "seller", ["feePayer"] = payer, ["goodsPrice"] = goods, ["askedFee"] = Fee,
            ["pickup"] = new { lat = 30.0444, lng = 31.2357, address = "وسط البلد، القاهرة" },
            ["dropoff"] = new { lat = 30.0131, lng = 31.2089, address = "الجيزة" },
            ["description"] = "تلاجة مستعملة", ["category"] = "goods", ["weightKg"] = 60, ["vehicleKind"] = "suzuki",
            ["photos"] = new[] { await Photo(seller) },
        };
        if (buyer is not null) draft["otherPhone"] = buyer.Phone;
        return draft;
    }

    public async Task<Deal> OpenDeal(string payer = "buyer")
    {
        var seller = await Person();
        var buyer = await Person();
        var carrier = await NewCarrier();
        var id = (long)(await Ok(seller, "POST", "/shipments", await Draft(seller, buyer, payer)))["id"]!;
        await Ok(buyer, "POST", $"/shipments/{id}/answer", new { accept = true });
        return new Deal(id, seller, buyer, carrier);
    }

    public async Task<Deal> ChosenDeal(string payer = "buyer")
    {
        var d = await OpenDeal(payer);
        await Ok(d.Carrier, "POST", $"/shipments/{d.Id}/offers", new { price = Fee, etaMinutes = 30 });
        var chooser = payer == "seller" ? d.Seller : d.Buyer;
        await Ok(chooser, "POST", $"/shipments/{d.Id}/choose", new { offerId = await FirstOffer(chooser, d.Id), price = Fee });
        return d;
    }

    public async Task<long> FirstOffer(Person who, long id) =>
        (long)(await Ok(who, "GET", $"/shipments/{id}/offers"))[0]!["id"]!;

    /// <summary>A deal paid for and moved on to "funded", "heading", "transit" or "arrived".</summary>
    public async Task<Deal> DealAt(string stage, string payer = "buyer", bool fromWallet = false)
    {
        var d = await ChosenDeal(payer);
        if (fromWallet)
        {
            var due = (long)(await Ok(d.Buyer, "GET", $"/shipments/{d.Id}"))["money"]!["buyerTotal"]!;
            await Earned(d.Buyer, due);
            await Ok(d.Buyer, "POST", $"/shipments/{d.Id}/pay-from-wallet");
            d = d with { Amount = due };
        }
        else
        {
            var due = await Ok(d.Buyer, "POST", $"/shipments/{d.Id}/pay");
            await Ok(d.Buyer, "POST", (string)due["url"]!);
            d = d with { Amount = (long)due["amount"]! };
        }
        if (stage == "funded") return d;
        await Ok(d.Carrier, "POST", $"/shipments/{d.Id}/head");
        if (stage == "heading") return d;
        await Ok(d.Carrier, "POST", $"/shipments/{d.Id}/pickup", new { code = await Code(d.Seller, d), photo = await Photo(d.Carrier) });
        if (stage == "arrived") await Ok(d.Carrier, "POST", $"/shipments/{d.Id}/arrive");
        return d;
    }

    public async Task<string> Code(Person holder, Deal d) => (string)(await Ok(holder, "GET", $"/shipments/{d.Id}/code"))["code"]!;

    public async Task<JsonNode> Deliver(Deal d) =>
        await Ok(d.Carrier, "POST", $"/shipments/{d.Id}/deliver", new { code = await Code(d.Buyer, d) });

    public async Task<string> StatusOf(Deal d) => (string)(await Ok(d.Seller, "GET", $"/shipments/{d.Id}"))["status"]!;
    public async Task<long> BalanceOf(Person p) => (long)(await Ok(p, "GET", "/wallet"))["balance"]!;

    /// <summary>Puts money in someone's wallet, as if from an earlier deal.</summary>
    public Task Earned(Person p, long amount) => Db.Tx(sql => Ledger.Write(sql, $"test:{Guid.NewGuid()}", null,
        [new Post("provider", null, -amount), new Post("user", p.Id, amount)]));

    public async Task<string> WithdrawCode(Person p)
    {
        await Sql("DELETE FROM otps WHERE phone = CONCAT('w', @phone)", new { phone = "+2" + p.Phone });
        return (string)(await Ok(p, "POST", "/wallet/code"))["devCode"]!;
    }

    public async Task Withdraw(Person p, long amount, Guid? key = null) => await Ok(p, "POST", "/wallet/withdraw",
        new { key = key ?? Guid.NewGuid(), amount, method = "vodafone", number = "01012345678", code = await WithdrawCode(p) });

    /// <summary>Where every piastre of one deal ended up.</summary>
    public async Task<Ending> EndingOf(Deal d) => new(
        await Value<long>("SELECT COALESCE(SUM(amount), 0) FROM transfers WHERE kind = 'refund' AND user_id = @Id", new { d.Buyer.Id }),
        await BalanceOf(d.Seller), await BalanceOf(d.Carrier),
        await Value<long>(
            """
            SELECT COALESCE(SUM(e.amount), 0) FROM ledger_entries e JOIN ledger_txns t ON t.id = e.txn_id
            WHERE e.account = 'revenue' AND t.shipment_id = @Id
            """, new { d.Id }),
        await Value<long>("SELECT COALESCE(SUM(amount), 0) FROM ledger_entries WHERE account = 'escrow' AND owner_id = @Id", new { d.Id }));

    public async Task<int> Webhook(object news, string? signature = null)
    {
        var raw = JsonSerializer.Serialize(news);
        using var request = new HttpRequestMessage(HttpMethod.Post, "/webhooks/payment")
        {
            Content = new StringContent(raw, Encoding.UTF8, "application/json"),
        };
        request.Headers.TryAddWithoutValidation("x-signature", signature ?? Provider.Sign(raw));
        using var response = await Http.SendAsync(request);
        return (int)response.StatusCode;
    }
}
