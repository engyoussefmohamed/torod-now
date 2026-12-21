namespace Torod.Api;

/// <param name="BuyerTotal">The buyer's share of the deal, without the service fee.</param>
/// <param name="CancelFee">What the carrier gets if the shipment is cancelled after they set off.</param>
/// <param name="ServiceFee">Held on top of the buyer's share. Zero when paid from the wallet.</param>
public sealed record Terms(long Goods, long Fee, long BuyerTotal, long SellerFee, long Commission, long CancelFee,
    long ServiceFee = 0, bool FromWallet = false);

/// <param name="Amount">Positive: we owe it or earned it.</param>
public sealed record Post(string Account, long? Owner, long Amount);

public sealed record Parties(long Shipment, long Buyer, long Seller, long Carrier);

/// <summary>How held money leaves escrow.</summary>
/// <param name="Refund">What the payment company must send back. Zero when the wallet paid: the posts already return it.</param>
public sealed record Settlement(long Refund, List<Post> Posts);

/// <summary>Pure money rules. Every amount is a whole number of piastres.</summary>
public static class Money
{
    /// <summary>Rates are in hundredths of a percent.</summary>
    public static long Share(long amount, long bps) => amount * bps / 10_000;

    public static long SellerShare(long fee, string payer) => payer switch
    {
        "buyer" => 0,
        "seller" => fee,
        _ => fee / 2,
    };

    public static Terms MakeTerms(long goods, long fee, string payer, long commissionBps, long cancelBps)
    {
        var sellerFee = SellerShare(fee, payer);
        return new Terms(goods, fee, goods + fee - sellerFee, sellerFee, Share(fee, commissionBps), Share(fee, cancelBps));
    }

    /// <param name="feeBack">The service fee is kept, unless the deal failed through no fault of the buyer, such as a carrier who never set off.</param>
    private static Settlement Settle(Terms t, Parties p, long refund, bool feeBack, params Post[] posts)
    {
        if (feeBack) refund += t.ServiceFee;
        return new Settlement(t.FromWallet ? 0 : refund,
            new[]
                {
                    new Post("escrow", p.Shipment, -t.BuyerTotal - t.ServiceFee),
                    t.FromWallet ? User(p.Buyer, refund) : new Post("provider", null, refund),
                    new Post("revenue", null, feeBack ? 0 : t.ServiceFee),
                }
                .Concat(posts).Where(x => x.Amount != 0).ToList());
    }

    private static Post User(long id, long amount) => new("user", id, amount);
    private static Post CarrierEarns(Terms t, Parties p) => User(p.Carrier, t.Fee - t.Commission);
    private static Post WeEarn(Terms t) => new("revenue", null, t.Commission);

    public static Settlement Delivered(Terms t, Parties p) =>
        Settle(t, p, 0, false, User(p.Seller, t.Goods - t.SellerFee), CarrierEarns(t, p), WeEarn(t));

    public static Settlement RefundedInFull(Terms t, Parties p, bool byBuyer = false) =>
        Settle(t, p, t.BuyerTotal, !byBuyer);

    /// <summary>Cancelled while the carrier is on the way to pick up. The one at fault pays.</summary>
    public static Settlement CancelledOnTheWay(Terms t, Parties p, bool byBuyer) => byBuyer
        ? Settle(t, p, t.BuyerTotal - t.CancelFee, false, User(p.Carrier, t.CancelFee))
        : Settle(t, p, t.BuyerTotal, true, User(p.Seller, -t.CancelFee), User(p.Carrier, t.CancelFee));

    /// <summary>Goods are back with the seller. The one at fault pays the whole fee.</summary>
    public static Settlement Returned(Terms t, Parties p, bool buyerFault) => buyerFault
        ? Settle(t, p, t.BuyerTotal - t.Fee, false, CarrierEarns(t, p), WeEarn(t))
        : Settle(t, p, t.BuyerTotal, true, User(p.Seller, -t.Fee), CarrierEarns(t, p), WeEarn(t));
}

public static class Ledger
{
    /// <summary>Writes one balanced transaction. The ref is unique, so the same event can't post twice.</summary>
    public static async Task Write(Sql sql, string @ref, long? shipmentId, IReadOnlyCollection<Post> posts)
    {
        if (posts.Sum(p => p.Amount) != 0) throw new InvalidOperationException($"unbalanced ledger transaction {@ref}");
        var txn = await sql.Insert("INSERT INTO ledger_txns (ref, shipment_id) VALUES (@ref, @shipmentId)", new { @ref, shipmentId });
        await sql.Run("INSERT INTO ledger_entries (txn_id, account, owner_id, amount) VALUES (@txn, @Account, @Owner, @Amount)",
            posts.Select(p => new { txn, p.Account, p.Owner, p.Amount }));
    }

    /// <summary>Negative means the user owes the platform; the next earnings pay it off.</summary>
    public static Task<long> Balance(Sql sql, long userId) => sql.Value<long>(
        "SELECT CAST(COALESCE(SUM(amount), 0) AS SIGNED) FROM ledger_entries WHERE account = 'user' AND owner_id = @userId",
        new { userId });
}
