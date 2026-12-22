namespace Torod.Api;

/// <summary>
/// The price we suggest for moving a shipment: a start price and a price per road kilometre for each
/// kind of vehicle, both set by the admin. Only a suggestion: people can ask or offer anything.
/// </summary>
public static class Pricing
{
    /// <summary>Starting values in piastres: the start price, then the price per kilometre.</summary>
    public static readonly IReadOnlyDictionary<string, (long Start, long PerKm)> Defaults =
        new Dictionary<string, (long, long)>
        {
            ["motorcycle"] = (3_000, 500),
            ["car"] = (5_000, 700),
            ["suzuki"] = (12_000, 1_000),
            ["pickup"] = (20_000, 1_400),
            ["jumbo"] = (40_000, 2_200),
            ["truck"] = (70_000, 3_000),
            ["trailer"] = (120_000, 4_500),
        };

    /// <summary>Roads wind: a trip is about this much longer than the straight line.</summary>
    public const double RoadFactor = 1.3;

    /// <summary>Suggestions are rounded up to whole 5 pounds.</summary>
    public const long Step = 500;

    public static double RoadKm(double lat1, double lng1, double lat2, double lng2)
    {
        static double Rad(double d) => d * Math.PI / 180;
        var a = Math.Pow(Math.Sin(Rad(lat2 - lat1) / 2), 2)
            + Math.Cos(Rad(lat1)) * Math.Cos(Rad(lat2)) * Math.Pow(Math.Sin(Rad(lng2 - lng1) / 2), 2);
        return 6371 * 2 * Math.Asin(Math.Sqrt(a)) * RoadFactor;
    }

    public static long Suggest(Settings settings, string kind, double km)
    {
        var raw = settings.Values[$"price_start_{kind}"] + (long)Math.Ceiling(settings.Values[$"price_km_{kind}"] * km);
        return (raw + Step - 1) / Step * Step;
    }

    public static void Map(IEndpointRouteBuilder app) =>
        app.MapGet("/quote", async (User me, double fromLat, double fromLng, double toLat, double toLng, string vehicle, Db db) =>
        {
            Check.Point(fromLat, fromLng);
            Check.Point(toLat, toLng);
            Check.OneOf(vehicle, "vehicle", Carriers.VehicleKinds);
            var settings = await db.Read(Settings.Read);
            var km = RoadKm(fromLat, fromLng, toLat, toLng);
            return new { km = Math.Round(km, 1), suggested = Suggest(settings, vehicle, km) };
        });
}
