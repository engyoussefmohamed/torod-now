namespace Torod.Api;

public static class ShipmentEndpoints
{
    public sealed record Answer(bool Accept);
    public sealed record NewOffer(long Price, int EtaMinutes);
    public sealed record Raised(long AskedFee);
    public sealed record Choice(long OfferId, long Price);
    public sealed record PickUp(string Code, Guid Photo);
    public sealed record WithCode(string Code);
    public sealed record Point(double Lat, double Lng);
    public sealed record Refusal(bool GoodsAreFine, string Reason, Guid[]? Photos = null);
    public sealed record Report(string Reason, Guid[]? Photos = null);
    public sealed record Rating(long To, int Stars, string? Comment = null);

    private static async Task<IResult> Done(Task work)
    {
        await work;
        return Results.NoContent();
    }

    public static void Map(IEndpointRouteBuilder root)
    {
        var app = root.MapGroup("/shipments");
        app.MapPost("", (User me, NewShipment b, ShipmentService s) => s.Create(me, b));
        app.MapGet("", (User me, ShipmentService s) => s.List(me));
        app.MapGet("nearby", (User me, double lat, double lng, ShipmentService s, double km = 30) => s.Nearby(me, lat, lng, km));

        root.MapPost("/carrier/location", async (User me, Point b, ShipmentService s) => new { active = await s.Locate(me, b.Lat, b.Lng) });

        var one = app.MapGroup("{id:long}");
        one.MapGet("", (User me, long id, ShipmentService s) => s.View(me, id));
        one.MapPost("answer", (User me, long id, Answer b, ShipmentService s) => s.Answer(me, id, b.Accept));
        one.MapGet("offers", (User me, long id, ShipmentService s) => s.Offers(me, id));
        one.MapPost("offers", (User me, long id, NewOffer b, ShipmentService s) => Done(s.Offer(me, id, b.Price, b.EtaMinutes)));
        one.MapDelete("offers", (User me, long id, ShipmentService s) => Done(s.WithdrawOffer(me, id)));
        one.MapPost("raise", (User me, long id, Raised b, ShipmentService s) => s.Raise(me, id, b.AskedFee));
        one.MapPost("choose", (User me, long id, Choice b, ShipmentService s) => s.Choose(me, id, b.OfferId, b.Price));
        one.MapGet("code", (User me, long id, ShipmentService s) => s.MyCode(me, id, renew: false));
        one.MapPost("code", (User me, long id, ShipmentService s) => s.MyCode(me, id, renew: true));
        one.MapPost("head", (User me, long id, ShipmentService s) => s.Head(me, id));
        one.MapPost("pickup", (User me, long id, PickUp b, ShipmentService s) => s.PickUp(me, id, b.Code, b.Photo));
        one.MapPost("arrive", (User me, long id, ShipmentService s) => s.Arrive(me, id));
        one.MapPost("deliver", (User me, long id, WithCode b, ShipmentService s) => s.Deliver(me, id, b.Code));
        one.MapPost("returned", (User me, long id, WithCode b, ShipmentService s) => s.ConfirmReturn(me, id, b.Code));
        one.MapPost("cancel", (User me, long id, ShipmentService s, string? seen = null) => Done(s.Cancel(me, id, seen)));
        one.MapPost("refuse", (User me, long id, Refusal b, ShipmentService s) => s.Refuse(me, id, b.GoodsAreFine, b.Reason, b.Photos ?? []));
        one.MapPost("dispute", (User me, long id, Report b, ShipmentService s) => s.Dispute(me, id, b.Reason, b.Photos ?? []));
        one.MapPost("ratings", (User me, long id, Rating b, ShipmentService s) => Done(s.Rate(me, id, b.To, b.Stars, b.Comment)));
        one.MapPost("pay", (User me, long id, PaymentService p) => p.Pay(me, id));
        one.MapPost("pay-from-wallet", (User me, long id, PaymentService p) => p.PayFromWallet(me, id));
    }
}
