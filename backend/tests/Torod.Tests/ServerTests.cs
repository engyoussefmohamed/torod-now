using System.Text;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.DependencyInjection;
using MySqlConnector;
using Torod.Api;
using Xunit;

namespace Torod.Tests;

public sealed class ServerTests(World w) : IClassFixture<World>, IAsyncLifetime
{
    private const long Goods = World.Goods, Fee = World.Fee;

    public ValueTask InitializeAsync() => ValueTask.CompletedTask;

    /// <summary>After every test: each ledger transaction adds up to zero.</summary>
    public async ValueTask DisposeAsync() => Assert.Equal(0, await w.Value<long>(
        "SELECT COUNT(*) FROM (SELECT txn_id FROM ledger_entries GROUP BY txn_id HAVING SUM(amount) <> 0) AS bad"));

    // ---- money rules: every row of the plan's table, for each fee payer ----

    [Theory, InlineData("buyer", 110_000, 100_000), InlineData("seller", 100_000, 90_000), InlineData("split", 105_000, 95_000)]
    public async Task Delivered(string payer, long paid, long sellerGets)
    {
        var d = await w.DealAt("arrived", payer);
        Assert.Equal(paid, d.Amount);
        Assert.Equal("delivered", (string?)(await w.Deliver(d))["status"]);
        Assert.Equal(new Ending(0, sellerGets, 9_000, 1_000, 0), await w.EndingOf(d));
    }

    [Theory, InlineData("buyer", 110_000), InlineData("seller", 100_000), InlineData("split", 105_000)]
    public async Task Cancelled_before_the_carrier_moves(string payer, long paid)
    {
        var d = await w.DealAt("funded", payer);
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/cancel");
        Assert.Equal(new Ending(paid, 0, 0, 0, 0), await w.EndingOf(d));
    }

    [Theory, InlineData("buyer", 110_000), InlineData("seller", 100_000), InlineData("split", 105_000)]
    public async Task Buyer_cancels_on_the_way(string payer, long paid)
    {
        var d = await w.DealAt("heading", payer);
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/cancel");
        Assert.Equal(new Ending(paid - 2_500, 0, 2_500, 0, 0), await w.EndingOf(d));
    }

    [Theory, InlineData("buyer", 110_000), InlineData("seller", 100_000), InlineData("split", 105_000)]
    public async Task Seller_cancels_on_the_way_and_owes_the_fee(string payer, long paid)
    {
        var d = await w.DealAt("heading", payer);
        await w.Ok(d.Seller, "POST", $"/shipments/{d.Id}/cancel");
        Assert.Equal(new Ending(paid, -2_500, 2_500, 0, 0), await w.EndingOf(d));
    }

    [Theory, InlineData("buyer", 110_000), InlineData("seller", 100_000), InlineData("split", 105_000)]
    public async Task Carrier_cancels_on_the_way(string payer, long paid)
    {
        var d = await w.DealAt("heading", payer);
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/cancel");
        Assert.Equal(new Ending(paid, 0, 0, 0, 0), await w.EndingOf(d));
    }

    [Theory, InlineData("buyer", 110_000), InlineData("seller", 100_000), InlineData("split", 105_000)]
    public async Task Buyer_refuses_sound_goods(string payer, long paid)
    {
        var d = await w.DealAt("arrived", payer);
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/refuse", new { goodsAreFine = true, reason = "غيرت رأيي" });
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/returned", new { code = await w.Code(d.Seller, d) });
        Assert.Equal(new Ending(paid - Fee, 0, 9_000, 1_000, 0), await w.EndingOf(d));
    }

    [Theory, InlineData("buyer", 110_000), InlineData("seller", 100_000), InlineData("split", 105_000)]
    public async Task Wrong_goods_go_back_at_the_sellers_cost(string payer, long paid)
    {
        var d = await w.DealAt("arrived", payer);
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/refuse", new { goodsAreFine = false, reason = "البضاعة مكسورة" });
        Assert.Equal(paid, (await w.EndingOf(d)).Held);
        await w.Ok(w.Staff, "POST", $"/admin/shipments/{d.Id}/resolve", new { outcome = "return_seller_fault", note = "الصور واضحة" });
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/returned", new { code = await w.Code(d.Seller, d) });
        Assert.Equal(new Ending(paid, -Fee, 9_000, 1_000, 0), await w.EndingOf(d));
    }

    [Theory, InlineData("buyer", 110_000, 100_000), InlineData("seller", 100_000, 90_000), InlineData("split", 105_000, 95_000)]
    public async Task Staff_refund_the_buyer_or_release_the_money(string payer, long paid, long sellerGets)
    {
        var lost = await w.DealAt("transit", payer);
        await w.Ok(lost.Buyer, "POST", $"/shipments/{lost.Id}/dispute", new { reason = "الناقل اختفى" });
        await w.Ok(w.Staff, "POST", $"/admin/shipments/{lost.Id}/resolve", new { outcome = "refund", note = "مفيش رد" });
        Assert.Equal(new Ending(paid, 0, 0, 0, 0), await w.EndingOf(lost));

        var fine = await w.DealAt("arrived", payer);
        await w.Ok(fine.Carrier, "POST", $"/shipments/{fine.Id}/dispute", new { reason = "مش عايز يدي الكود" });
        await w.Ok(w.Staff, "POST", $"/admin/shipments/{fine.Id}/resolve", new { outcome = "deliver", note = "استلم فعلا" });
        Assert.Equal(new Ending(0, sellerGets, 9_000, 1_000, 0), await w.EndingOf(fine));
    }

    [Fact]
    public async Task Moving_your_own_things_holds_only_the_fee()
    {
        var me = await w.Person();
        var c = await w.NewCarrier();
        var made = await w.Ok(me, "POST", "/shipments", await w.Draft(me, null, "buyer", goods: 0));
        Assert.Equal("open", (string?)made["status"]);
        var d = new Deal((long)made["id"]!, me, me, c);
        await w.Ok(c, "POST", $"/shipments/{d.Id}/offers", new { price = Fee, etaMinutes = 10 });
        await w.Ok(me, "POST", $"/shipments/{d.Id}/choose", new { offerId = await w.FirstOffer(me, d.Id), price = Fee });
        var due = await w.Ok(me, "POST", $"/shipments/{d.Id}/pay");
        Assert.Equal(Fee, (long)due["amount"]!);
        await w.Ok(me, "POST", (string)due["url"]!);
        await w.Ok(c, "POST", $"/shipments/{d.Id}/head");
        var pickup = await w.Ok(me, "GET", $"/shipments/{d.Id}/code");
        await w.Ok(c, "POST", $"/shipments/{d.Id}/pickup", new { code = (string)pickup["code"]!, photo = await w.Photo(c) });
        await w.Ok(c, "POST", $"/shipments/{d.Id}/arrive");
        var delivery = await w.Ok(me, "GET", $"/shipments/{d.Id}/code");
        Assert.Equal(("pickup", "delivery"), ((string)pickup["use"]!, (string)delivery["use"]!));
        await w.Ok(c, "POST", $"/shipments/{d.Id}/deliver", new { code = (string)delivery["code"]! });
        Assert.Equal((9_000, 0), (await w.BalanceOf(c), await w.BalanceOf(me)));
    }

    // ---- things happening at the same moment ----

    private static async Task<int[]> AtOnce(IEnumerable<Task<Reply>> calls) =>
        (await Task.WhenAll(calls.ToArray())).Select(r => r.Status).Order().ToArray();

    [Fact]
    public async Task Two_offers_chosen_at_once_one_wins()
    {
        var d = await w.OpenDeal();
        foreach (var c in new[] { d.Carrier, await w.NewCarrier() })
            await w.Ok(c, "POST", $"/shipments/{d.Id}/offers", new { price = Fee, etaMinutes = 30 });
        var offers = (await w.Ok(d.Buyer, "GET", $"/shipments/{d.Id}/offers")).AsArray();
        Assert.Equal((int[])[200, 409], await AtOnce(offers.Select(o =>
            w.Call(d.Buyer, "POST", $"/shipments/{d.Id}/choose", new { offerId = (long)o!["id"]!, price = Fee }))));
    }

    [Fact]
    public async Task The_delivery_code_entered_many_times_at_once_pays_once()
    {
        var d = await w.DealAt("arrived");
        var code = await w.Code(d.Buyer, d);
        var replies = await AtOnce(Enumerable.Range(0, 6).Select(_ =>
            w.Call(d.Carrier, "POST", $"/shipments/{d.Id}/deliver", new { code })));
        Assert.Equal([200, 409, 409, 409, 409, 409], replies);
        Assert.Equal(Goods, await w.BalanceOf(d.Seller));
    }

    private async Task<(Deal Deal, string PaymentId, long Amount)> Unpaid()
    {
        var d = await w.ChosenDeal();
        var due = await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/pay");
        return (d, (string)due["paymentId"]!, (long)due["amount"]!);
    }

    [Fact]
    public async Task Repeated_payment_news_holds_the_money_once()
    {
        var (d, paymentId, amount) = await Unpaid();
        var news = new { paymentId, amount, ok = true, @ref = "r1" };
        Assert.Equal((int[])[204, 204, 204, 204, 204], await Task.WhenAll(Enumerable.Range(0, 5).Select(_ => w.Webhook(news))));
        Assert.Equal(new Ending(0, 0, 0, 0, 110_000), await w.EndingOf(d));
    }

    [Fact]
    public async Task Payment_news_with_a_false_signature_changes_nothing()
    {
        var (d, paymentId, amount) = await Unpaid();
        var news = new { paymentId, amount, ok = true, @ref = "x" };
        Assert.Equal(401, await w.Webhook(news, new string('a', 64)));
        Assert.Equal(401, await w.Webhook(news, ""));
        Assert.Equal("awaiting_payment", await w.StatusOf(d));
    }

    [Fact]
    public async Task A_wrong_amount_is_sent_back_and_the_shipment_is_not_funded()
    {
        var (d, paymentId, _) = await Unpaid();
        Assert.Equal(204, await w.Webhook(new { paymentId, amount = 500, ok = true, @ref = "x" }));
        Assert.Equal("awaiting_payment", await w.StatusOf(d));
        Assert.Equal(new Ending(500, 0, 0, 0, 0), await w.EndingOf(d));
    }

    [Fact]
    public async Task Paying_after_the_time_ran_out_reopens_offers_and_returns_the_money()
    {
        var (d, paymentId, amount) = await Unpaid();
        await w.Sql("UPDATE shipments SET pay_before = NOW(3) - INTERVAL 1 SECOND WHERE id = @Id", new { d.Id });
        await w.Shipments.Sweep();
        Assert.Equal("open", await w.StatusOf(d));
        Assert.Equal(204, await w.Webhook(new { paymentId, amount, ok = true, @ref = "late" }));
        Assert.Equal("open", await w.StatusOf(d));
        Assert.Equal(new Ending(110_000, 0, 0, 0, 0), await w.EndingOf(d));
        Assert.Equal("active", (string?)(await w.Ok(d.Buyer, "GET", $"/shipments/{d.Id}/offers"))[0]!["status"]);
    }

    [Fact]
    public async Task A_missed_delivery_deadline_opens_one_dispute_and_keeps_the_money_held()
    {
        var d = await w.DealAt("transit");
        await w.Sql("UPDATE shipments SET deliver_before = NOW(3) - INTERVAL 1 SECOND WHERE id = @Id", new { d.Id });
        await Task.WhenAll(w.Shipments.Sweep(), w.Shipments.Sweep());
        Assert.Equal("disputed", await w.StatusOf(d));
        Assert.Equal(110_000, (await w.EndingOf(d)).Held);
        Assert.Equal(1, await w.Value<long>("SELECT COUNT(*) FROM disputes WHERE shipment_id = @Id", new { d.Id }));
    }

    [Fact]
    public async Task A_shipment_nobody_took_expires()
    {
        var d = await w.OpenDeal();
        await w.Sql("UPDATE shipments SET open_before = NOW(3) - INTERVAL 1 SECOND WHERE id = @Id", new { d.Id });
        await w.Shipments.Sweep();
        Assert.Equal("expired", await w.StatusOf(d));
    }

    // ---- who may do what ----

    [Fact]
    public async Task The_carrier_never_gets_a_code_and_five_wrong_tries_lock_it()
    {
        var d = await w.DealAt("arrived");
        await w.Fails("not_found", d.Carrier, "GET", $"/shipments/{d.Id}/code");
        await w.Fails("not_found", d.Seller, "GET", $"/shipments/{d.Id}/code");
        var code = await w.Code(d.Buyer, d);
        Assert.DoesNotContain($"\"{code}\"", (await w.Ok(d.Carrier, "GET", $"/shipments/{d.Id}")).ToJsonString());
        var wrong = code == "000000" ? "000001" : "000000";
        for (var i = 0; i < 5; i++)
            await w.Fails("wrong_code", d.Carrier, "POST", $"/shipments/{d.Id}/deliver", new { code = wrong });
        await w.Fails("code_locked", d.Carrier, "POST", $"/shipments/{d.Id}/deliver", new { code });
        var fresh = (string)(await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/code"))["code"]!;
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/deliver", new { code = fresh });
    }

    [Fact]
    public async Task Staff_cannot_judge_a_shipment_they_are_part_of()
    {
        var d = await w.DealAt("arrived");
        await w.Sql("UPDATE users SET role = 'staff' WHERE id = @Id", new { d.Carrier.Id });
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/dispute", new { reason = "مشكلة في التسليم" });
        await w.Fails("conflict_of_interest", d.Carrier, "POST", $"/admin/shipments/{d.Id}/resolve",
            new { outcome = "deliver", note = "لصالحي" });
    }

    [Fact]
    public async Task Strangers_see_nothing_and_steps_cannot_be_skipped()
    {
        var d = await w.DealAt("funded");
        var stranger = await w.Person();
        foreach (var p in new[] { stranger, await w.NewCarrier() })
        {
            await w.Fails("not_found", p, "GET", $"/shipments/{d.Id}");
            await w.Fails("not_found", p, "GET", $"/shipments/{d.Id}/offers");
            await w.Fails("not_found", p, "POST", $"/shipments/{d.Id}/cancel");
            await w.Fails("not_found", p, "POST", $"/shipments/{d.Id}/head");
        }
        await w.Fails("login_required", null, "GET", $"/shipments/{d.Id}");
        await w.Fails("forbidden", stranger, "GET", "/admin/carriers");
        await w.Fails("forbidden", stranger, "GET", "/admin/accounts");
        await w.Fails("forbidden", w.Staff, "GET", "/admin/accounts");
        await w.Fails("forbidden", w.Staff, "PATCH", "/admin/settings", new { commission_bps = 1 });
        await w.Fails("forbidden", w.Staff, "PATCH", $"/admin/users/{stranger.Id}", new { role = "admin" });
        await w.Fails("wrong_status", d.Carrier, "POST", $"/shipments/{d.Id}/arrive");
        await w.Fails("wrong_status", d.Carrier, "POST", $"/shipments/{d.Id}/deliver", new { code = "123456" });
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/head");
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/pickup", new { code = await w.Code(d.Seller, d), photo = await w.Photo(d.Carrier) });
        foreach (var p in new[] { d.Buyer, d.Seller, d.Carrier })
            await w.Fails("wrong_status", p, "POST", $"/shipments/{d.Id}/cancel");
    }

    [Fact]
    public async Task Offers_need_a_verified_carrier_within_the_cap_at_the_price_the_buyer_saw()
    {
        var d = await w.OpenDeal();
        var offers = $"/shipments/{d.Id}/offers";
        await w.Fails("not_carrier", await w.Person(), "POST", offers, new { price = Fee, etaMinutes = 5 });
        await w.Fails("conflict_of_interest", d.Buyer, "POST", offers, new { price = Fee, etaMinutes = 5 });
        await w.Ok(d.Carrier, "POST", offers, new { price = Fee, etaMinutes = 5 });
        var offerId = await w.FirstOffer(d.Buyer, d.Id);
        await w.Ok(d.Carrier, "POST", offers, new { price = Fee * 2, etaMinutes = 5 });
        await w.Fails("offer_gone", d.Buyer, "POST", $"/shipments/{d.Id}/choose", new { offerId, price = Fee });
        await w.Fails("forbidden", d.Seller, "POST", $"/shipments/{d.Id}/choose", new { offerId, price = Fee * 2 });

        var id = (long)(await w.Ok(d.Seller, "POST", "/shipments", await w.Draft(d.Seller, d.Buyer, "seller", 300_000)))["id"]!;
        await w.Fails("wrong_status", d.Carrier, "POST", $"/shipments/{id}/offers", new { price = Fee, etaMinutes = 5 });
        await w.Ok(d.Buyer, "POST", $"/shipments/{id}/answer", new { accept = true });
        await w.Fails("over_cap", d.Carrier, "POST", $"/shipments/{id}/offers", new { price = Fee, etaMinutes = 5 });
        await w.Fails("fee_over_goods", d.Carrier, "POST", $"/shipments/{id}/offers", new { price = 300_001, etaMinutes = 5 });
    }

    [Fact]
    public async Task Nearby_finds_close_shipments_only_without_private_details()
    {
        var d = await w.OpenDeal();
        var here = (await w.Ok(d.Carrier, "GET", "/shipments/nearby?lat=30.05&lng=31.24&km=5")).AsArray();
        var found = here.Single(s => (long)s!["id"]! == d.Id)!;
        Assert.InRange((long)found["metres"]!, 501, 999);
        Assert.Equal((30.0444, 31.2357), ((double)found["pickup"]!["lat"]!, (double)found["pickup"]!["lng"]!));
        Assert.DoesNotContain(d.Seller.Phone[1..], here.ToJsonString());
        var alex = (await w.Ok(d.Carrier, "GET", "/shipments/nearby?lat=31.2&lng=29.92&km=50")).AsArray();
        Assert.DoesNotContain(alex, s => (long)s!["id"]! == d.Id);
    }

    [Fact]
    public async Task Identity_papers_stay_private_and_only_images_are_accepted()
    {
        var a = await w.Person();
        var b = await w.Person();
        var id = await w.Photo(a);
        foreach (var (who, status) in new[] { (a, 200), (w.Staff, 200), (b, 404) })
        {
            using var response = await w.Send(who, "GET", $"/files/{id}");
            Assert.Equal(status, (int)response.StatusCode);
        }
        Assert.Equal(400, (await w.Upload(a, Encoding.UTF8.GetBytes("<script>alert(1)</script>"))).Status);
        await w.Fails("bad_input", b, "POST", "/carrier", new { idFront = id, idBack = id, selfie = id });
    }

    [Fact]
    public async Task Missing_null_or_mistyped_fields_are_refused()
    {
        var d = await w.OpenDeal();
        var offers = $"/shipments/{d.Id}/offers";
        await w.Fails("bad_input", d.Carrier, "POST", offers, new { price = Fee });
        await w.Fails("bad_input", d.Carrier, "POST", offers, new { price = "10000", etaMinutes = 5 });
        await w.Fails("bad_input", d.Carrier, "POST", offers, new { price = 100.5, etaMinutes = 5 });
        await w.Fails("bad_input", d.Carrier, "POST", offers);
        await w.Fails("bad_input", null, "POST", "/auth/start", new { phone = (string?)null });
        await w.Fails("bad_input", d.Carrier, "GET", "/shipments/nearby?lat=x&lng=31");
        var draft = await w.Draft(d.Seller, d.Buyer, "buyer");
        draft["photos"] = Array.Empty<string>();
        await w.Fails("bad_input", d.Seller, "POST", "/shipments", draft);
    }

    // ---- wallet ----

    [Fact]
    public async Task Withdrawing_works_once_per_key_and_never_beyond_the_balance()
    {
        var d = await w.DealAt("arrived");
        await w.Deliver(d);
        var code = await w.WithdrawCode(d.Seller);
        Task<Reply> Take(Guid key, long amount) =>
            w.Call(d.Seller, "POST", "/wallet/withdraw", new { key, amount, method = "vodafone", number = "01012345678", code });
        var key = Guid.NewGuid();
        Assert.Equal((int[])[200, 200, 200], await AtOnce(Enumerable.Range(0, 3).Select(_ => Take(key, 60_000))));
        Assert.Equal(40_000, await w.BalanceOf(d.Seller));
        code = await w.WithdrawCode(d.Seller);
        Assert.Equal((int[])[200, 409], await AtOnce(Enumerable.Range(0, 2).Select(_ => Take(Guid.NewGuid(), 40_000))));
        Assert.Equal(0, await w.BalanceOf(d.Seller));
    }

    [Fact]
    public async Task Transfers_are_sent_once_retried_when_unsure_and_returned_when_refused()
    {
        Task<string?> Row(Guid key) => w.Value<string>("SELECT status FROM transfers WHERE id = @id", new { id = key.ToString() });
        await w.Payments.SendTransfers();
        var d = await w.DealAt("arrived");
        await w.Deliver(d);
        var key = Guid.NewGuid();
        await w.Withdraw(d.Seller, 50_000, key);

        w.Provider.NextTransfer = () => throw new TimeoutException();
        await w.Payments.SendTransfers();
        Assert.Equal("processing", await Row(key));
        await w.Payments.SendTransfers();
        Assert.False(w.Provider.Sent.ContainsKey(key.ToString()), "not retried straight away");
        await w.Sql("UPDATE transfers SET claimed_at = NOW(3) - INTERVAL 6 MINUTE WHERE id = @id", new { id = key.ToString() });
        await Task.WhenAll(w.Payments.SendTransfers(), w.Payments.SendTransfers());
        Assert.Equal("done", await Row(key));
        Assert.Equal(50_000, w.Provider.Sent[key.ToString()]);

        var refused = Guid.NewGuid();
        await w.Withdraw(d.Seller, 50_000, refused);
        w.Provider.NextTransfer = () => new TransferResult("wrong wallet");
        await w.Payments.SendTransfers();
        Assert.Equal("failed", await Row(refused));
        Assert.Equal(50_000, await w.BalanceOf(d.Seller));
    }

    [Theory]
    [InlineData("delivered", false, 0, 100_000, 9_000, 3_500, 0), InlineData("delivered", true, 0, 100_000, 9_000, 1_000, 0)]
    [InlineData("buyer early", false, 110_000, 0, 0, 2_500, 0), InlineData("buyer early", true, 0, 0, 0, 0, 110_000)]
    [InlineData("buyer late", false, 107_500, 0, 2_500, 2_500, 0), InlineData("buyer late", true, 0, 0, 2_500, 0, 107_500)]
    [InlineData("seller late", false, 112_500, -2_500, 2_500, 0, 0), InlineData("seller late", true, 0, -2_500, 2_500, 0, 110_000)]
    [InlineData("carrier late", false, 112_500, 0, 0, 0, 0), InlineData("carrier late", true, 0, 0, 0, 0, 110_000)]
    [InlineData("sound goods refused", false, 100_000, 0, 9_000, 3_500, 0), InlineData("sound goods refused", true, 0, 0, 9_000, 1_000, 100_000)]
    [InlineData("wrong goods", false, 112_500, -10_000, 9_000, 1_000, 0), InlineData("wrong goods", true, 0, -10_000, 9_000, 1_000, 110_000)]
    public async Task The_service_fee_and_refunds_follow_who_is_at_fault_and_where_the_money_came_from(
        string how, bool fromWallet, long refund, long seller, long carrier, long platform, long buyer)
    {
        await w.Sql("REPLACE INTO settings (name, value) VALUES ('service_fee_bps', 200), ('service_fee_fixed', 300)");
        try
        {
            var stage = how switch { "buyer early" => "funded", "buyer late" or "seller late" or "carrier late" => "heading", _ => "arrived" };
            var d = await w.DealAt(stage, fromWallet: fromWallet);
            Assert.Equal(fromWallet ? 110_000 : 112_500, d.Amount);
            Task Cancel(Person who) => w.Ok(who, "POST", $"/shipments/{d.Id}/cancel");
            async Task Return() => await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/returned", new { code = await w.Code(d.Seller, d) });
            switch (how)
            {
                case "delivered": await w.Deliver(d); break;
                case "seller late": await Cancel(d.Seller); break;
                case "carrier late": await Cancel(d.Carrier); break;
                case "sound goods refused":
                    await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/refuse", new { goodsAreFine = true, reason = "غيرت رأيي" });
                    await Return();
                    break;
                case "wrong goods":
                    await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/refuse", new { goodsAreFine = false, reason = "البضاعة مكسورة" });
                    await w.Ok(w.Staff, "POST", $"/admin/shipments/{d.Id}/resolve", new { outcome = "return_seller_fault", note = "الصور واضحة" });
                    await Return();
                    break;
                default: await Cancel(d.Buyer); break;
            }
            Assert.Equal(new Ending(refund, seller, carrier, platform, 0), await w.EndingOf(d));
            Assert.Equal(buyer, await w.BalanceOf(d.Buyer));
        }
        finally
        {
            await w.Sql("DELETE FROM settings WHERE name LIKE 'service_fee%'");
        }
    }

    [Fact]
    public async Task A_buyer_gets_the_service_fee_back_when_the_carrier_never_set_off_in_time()
    {
        await w.Sql("REPLACE INTO settings (name, value) VALUES ('service_fee_bps', 200), ('service_fee_fixed', 300)");
        try
        {
            async Task<bool> Late(Deal d) => (bool)(await w.Ok(d.Buyer, "GET", $"/shipments/{d.Id}"))["carrierIsLate"]!;
            Task PassTime(Deal d) => w.Sql("UPDATE shipments SET carrier_due_at = carrier_due_at - INTERVAL 31 MINUTE WHERE id = @Id", new { d.Id });
            var waited = await w.DealAt("funded");
            Assert.False(await Late(waited));
            await PassTime(waited); // the offer said 30 minutes
            Assert.True(await Late(waited));
            await w.Ok(waited.Buyer, "POST", $"/shipments/{waited.Id}/cancel?seen=funded");
            Assert.Equal(new Ending(112_500, 0, 0, 0, 0), await w.EndingOf(waited));

            // Once on the way it isn't "never set off", and a screen from before must not cancel at another price.
            var moved = await w.DealAt("funded");
            await PassTime(moved);
            await w.Ok(moved.Carrier, "POST", $"/shipments/{moved.Id}/head");
            Assert.False(await Late(moved));
            await w.Fails("wrong_status", moved.Buyer, "POST", $"/shipments/{moved.Id}/cancel?seen=funded");
            await w.Ok(moved.Buyer, "POST", $"/shipments/{moved.Id}/cancel?seen=heading_to_pickup");
            Assert.Equal(new Ending(107_500, 0, 2_500, 2_500, 0), await w.EndingOf(moved));
        }
        finally
        {
            await w.Sql("DELETE FROM settings WHERE name LIKE 'service_fee%'");
        }
    }

    private async Task<(Person Who, string PaymentId, string Url)> Owing(long amount)
    {
        var who = await w.Person();
        await w.Earned(who, -amount);
        var page = await w.Ok(who, "POST", "/wallet/pay-debt");
        Assert.Equal(amount, (long)page["amount"]!);
        return (who, (string)page["paymentId"]!, (string)page["url"]!);
    }

    private Task<long> SentBack(Person who) =>
        w.Value<long>("SELECT COALESCE(SUM(amount), 0) FROM transfers WHERE kind = 'refund' AND user_id = @Id", new { who.Id });

    [Fact]
    public async Task What_someone_owes_can_be_paid_once()
    {
        var (who, id, url) = await Owing(2_500);
        Assert.Equal(id, (string)(await w.Ok(who, "POST", "/wallet/pay-debt"))["paymentId"]!); // pressed again: the same page
        await w.Fails("not_found", await w.Person(), "POST", url);
        await w.Webhook(new { paymentId = id, amount = 2_500, ok = false, @ref = "declined" });
        Assert.Equal(-2_500, await w.BalanceOf(who));
        await AtOnce(Enumerable.Range(0, 5).Select(_ => w.Call(who, "POST", url)).ToArray());
        Assert.Equal(0, await w.BalanceOf(who));
        Assert.Equal(0, await SentBack(who));
        await w.Fails("nothing_owed", who, "POST", "/wallet/pay-debt");
        await w.Ok(who, "DELETE", "/me");
    }

    [Fact]
    public async Task Paying_a_debt_never_tops_up_a_balance()
    {
        var (who, _, url) = await Owing(2_500);
        await w.Earned(who, 1_000); // earned while the page was open
        var second = (string)(await w.Ok(who, "POST", "/wallet/pay-debt"))["url"]!; // now for 1,500
        await w.Ok(who, "POST", url);
        Assert.Equal(0, await w.BalanceOf(who));
        Assert.Equal(1_000, await SentBack(who));
        await w.Ok(who, "POST", second); // nothing is owed any more
        Assert.Equal(0, await w.BalanceOf(who));
        Assert.Equal(2_500, await SentBack(who));
    }

    [Fact]
    public async Task A_debt_payment_whose_news_got_lost_is_found()
    {
        var (who, id, _) = await Owing(2_500);
        w.Provider.Unheard[$"fake-{id}"] = new PaymentNews(null, 2_500, true, "r", $"fake-{id}");
        await w.Sql("UPDATE payments SET checked_at = NOW(3) WHERE id <> @id", new { id });
        await w.Payments.FindLostPayments();
        Assert.Equal(0, await w.BalanceOf(who));
    }

    [Theory]
    [InlineData("buyer"), InlineData("seller"), InlineData("split")]
    public async Task Whoever_pays_the_transport_can_offer_more_while_it_is_open(string payer)
    {
        var d = await w.OpenDeal(payer);
        var (chooser, other) = payer == "seller" ? (d.Seller, d.Buyer) : (d.Buyer, d.Seller);
        Task Refused(string code, Person who, long askedFee) => w.Fails(code, who, "POST", $"/shipments/{d.Id}/raise", new { askedFee });
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/offers", new { price = World.Fee, etaMinutes = 30 });
        await Refused("forbidden", other, 15_000);
        await Refused("not_found", d.Carrier, 15_000);
        await Refused("bad_input", chooser, World.Fee);
        await Refused("bad_input", chooser, World.Fee + 499);
        if (payer != "buyer") await Refused("fee_over_goods", chooser, World.Goods * 2 + 200);
        var after = await w.Ok(chooser, "POST", $"/shipments/{d.Id}/raise", new { askedFee = 15_050 });
        Assert.Equal(15_050, (long)after["askedFee"]!);
        Assert.Contains("150.5 جنيه", (string)(await w.Ok(d.Carrier, "GET", "/notifications"))[0]!["text"]!);
        // The offer already made keeps its own price.
        await w.Ok(chooser, "POST", $"/shipments/{d.Id}/choose", new { offerId = await w.FirstOffer(chooser, d.Id), price = World.Fee });
        await Refused("wrong_status", chooser, 20_000);
    }

    [Fact]
    public async Task A_carrier_is_seen_only_while_on_the_job()
    {
        var d = await w.DealAt("funded");
        async Task<int> Share() => (int)(await w.Ok(d.Carrier, "POST", "/carrier/location", new { lat = 30.05, lng = 31.24 }))["active"]!;
        async Task<System.Text.Json.Nodes.JsonNode?> Seen() => (await w.Ok(d.Buyer, "GET", $"/shipments/{d.Id}"))["carrierAt"];
        Assert.Equal(0, await Share());
        Assert.Null(await Seen());
        await w.Ok(d.Carrier, "POST", $"/shipments/{d.Id}/head");
        Assert.Equal(1, await Share());
        Assert.Equal(30.05, (double)(await Seen())!["lat"]!);
        await w.Fails("bad_input", d.Carrier, "POST", "/carrier/location", new { lat = 130, lng = 31 });
        Assert.Equal(0, (int)(await w.Ok(d.Seller, "POST", "/carrier/location", new { lat = 1, lng = 1 }))["active"]!);
        await w.Ok(d.Seller, "POST", $"/shipments/{d.Id}/cancel");
        Assert.Equal(0, await Share());
    }

    [Fact]
    public async Task One_balance_cannot_pay_and_be_withdrawn_at_the_same_moment()
    {
        for (var round = 0; round < 5; round++)
        {
            var d = await w.ChosenDeal();
            await w.Fails("low_balance", d.Buyer, "POST", $"/shipments/{d.Id}/pay-from-wallet");
            await w.Earned(d.Buyer, 110_000);
            await w.Fails("not_found", d.Seller, "POST", $"/shipments/{d.Id}/pay-from-wallet");
            var code = await w.WithdrawCode(d.Buyer);
            var replies = await AtOnce([
                w.Call(d.Buyer, "POST", $"/shipments/{d.Id}/pay-from-wallet"),
                w.Call(d.Buyer, "POST", $"/shipments/{d.Id}/pay-from-wallet"),
                w.Call(d.Buyer, "POST", "/wallet/withdraw",
                    new { key = Guid.NewGuid(), amount = 110_000, method = "orange", number = "01212345678", code }),
            ]);
            Assert.Equal([200, 409, 409], replies);
            Assert.Equal(0, await w.BalanceOf(d.Buyer));
        }
    }

    [Fact]
    public async Task A_card_payment_after_paying_from_the_wallet_is_returned_to_the_card()
    {
        var (d, paymentId, amount) = await Unpaid();
        await w.Earned(d.Buyer, 110_000);
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/pay-from-wallet");
        Assert.Equal(204, await w.Webhook(new { paymentId, amount, ok = true, @ref = "second" }));
        Assert.Equal(new Ending(110_000, 0, 0, 0, 110_000), await w.EndingOf(d));
    }

    [Fact]
    public async Task A_payment_whose_news_got_lost_is_found()
    {
        var (d, paymentId, amount) = await Unpaid();
        w.Provider.Unheard[$"fake-{paymentId}"] = new PaymentNews(null, amount, true, "r", $"fake-{paymentId}");
        await w.Sql("UPDATE payments SET checked_at = NOW(3) WHERE id <> @paymentId", new { paymentId });
        await w.Payments.FindLostPayments();
        Assert.Equal("funded", await w.StatusOf(d));
    }

    [Fact]
    public async Task Pressing_pay_many_times_shows_one_page_and_an_old_page_is_replaced()
    {
        var d = await w.ChosenDeal();
        var pages = await Task.WhenAll(Enumerable.Range(0, 4).Select(_ => w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/pay")));
        var url = Assert.Single(pages.Select(p => (string)p["url"]!).Distinct());
        await w.Sql("UPDATE payments SET created_at = NOW(3) - INTERVAL 16 MINUTE WHERE shipment_id = @Id", new { d.Id });
        Assert.NotEqual(url, (string)(await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/pay"))["url"]!);
    }

    [Fact]
    public async Task Withdrawing_needs_a_fresh_code_and_a_sound_destination()
    {
        var p = await w.Person();
        await w.Earned(p, 50_000);
        Task Refused(string error, object body) => w.Fails(error, p, "POST", "/wallet/withdraw", body);
        object To(string method, string number, string code, string? holder = null, string? bank = null, long amount = 20_000) =>
            new { key = Guid.NewGuid(), amount, method, number, code, holder, bank };
        await Refused("wrong_code", To("vodafone", "01012345678", "123456"));
        var code = await w.WithdrawCode(p);
        await w.Fails("too_soon", p, "POST", "/wallet/code");
        await Refused("bad_input", To("cash", "01012345678", code));
        await Refused("bad_input", To("vodafone", "0101234", code));
        const string iban = "EG380019000500000000263180002";
        await Refused("bad_input", To("instant_bank", "EG380019000500000000263180003", code, "منى أحمد", "NBE"));
        await Refused("bad_input", To("instant_bank", iban, code, null, "NBE"));
        await Refused("bad_input", To("instant_bank", iban, code, "منى أحمد", "XXX"));
        await Refused("bad_input", To("instant_bank", iban, code, "منى أحمد", "NBE", 11_199));
        await w.Ok(p, "POST", "/wallet/withdraw", To("instant_bank", "eg38 0019 0005 0000 0000 2631 80002", code, "منى أحمد", "NBE"));
        await Refused("wrong_code", To("vodafone", "01012345678", code)); // each code works once
        code = await w.WithdrawCode(p);
        var wrong = code == "000000" ? "000001" : "000000";
        for (var i = 0; i < 5; i++) await Refused("wrong_code", To("vodafone", "01012345678", wrong));
        await Refused("code_locked", To("vodafone", "01012345678", code));
        Assert.Equal(30_000, await w.BalanceOf(p));
    }

    [Fact]
    public async Task A_bank_transfer_waits_and_a_late_refusal_returns_the_money()
    {
        await w.Payments.SendTransfers();
        var p = await w.Person();
        await w.Earned(p, 50_000);
        var id = Guid.NewGuid();
        await w.Withdraw(p, 50_000, id);
        Task<string?> Status() => w.Value<string>("SELECT status FROM transfers WHERE id = @id", new { id = id.ToString() });
        w.Provider.NextTransfer = () => new TransferResult(Waiting: "the bank is working on it");
        await w.Payments.SendTransfers();
        Assert.Equal(("processing", 0), (await Status(), await w.BalanceOf(p)));
        await w.Sql("UPDATE transfers SET claimed_at = NOW(3) - INTERVAL 6 MINUTE WHERE id = @id", new { id = id.ToString() });
        w.Provider.NextTransfer = () => new TransferResult(Error: "closed account");
        await w.Payments.SendTransfers();
        Assert.Equal(("failed", 50_000), (await Status(), await w.BalanceOf(p)));
    }

    [Fact]
    public async Task Staff_can_send_a_refused_refund_again()
    {
        await w.Payments.SendTransfers();
        var d = await w.DealAt("funded");
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/cancel");
        w.Provider.NextTransfer = () => new TransferResult(Error: "no balance");
        await w.Payments.SendTransfers();
        var id = await w.Value<string>("SELECT id FROM transfers WHERE user_id = @Id AND status = 'failed'", new { d.Buyer.Id });
        var admin = await w.WithRole("admin");
        await w.Fails("forbidden", w.Staff, "POST", $"/admin/transfers/{id}/retry");
        await w.Ok(admin, "POST", $"/admin/transfers/{id}/retry");
        await w.Fails("not_found", admin, "POST", $"/admin/transfers/{id}/retry");
        await w.Payments.SendTransfers();
        Assert.Equal(110_000, w.Provider.Sent[id!]);
    }

    [Fact]
    public async Task The_emergency_stops_hold_payments_and_withdrawals_but_not_refunds()
    {
        await w.Payments.SendTransfers();
        var cancelled = await w.DealAt("funded");
        await w.Ok(cancelled.Buyer, "POST", $"/shipments/{cancelled.Id}/cancel");
        var d = await w.ChosenDeal();
        await w.Earned(d.Buyer, 200_000);
        var waiting = Guid.NewGuid();
        await w.Withdraw(d.Buyer, 20_000, waiting);
        await w.Sql("REPLACE INTO settings (name, value) VALUES ('payments_on', 0), ('withdrawals_on', 0)");
        try
        {
            await w.Fails("paused", d.Buyer, "POST", $"/shipments/{d.Id}/pay");
            await w.Fails("paused", d.Buyer, "POST", $"/shipments/{d.Id}/pay-from-wallet");
            await w.Fails("paused", d.Buyer, "POST", "/wallet/withdraw",
                new { key = Guid.NewGuid(), amount = 20_000, method = "vodafone", number = "01012345678", code = "123456" });
            await w.Payments.SendTransfers();
            Assert.False(w.Provider.Sent.ContainsKey(waiting.ToString()));
            Assert.Equal("done", await w.Value<string>("SELECT status FROM transfers WHERE user_id = @Id", new { cancelled.Buyer.Id }));
        }
        finally
        {
            await w.Sql("DELETE FROM settings WHERE name IN ('payments_on', 'withdrawals_on')");
        }
        await w.Payments.SendTransfers();
        Assert.True(w.Provider.Sent.ContainsKey(waiting.ToString()));
    }

    [Fact]
    public async Task The_daily_check_reports_what_the_company_does_not_know()
    {
        var d = await w.DealAt("funded"); // the pretend company keeps no records, so this one is missing there
        var paymentId = await w.Value<string>("SELECT payment_id FROM shipments WHERE id = @Id", new { d.Id });
        var problems = await w.Payments.CheckDay(DateTime.UtcNow.Date);
        Assert.Contains(problems, p => p.Contains(paymentId!));
        var a = await w.Ok(await w.WithRole("admin"), "GET", "/admin/accounts");
        Assert.Equal(problems.Count, a["lastCheck"]!["problems"]!.AsArray().Count);
    }

    [Fact]
    public async Task One_number_gets_a_limited_number_of_codes_a_day()
    {
        var phone = w.NewPhone("011");
        for (var i = 0; i < 15; i++)
        {
            await w.Ok(null, "POST", "/auth/start", new { phone });
            await w.Sql("DELETE FROM otps WHERE phone = @phone", new { phone = "+2" + phone });
        }
        await w.Fails("too_many", null, "POST", "/auth/start", new { phone });
    }

    [Fact]
    public async Task During_the_trial_only_listed_numbers_get_in()
    {
        var phone = w.NewPhone("011");
        await using var trial = w.WithWebHostBuilder(b => b.UseSetting("App:AllowedPhones:0", phone));
        using var http = trial.CreateClient();
        async Task<int> Start(string who)
        {
            using var body = new StringContent($$"""{"phone":"{{who}}"}""", Encoding.UTF8, "application/json");
            using var response = await http.PostAsync("/auth/start", body, TestContext.Current.CancellationToken);
            return (int)response.StatusCode;
        }
        Assert.Equal((200, 403), (await Start(phone), await Start(w.NewPhone("011"))));
    }

    // ---- papers, notices, offers, reports, users ----

    [Fact]
    public async Task Replaced_papers_and_abandoned_photos_are_removed_and_photos_in_use_stay()
    {
        var c = await w.Person();
        string first = await w.Photo(c), second = await w.Photo(c);
        await w.Ok(c, "POST", "/carrier", new { idFront = first, idBack = first, selfie = first });
        await w.Ok(w.Staff, "PATCH", $"/admin/carriers/{c.Id}", new { status = "rejected", note = "مش واضحة" });
        await w.Ok(c, "POST", "/carrier", new { idFront = second, idBack = second, selfie = second });
        var deal = await w.DealAt("transit");
        string goods = (string)(await w.Ok(deal.Seller, "GET", $"/shipments/{deal.Id}"))["photos"]![0]!,
            pickup = (string)(await w.Ok(deal.Seller, "GET", $"/shipments/{deal.Id}"))["pickupPhoto"]!;
        bool OnDisk(string id) => File.Exists(Path.Combine(w.Uploads, id));
        var cleanup = w.Services.GetRequiredService<Cleanup>();
        await cleanup.Run();
        Assert.True(OnDisk(first), "less than a day old");
        await w.Sql("UPDATE files SET created_at = NOW(3) - INTERVAL 2 DAY");
        await cleanup.Run();
        Assert.Equal((false, true, true, true), (OnDisk(first), OnDisk(second), OnDisk(goods), OnDisk(pickup)));

        // Deleting the account doesn't wait for a day.
        await w.Ok(w.Staff, "PATCH", $"/admin/carriers/{c.Id}", new { status = "rejected" });
        var third = await w.Photo(c);
        await w.Ok(c, "POST", "/carrier", new { idFront = third, idBack = third, selfie = third });
        await w.Ok(c, "DELETE", "/me");
        Assert.Equal((false, false), (OnDisk(second), OnDisk(third)));
    }

    [Fact]
    public async Task People_hear_about_their_papers_and_the_bell_counts_what_is_new()
    {
        var c = await w.NewCarrier();
        async Task<int> Unread() => (int)(await w.Ok(c, "GET", "/notifications/unread"))["count"]!;
        var notices = (await w.Ok(c, "GET", "/notifications")).AsArray();
        Assert.Equal(["عربيتك اتوثقت.", "حسابك اتوثق."], notices.Select(n => (string)n!["text"]!));
        Assert.Equal(2, await Unread());
        await w.Ok(c, "POST", "/notifications/seen", new { id = (long)notices[1]!["id"]! });
        Assert.Equal(1, await Unread());
        await w.Ok(c, "POST", "/notifications/seen", new { id = long.MaxValue }); // can't silence what isn't there yet
        Assert.Equal(0, await Unread());
        await w.Ok(w.Staff, "PATCH", $"/admin/carriers/{c.Id}", new { status = "suspended", note = "بلاغات" });
        Assert.Equal(1, await Unread());
    }

    [Fact]
    public async Task A_carrier_sees_and_takes_back_their_own_offer()
    {
        var d = await w.OpenDeal();
        var page = $"/shipments/{d.Id}";
        Assert.Null((await w.Ok(d.Carrier, "GET", page))["myPrice"]);
        await w.Ok(d.Carrier, "POST", page + "/offers", new { price = 12_000, etaMinutes = 30 });
        Assert.Equal(12_000, (long)(await w.Ok(d.Carrier, "GET", page))["myPrice"]!);
        Assert.Null((await w.Ok(await w.NewCarrier(), "GET", page))["myPrice"]);
        await w.Ok(d.Carrier, "DELETE", page + "/offers");
        Assert.Null((await w.Ok(d.Carrier, "GET", page))["myPrice"]);
        Assert.Empty((await w.Ok(d.Buyer, "GET", page + "/offers")).AsArray());
    }

    [Fact]
    public async Task Report_photos_are_for_the_people_on_the_shipment_and_staff()
    {
        var d = await w.DealAt("arrived");
        var photo = await w.Photo(d.Buyer);
        object Refusal(params string[] photos) => new { goodsAreFine = false, reason = "البضاعة مكسورة", photos };
        await w.Fails("bad_input", d.Buyer, "POST", $"/shipments/{d.Id}/refuse", Refusal(await w.Photo(d.Seller)));
        await w.Fails("bad_input", d.Buyer, "POST", $"/shipments/{d.Id}/refuse", Refusal([.. Enumerable.Repeat(photo, 6)]));
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/refuse", Refusal(photo));
        foreach (var (who, status) in new[] { (d.Seller, 200), (d.Carrier, 200), (w.Staff, 200), (await w.NewCarrier(), 404) })
        {
            using var response = await w.Send(who, "GET", $"/files/{photo}");
            Assert.Equal(status, (int)response.StatusCode);
        }
        var report = (await w.Ok(d.Seller, "GET", $"/shipments/{d.Id}"))["reports"]![0]!;
        Assert.Equal(("البضاعة مكسورة", photo), ((string)report["reason"]!, (string)report["photos"]![0]!));
    }

    [Fact]
    public async Task Admins_find_people_and_shipments()
    {
        var admin = await w.WithRole("admin");
        var d = await w.OpenDeal();
        await w.Ok(d.Buyer, "PATCH", "/me", new { name = "منى 100%" });
        async Task<long[]> Find(string what, string q) =>
            (await w.Ok(admin, "GET", $"/admin/{what}?q={Uri.EscapeDataString(q)}")).AsArray().Select(r => (long)r!["id"]!).ToArray();
        Assert.Equal([d.Buyer.Id], await Find("users", d.Buyer.Phone));
        Assert.Equal([d.Buyer.Id], await Find("users", "100%"));
        Assert.Empty(await Find("users", "نى_100"));
        Assert.Equal([d.Id], await Find("shipments", d.Buyer.Phone));
        Assert.Contains(d.Id, await Find("shipments", $"{d.Id}"));
        Assert.Contains(d.Id, await Find("shipments", "تلاجة"));
        Assert.Contains(d.Seller.Id, await Find("users", ""));
        await w.Fails("forbidden", w.Staff, "GET", "/admin/users");
        await w.Fails("forbidden", d.Buyer, "GET", "/admin/users");
    }

    [Fact]
    public async Task The_support_number_shows_only_when_set()
    {
        Assert.Null((await w.Ok(null, "GET", "/support"))["whatsapp"]);
        await using var with = w.WithWebHostBuilder(b => b.UseSetting("App:SupportPhone", "01012345678"));
        using var http = with.CreateClient();
        Assert.Contains("\"201012345678\"", await http.GetStringAsync("/support", TestContext.Current.CancellationToken));
    }

    // ---- accounts and settings ----

    [Fact]
    public async Task The_ledger_cannot_be_edited_even_straight_in_the_database()
    {
        await w.DealAt("funded");
        foreach (var sql in new[] { "UPDATE ledger_entries SET amount = 1 LIMIT 1", "DELETE FROM ledger_txns LIMIT 1" })
            Assert.Contains("append-only", (await Assert.ThrowsAsync<MySqlException>(() => w.Sql(sql))).Message);
    }

    [Fact]
    public async Task A_new_commission_applies_to_new_deals_only()
    {
        var admin = await w.WithRole("admin");
        var old = await w.DealAt("arrived");
        await w.Ok(admin, "PATCH", "/admin/settings", new { commission_bps = 2000 });
        try
        {
            await w.Deliver(old);
            Assert.Equal(9_000, await w.BalanceOf(old.Carrier));
            var fresh = await w.ChosenDeal();
            Assert.Equal(2_000, (long)(await w.Ok(fresh.Buyer, "GET", $"/shipments/{fresh.Id}"))["money"]!["commission"]!);
        }
        finally
        {
            await w.Ok(admin, "PATCH", "/admin/settings", new { commission_bps = 1000 });
        }
        await w.Fails("bad_input", admin, "PATCH", "/admin/settings", new { commission_bps = 9999 });
        await w.Fails("bad_input", admin, "PATCH", "/admin/settings", new { nonsense = 1 });
        var a = await w.Ok(admin, "GET", "/admin/accounts");
        Assert.Equal((long)a["atProvider"]!, (long)a["held"]! + (long)a["owedToUsers"]! + (long)a["revenue"]!);
    }

    [Fact]
    public async Task A_blocked_user_is_stopped_at_once()
    {
        var admin = await w.WithRole("admin");
        var p = await w.Person();
        await w.Ok(admin, "PATCH", $"/admin/users/{p.Id}", new { blocked = true });
        await w.Fails("blocked", p, "GET", "/me");
        await w.Fails("forbidden", admin, "PATCH", $"/admin/users/{admin.Id}", new { blocked = true });
    }

    [Fact]
    public async Task Staff_lists_open()
    {
        var d = await w.DealAt("transit");
        await w.Ok(d.Buyer, "POST", $"/shipments/{d.Id}/dispute", new { reason = "متأخر جدا" });
        var admin = await w.WithRole("admin");
        foreach (var page in new[] { "carriers", "disputes", "shipments", "accounts", "settings", "audit" })
            await w.Ok(admin, "GET", $"/admin/{page}");
        var carriers = (await w.Ok(w.Staff, "GET", "/admin/carriers")).AsArray();
        Assert.Contains(carriers, c => (long)c!["userId"]! == d.Carrier.Id && c["vehicles"]!.AsArray().Count == 1);
        Assert.NotEmpty((await w.Ok(d.Seller, "GET", "/notifications")).AsArray());
    }

    [Fact]
    public async Task Login_codes_allow_five_tries_and_one_request_a_minute()
    {
        var phone = w.NewPhone("012");
        var code = (string)(await w.Ok(null, "POST", "/auth/start", new { phone }))["devCode"]!;
        await w.Fails("too_soon", null, "POST", "/auth/start", new { phone });
        var wrong = code == "000000" ? "000001" : "000000";
        for (var i = 0; i < 5; i++) await w.Fails("wrong_code", null, "POST", "/auth/verify", new { phone, code = wrong });
        await w.Fails("code_locked", null, "POST", "/auth/verify", new { phone, code });
        await w.Fails("bad_input", null, "POST", "/auth/start", new { phone = "12345" });
    }

    [Fact]
    public async Task One_address_cannot_ask_for_codes_without_end()
    {
        await using var strict = w.WithWebHostBuilder(b => b.UseSetting("App:LoginsPerIp", "2"));
        using var http = strict.CreateClient();
        var replies = new List<int>();
        for (var i = 0; i < 3; i++)
        {
            using var body = new StringContent($$"""{"phone":"{{w.NewPhone("015")}}"}""", Encoding.UTF8, "application/json");
            using var response = await http.PostAsync("/auth/start", body, TestContext.Current.CancellationToken);
            replies.Add((int)response.StatusCode);
        }
        Assert.Equal([200, 200, 429], replies);
    }

    [Fact]
    public async Task Only_people_on_a_finished_shipment_can_rate()
    {
        var d = await w.DealAt("arrived");
        var ratings = $"/shipments/{d.Id}/ratings";
        await w.Fails("wrong_status", d.Buyer, "POST", ratings, new { to = d.Carrier.Id, stars = 5 });
        await w.Deliver(d);
        await w.Ok(d.Buyer, "POST", ratings, new { to = d.Carrier.Id, stars = 4 });
        var rated = (await w.Ok(d.Buyer, "GET", $"/shipments/{d.Id}"))["ratedByMe"]!.AsArray();
        Assert.Equal([d.Carrier.Id], rated.Select(r => (long)r!));
        await w.Fails("not_found", await w.Person(), "POST", ratings, new { to = d.Carrier.Id, stars = 1 });
        await w.Fails("bad_input", d.Buyer, "POST", ratings, new { to = d.Buyer.Id, stars = 5 });
    }

    [Fact]
    public async Task Deleting_an_account_waits_until_it_is_free_then_leaves_nothing_personal()
    {
        var d = await w.DealAt("arrived");
        await w.Fails("account_in_use", d.Carrier, "DELETE", "/me");
        await w.Deliver(d);
        await w.Fails("account_in_use", d.Carrier, "DELETE", "/me"); // still has money
        await w.Withdraw(d.Carrier, 9_000);
        await w.Fails("account_in_use", d.Carrier, "DELETE", "/me"); // the transfer is not done yet
        await w.Payments.SendTransfers();
        var paper = await w.Value<string>("SELECT id_front_file FROM carrier_profiles WHERE user_id = @Id", new { d.Carrier.Id });
        Assert.True(File.Exists(Path.Combine(w.Uploads, paper!)));
        await w.Ok(d.Carrier, "DELETE", "/me");
        await w.Fails("login_required", d.Carrier, "GET", "/me");
        Assert.Equal($"deleted-{d.Carrier.Id}/", await w.Value<string>("SELECT CONCAT(phone, '/', name) FROM users WHERE id = @Id", new { d.Carrier.Id }));
        Assert.False(File.Exists(Path.Combine(w.Uploads, paper!)));
        Assert.Equal("delivered", await w.StatusOf(d));
    }

    [Fact]
    public async Task Logging_out_ends_the_login_and_the_store_pages_are_public()
    {
        var p = await w.Person();
        await w.Ok(p, "POST", "/auth/logout");
        await w.Fails("login_required", p, "GET", "/me");
        foreach (var page in new[] { "/privacy", "/terms", "/delete-account", "/paid" })
        {
            using var response = await w.Send(null, "GET", page);
            Assert.Equal(200, (int)response.StatusCode);
            Assert.Equal("text/html", response.Content.Headers.ContentType!.MediaType);
        }
    }

    [Fact]
    public async Task The_suggested_price_grows_with_the_road_and_follows_the_admin()
    {
        var p = await w.Person();
        string Quote(double toLat, string vehicle = "car") =>
            $"/quote?fromLat=30.0444&fromLng=31.2357&toLat={toLat}&toLng=31.2357&vehicle={vehicle}";

        // No distance: only the start price.
        Assert.Equal(5_000, (long)(await w.Ok(p, "GET", Quote(30.0444)))["suggested"]!);
        var near = await w.Ok(p, "GET", Quote(30.08));
        var far = await w.Ok(p, "GET", Quote(30.30));
        Assert.True((long)far["suggested"]! > (long)near["suggested"]!);
        Assert.Equal(0, (long)far["suggested"]! % Pricing.Step);
        Assert.True((long)(await w.Ok(p, "GET", Quote(30.30, "truck")))["suggested"]! > (long)far["suggested"]!);
        await w.Fails("bad_input", p, "GET", Quote(30.30, "rocket"));

        var admin = await w.WithRole("admin");
        await w.Ok(admin, "PATCH", "/admin/settings", new Dictionary<string, long> { ["price_start_car"] = 0, ["price_km_car"] = 1_000 });
        try
        {
            var km = Pricing.RoadKm(30.0444, 31.2357, 30.30, 31.2357);
            var expected = ((long)Math.Ceiling(1_000 * km) + 499) / 500 * 500;
            Assert.Equal(expected, (long)(await w.Ok(p, "GET", Quote(30.30)))["suggested"]!);
        }
        finally
        {
            await w.Ok(admin, "PATCH", "/admin/settings", new Dictionary<string, long> { ["price_start_car"] = 5_000, ["price_km_car"] = 700 });
        }
    }

    [Fact]
    public async Task People_on_a_shipment_chat_until_it_ends_and_are_told_once()
    {
        var d = await w.DealAt("arrived");
        var path = $"/shipments/{d.Id}/messages";
        long Unread(System.Text.Json.Nodes.JsonNode view) => (long)view["unreadMessages"]!;
        Task<long> Notices(Person p) => w.Value<long>(
            "SELECT COUNT(*) FROM notifications WHERE user_id = @Id AND shipment_id = @s AND text LIKE 'رسالة جديدة%'",
            new { p.Id, s = d.Id });

        await w.Ok(d.Seller, "POST", path, new { text = "Hello" });
        await w.Ok(d.Seller, "POST", path, new { text = "Are you there?" });
        Assert.Equal(2, Unread(await w.Ok(d.Buyer, "GET", $"/shipments/{d.Id}")));
        Assert.Equal(1, await Notices(d.Buyer));
        Assert.Equal(1, await Notices(d.Carrier));

        var seen = await w.Ok(d.Buyer, "GET", path);
        Assert.True((bool)seen["open"]!);
        Assert.Equal(["Hello", "Are you there?"], seen["messages"]!.AsArray().Select(m => (string)m!["text"]!));
        Assert.False((bool)seen["messages"]![0]!["mine"]!);
        Assert.Equal(0, Unread(await w.Ok(d.Buyer, "GET", $"/shipments/{d.Id}")));

        // Read, so the next message is a new conversation for the buyer.
        await w.Ok(d.Carrier, "POST", path, new { text = "Outside" });
        Assert.Equal(2, await Notices(d.Buyer));
        Assert.True((bool)(await w.Ok(d.Carrier, "GET", path))["messages"]![2]!["mine"]!);

        await w.Fails("not_found", await w.Person(), "GET", path);
        await w.Fails("bad_input", d.Buyer, "POST", path, new { text = "" });

        await w.Deliver(d);
        Assert.False((bool)(await w.Ok(d.Buyer, "GET", path))["open"]!);
        await w.Fails("wrong_status", d.Buyer, "POST", path, new { text = "Thanks" });
    }
}
