namespace Torod.Api;

public static class Carriers
{
    public static readonly string[] VehicleKinds = ["motorcycle", "car", "suzuki", "pickup", "jumbo", "truck", "trailer"];

    public sealed record Papers(Guid IdFront, Guid IdBack, Guid Selfie);
    public sealed record NewVehicle(string Kind, string Plate, Guid Licence);
    private sealed record Profile(string Status, string? Note);

    private static Task<object> Mine(Db db, long userId) => db.Read<object>(async sql =>
    {
        var profile = await sql.One<Profile>("SELECT status, note FROM carrier_profiles WHERE user_id = @userId", new { userId });
        var vehicles = await sql.Rows("SELECT id, kind, plate, status FROM vehicles WHERE user_id = @userId", new { userId });
        return new { status = profile?.Status ?? "none", note = profile?.Note, vehicles };
    });

    /// <summary>Approved, with an approved vehicle (of <paramref name="vehicleKind"/> when given).</summary>
    public static Task<bool> CanCarry(Sql sql, long userId, string? vehicleKind = null) => sql.Value<bool>(
        """
        SELECT EXISTS (SELECT 1 FROM carrier_profiles c JOIN vehicles v ON v.user_id = c.user_id
          WHERE c.user_id = @userId AND c.status = 'approved' AND v.status = 'approved'
            AND (@vehicleKind IS NULL OR v.kind = @vehicleKind))
        """, new { userId, vehicleKind });

    public static void Map(IEndpointRouteBuilder app)
    {
        app.MapGet("/carrier", (User me, Db db) => Mine(db, me.Id));

        app.MapPost("/carrier", async (User me, Papers body, Db db) =>
        {
            await db.Tx(async sql =>
            {
                await Files.MustOwn(sql, me.Id, body.IdFront, body.IdBack, body.Selfie);
                var status = await sql.Value<string>("SELECT status FROM carrier_profiles WHERE user_id = @Id FOR UPDATE", new { me.Id });
                // An approved or suspended carrier can't swap papers without staff.
                if (status is not (null or "pending" or "rejected")) throw new AppError("wrong_status");
                await sql.Run(
                    """
                    REPLACE INTO carrier_profiles (user_id, id_front_file, id_back_file, selfie_file)
                    VALUES (@Id, @front, @back, @selfie)
                    """, new
                    {
                        me.Id, front = body.IdFront.ToString(), back = body.IdBack.ToString(), selfie = body.Selfie.ToString(),
                    });
            });
            return await Mine(db, me.Id);
        });

        app.MapPost("/carrier/vehicles", async (User me, NewVehicle body, Db db) =>
        {
            var kind = Check.OneOf(body.Kind, "kind", VehicleKinds);
            var plate = Check.Text(body.Plate, "plate", 2, 30);
            await db.Tx(async sql =>
            {
                await Files.MustOwn(sql, me.Id, body.Licence);
                await sql.Run("INSERT INTO vehicles (user_id, kind, plate, licence_file) VALUES (@Id, @kind, @plate, @licence)",
                    new { me.Id, kind, plate, licence = body.Licence.ToString() });
            });
            return await Mine(db, me.Id);
        });
    }
}
