namespace Torod.Api;

/// <summary>Numbers the admin changes while the system runs.</summary>
public sealed class Settings
{
    /// <summary>Starting value and allowed range of each one.</summary>
    public static readonly IReadOnlyDictionary<string, (long Start, long Min, long Max)> Rules = MakeRules();

    private static Dictionary<string, (long, long, long)> MakeRules()
    {
        var rules = new Dictionary<string, (long, long, long)>
        {
            ["commission_bps"] = (1000, 0, 5000),
            ["cancel_fee_bps"] = (2500, 0, 5000),
            ["pay_minutes"] = (15, 5, 1440),
            ["open_hours"] = (72, 1, 720),
            ["delivery_hours"] = (72, 1, 720),
            ["new_carrier_goods_cap"] = (200_000, 0, Check.MaxAmount),
            ["trusted_carrier_goods_cap"] = (2_000_000, 0, Check.MaxAmount),
            ["trusted_after_trips"] = (10, 0, 1000),
            // Covers what the payment company takes from the whole amount.
            ["service_fee_bps"] = (0, 0, 1000),
            ["service_fee_fixed"] = (0, 0, 10_000),
            // Emergency stops: 1 is on.
            ["payments_on"] = (1, 0, 1),
            ["withdrawals_on"] = (1, 0, 1),
        };
        // The suggested price of each kind of vehicle, see Pricing.
        foreach (var (kind, (start, perKm)) in Pricing.Defaults)
        {
            rules[$"price_start_{kind}"] = (start, 0, 10_000_000);
            rules[$"price_km_{kind}"] = (perKm, 0, 1_000_000);
        }
        return rules;
    }

    public Dictionary<string, long> Values { get; } = Rules.ToDictionary(r => r.Key, r => r.Value.Start);

    public long CommissionBps => Values["commission_bps"];
    public long CancelFeeBps => Values["cancel_fee_bps"];
    public long PayMinutes => Values["pay_minutes"];
    public long OpenHours => Values["open_hours"];
    public long DeliveryHours => Values["delivery_hours"];
    public long NewCarrierGoodsCap => Values["new_carrier_goods_cap"];
    public long TrustedCarrierGoodsCap => Values["trusted_carrier_goods_cap"];
    public long TrustedAfterTrips => Values["trusted_after_trips"];

    public bool PaymentsOn => Values["payments_on"] == 1;
    public bool WithdrawalsOn => Values["withdrawals_on"] == 1;

    public long ServiceFee(long buyerTotal) =>
        Money.Share(buyerTotal, Values["service_fee_bps"]) + Values["service_fee_fixed"];

    public static async Task<Settings> Read(Sql sql)
    {
        var settings = new Settings();
        foreach (var (name, value) in await sql.All<(string, long)>("SELECT name, value FROM settings"))
            if (Rules.ContainsKey(name)) settings.Values[name] = value;
        return settings;
    }
}
