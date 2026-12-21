namespace Torod.Api;

public static class Status
{
    private static readonly Dictionary<string, string[]> Moves = new()
    {
        ["awaiting_approval"] = ["open", "cancelled", "expired"],
        ["open"] = ["awaiting_payment", "cancelled", "expired"],
        ["awaiting_payment"] = ["open", "funded", "cancelled"],
        ["funded"] = ["heading_to_pickup", "cancelled", "disputed"],
        ["heading_to_pickup"] = ["in_transit", "cancelled", "disputed"],
        ["in_transit"] = ["at_receiver", "disputed"],
        ["at_receiver"] = ["delivered", "returning", "disputed"],
        ["returning"] = ["returned", "disputed"],
        ["disputed"] = ["delivered", "returning", "resolved"],
        ["delivered"] = [], ["returned"] = [], ["resolved"] = [], ["cancelled"] = [], ["expired"] = [],
    };

    public static readonly string[] Finished = Moves.Where(m => m.Value.Length == 0).Select(m => m.Key).ToArray();

    /// <summary>Paid, and the carrier is expected to finish before a deadline.</summary>
    public static readonly string[] OnTheJob = ["funded", "heading_to_pickup", "in_transit", "at_receiver", "returning"];

    public static bool CanMove(string from, string to) => Moves[from].Contains(to);
}

/// <summary>A row of the shipments table.</summary>
public sealed class Shipment
{
    public const string Columns = """
        s.*, ST_Latitude(s.pickup) AS pickup_lat, ST_Longitude(s.pickup) AS pickup_lng,
        ST_Latitude(s.dropoff) AS dropoff_lat, ST_Longitude(s.dropoff) AS dropoff_lng
        """;

    public long Id { get; set; }
    public string Status { get; set; } = "";
    public long CreatorId { get; set; }
    public string? CounterpartyPhone { get; set; }
    public long? BuyerId { get; set; }
    public long? SellerId { get; set; }
    public long? CarrierId { get; set; }
    public double PickupLat { get; set; }
    public double PickupLng { get; set; }
    public string PickupAddress { get; set; } = "";
    public double DropoffLat { get; set; }
    public double DropoffLng { get; set; }
    public string DropoffAddress { get; set; } = "";
    public string Description { get; set; } = "";
    public string Category { get; set; } = "";
    public int WeightKg { get; set; }
    public string VehicleKind { get; set; } = "";
    public long GoodsPrice { get; set; }
    public long AskedFee { get; set; }
    public string FeePayer { get; set; } = "";
    public long? OfferId { get; set; }
    public string? PaymentId { get; set; }
    public long? Fee { get; set; }
    public long? BuyerTotal { get; set; }
    public long? Commission { get; set; }
    public long? CancelFee { get; set; }
    public long? ServiceFee { get; set; }
    public string? PaidFrom { get; set; }
    public DateTime? PayBefore { get; set; }
    public DateTime? DeliverBefore { get; set; }
    public DateTime OpenBefore { get; set; }
    public DateTime? CarrierDueAt { get; set; }
    public int CodeVersion { get; set; }
    public int CodeAttempts { get; set; }
    public string? ReturnFault { get; set; }
    public string? PickupPhoto { get; set; }
    public double? CarrierLat { get; set; }
    public double? CarrierLng { get; set; }
    public DateTime? CarrierSeenAt { get; set; }
    public DateTime CreatedAt { get; set; }

    // Only in the nearby list.
    public double? Metres { get; set; }
    public long? MyPrice { get; set; }

    public long?[] Everyone => [BuyerId, SellerId, CarrierId];
    public bool Has(long userId) => Everyone.Contains(userId);

    /// <summary>Should have been at the pickup by now, and hasn't even set off.</summary>
    public bool CarrierIsLate => Status == "funded" && CarrierDueAt < DateTime.UtcNow;

    /// <summary>Whoever pays the fee picks the offer; when it is split, the buyer does.</summary>
    public long? Chooser => FeePayer == "seller" ? SellerId : BuyerId;

    public Terms Terms => new(GoodsPrice, Fee!.Value, BuyerTotal!.Value, Money.SellerShare(Fee.Value, FeePayer),
        Commission!.Value, CancelFee!.Value, ServiceFee ?? 0, PaidFrom == "wallet");

    /// <summary>What a card is charged.</summary>
    public long CardTotal => BuyerTotal!.Value + (ServiceFee ?? 0);

    public Parties Parties => new(Id, BuyerId!.Value, SellerId!.Value, CarrierId!.Value);

    public List<string> RolesOf(long userId)
    {
        var roles = new List<string>();
        if (BuyerId == userId) roles.Add("buyer");
        if (SellerId == userId) roles.Add("seller");
        if (CarrierId == userId) roles.Add("carrier");
        return roles;
    }

    /// <summary>Safe for any carrier to see: no names, phones or money terms.</summary>
    public Dictionary<string, object?> Summary() => new()
    {
        ["id"] = Id, ["status"] = Status, ["description"] = Description, ["category"] = Category,
        ["weightKg"] = WeightKg, ["vehicleKind"] = VehicleKind, ["goodsPrice"] = GoodsPrice, ["askedFee"] = AskedFee,
        ["feePayer"] = FeePayer, ["createdAt"] = CreatedAt, ["openBefore"] = OpenBefore,
        ["pickup"] = new { lat = PickupLat, lng = PickupLng, address = PickupAddress },
        ["dropoff"] = new { lat = DropoffLat, lng = DropoffLng, address = DropoffAddress },
    };
}

public sealed record Place(double Lat, double Lng, string Address)
{
    public Place Checked()
    {
        Check.Point(Lat, Lng);
        return this with { Address = Check.Text(Address, "address", 3, 300) };
    }
}

/// <param name="Role">Which side the creator is on. Ignored when nothing is being sold.</param>
/// <param name="OtherPhone">The other side. Left out when the creator is only moving their own things.</param>
public sealed record NewShipment(
    string Role, Place Pickup, Place Dropoff, string Description, string Category, int WeightKg,
    string VehicleKind, long GoodsPrice, long AskedFee, Guid[] Photos, string FeePayer = "buyer", string? OtherPhone = null)
{
    public bool IsSale => GoodsPrice > 0;

    public NewShipment Checked()
    {
        Check.OneOf(Role, "role", "buyer", "seller");
        Check.OneOf(Category, "category", "parcel", "furniture", "goods", "building", "food", "other");
        Check.That(WeightKg is >= 1 and <= 60_000, "weightKg", "1 to 60000");
        Check.OneOf(VehicleKind, "vehicleKind", Carriers.VehicleKinds);
        Check.Amount(GoodsPrice, "goodsPrice");
        Check.Amount(AskedFee, "askedFee", 100);
        Check.OneOf(FeePayer, "feePayer", "buyer", "seller", "split");
        Check.That(Photos.Length is >= 1 and <= 8, "photos", "1 to 8");
        Check.That(IsSale == OtherPhone is not null, "otherPhone", "needed when goods are sold, and only then");
        Check.That(IsSale || FeePayer == "buyer", "feePayer", "nothing is sold, so the creator pays the fee");
        return this with
        {
            Pickup = Pickup.Checked(), Dropoff = Dropoff.Checked(),
            Description = Check.Text(Description, "description", 3, 1000),
            OtherPhone = OtherPhone is null ? null : Check.Phone(OtherPhone, "otherPhone"),
        };
    }
}
