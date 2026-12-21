using System.Text.Json;

namespace Torod.Api;

public static class Admin
{
    public sealed record CarrierDecision(string Status, string? Note = null);
    public sealed record VehicleDecision(string Status);
    public sealed record Resolution(string Outcome, string Note);
    public sealed record AccountChange(string? Role = null, bool? Blocked = null);

    private sealed class Search
    {
        public bool All { get; }
        public long? Number { get; }
        public string Like { get; }
        public string Phone { get; }

        public Search(string typed)
        {
            var text = Check.Text(typed, "q", 0, 100);
            // As typed on an Arabic keyboard too.
            var digits = string.Concat(text.Select(c => c is >= '٠' and <= '٩' ? (char)(c - '٠' + '0') : c));
            All = text == "";
            Number = long.TryParse(digits, out var number) ? number : null;
            Like = $"%{text.Replace("\\", "\\\\").Replace("%", "\\%").Replace("_", "\\_")}%";
            // Kept as +201..., usually typed as 01...
            var phone = digits.Replace(" ", "").TrimStart('+', '0');
            Phone = phone.Length >= 4 && phone.All(char.IsAsciiDigit) ? $"%{phone}%" : "";
        }
    }

    public static void Map(IEndpointRouteBuilder root)
    {
        var app = root.MapGroup("/admin").WithMetadata(new Needs("staff"));
        var adminOnly = new Needs("admin");

        app.MapGet("carriers", (Db db) => db.Read(async sql =>
        {
            var people = await sql.Rows(
                """
                SELECT c.user_id AS userId, u.name, u.phone, c.status, c.note, c.id_front_file AS idFront,
                  c.id_back_file AS idBack, c.selfie_file AS selfie
                FROM carrier_profiles c JOIN users u ON u.id = c.user_id
                ORDER BY c.status = 'pending' DESC, c.updated_at DESC LIMIT 200
                """);
            var vehicles = await sql.Rows(
                "SELECT id, user_id AS userId, kind, plate, status, licence_file AS licence FROM vehicles WHERE user_id IN @ids",
                new { ids = people.Select(p => p["userId"]).ToArray() });
            foreach (var p in people) p["vehicles"] = vehicles.Where(v => Equals(v["userId"], p["userId"]));
            return people;
        }));

        app.MapPatch("carriers/{id:long}", async (User me, long id, CarrierDecision b, Db db) =>
        {
            Check.OneOf(b.Status, "status", "approved", "rejected", "suspended");
            var note = b.Note is null ? null : Check.Text(b.Note, "note", 0, 300);
            if (id == me.Id) throw new AppError("conflict_of_interest");
            await db.Tx(async sql =>
            {
                var found = await sql.Run("UPDATE carrier_profiles SET status = @Status, note = @note WHERE user_id = @id",
                    new { b.Status, note, id });
                if (found == 0) throw new AppError("not_found");
                await ShipmentService.Tell(sql, null, [id], b.Status switch
                {
                    "approved" => "حسابك اتوثق.",
                    "rejected" => "أوراقك اترفضت. افتح \"أنقل\" واعرف السبب وابعتها تاني.",
                    _ => "حسابك كناقل اتوقف. افتح \"أنقل\" واعرف السبب.",
                });
                await ShipmentService.Audit(sql, me, "carrier.status", $"user:{id}", new { b.Status, note });
            });
            return Results.NoContent();
        });

        app.MapPatch("vehicles/{id:long}", async (User me, long id, VehicleDecision b, Db db) =>
        {
            Check.OneOf(b.Status, "status", "approved", "rejected");
            await db.Tx(async sql =>
            {
                var owner = await sql.Value<long?>("SELECT user_id FROM vehicles WHERE id = @id FOR UPDATE", new { id })
                    ?? throw new AppError("not_found");
                if (owner == me.Id) throw new AppError("conflict_of_interest");
                await sql.Run("UPDATE vehicles SET status = @Status WHERE id = @id", new { b.Status, id });
                await ShipmentService.Tell(sql, null, [owner], b.Status == "approved"
                    ? "عربيتك اتوثقت."
                    : "رخصة عربيتك اترفضت. ضيفها تاني بصورة واضحة.");
                await ShipmentService.Audit(sql, me, "vehicle.status", $"vehicle:{id}", b);
            });
            return Results.NoContent();
        });

        app.MapGet("disputes", (Db db) => db.Read(sql => sql.Rows(
            """
            SELECT id, shipment_id AS shipmentId, reason, status, outcome, note, opened_by AS openedBy, created_at AS at
            FROM disputes ORDER BY status = 'open' DESC, id DESC LIMIT 200
            """)));

        app.MapPost("shipments/{id:long}/resolve", (User me, long id, Resolution b, ShipmentService s) =>
            s.Resolve(me, id, b.Outcome, b.Note));

        // By number, words in the description, or the phone of anyone on it.
        app.MapGet("shipments", (Db db, string q = "") => db.Read(sql => sql.Rows(
            """
            SELECT id, status, description, goods_price AS goodsPrice, fee, created_at AS createdAt
            FROM shipments s WHERE @all OR s.id = @number OR s.description LIKE @like
              OR EXISTS (SELECT 1 FROM users u WHERE u.id IN (s.buyer_id, s.seller_id, s.carrier_id) AND u.phone LIKE @phone)
            ORDER BY s.id DESC LIMIT 200
            """, new Search(q))));

        app.MapGet("users", (Db db, string q = "") => db.Read(sql => sql.Rows(
            """
            SELECT u.id, u.phone, u.name, u.role, CAST(u.blocked AS SIGNED) AS blocked, u.created_at AS createdAt, c.status AS carrier,
              (SELECT CAST(COALESCE(SUM(e.amount), 0) AS SIGNED) FROM ledger_entries e WHERE e.account = 'user' AND e.owner_id = u.id) AS balance
            FROM users u LEFT JOIN carrier_profiles c ON c.user_id = u.id
            WHERE u.phone LIKE '+%' AND (@all OR u.id = @number OR u.name LIKE @like OR u.phone LIKE @phone)
            ORDER BY u.id DESC LIMIT 200
            """, new Search(q)))).WithMetadata(adminOnly);

        // Totals to compare with the payment company's statement.
        app.MapGet("accounts", async (Db db, PaymentService payments) =>
        {
            var payoutBudget = await payments.Budget();
            return await db.Read(async sql =>
            {
                var check = (await sql.Rows(
                    "SELECT DATE_FORMAT(day, '%Y-%m-%d') AS day, checked, CAST(problems AS CHAR) AS problems FROM daily_checks ORDER BY day DESC LIMIT 1"))
                    .FirstOrDefault();
                if (check is not null) check["problems"] = JsonSerializer.Deserialize<string[]>((string)check["problems"]!);
                var totals = (await sql.All<(string Account, long Total)>(
                    "SELECT account, CAST(SUM(amount) AS SIGNED) FROM ledger_entries GROUP BY account")).ToDictionary(r => r.Account, r => r.Total);
                return new
                {
                    payoutBudget, lastCheck = check,
                    atProvider = -totals.GetValueOrDefault("provider"), held = totals.GetValueOrDefault("escrow"),
                    owedToUsers = totals.GetValueOrDefault("user"), revenue = totals.GetValueOrDefault("revenue"),
                    unfinishedTransfers = await sql.Rows(
                        """
                        SELECT id, kind, user_id AS userId, amount, method, tries, status, error FROM transfers
                        WHERE status IN ('pending', 'processing') OR (status = 'failed' AND kind = 'refund') ORDER BY created_at LIMIT 200
                        """),
                    debts = await sql.Rows(
                        """
                        SELECT owner_id AS userId, CAST(SUM(amount) AS SIGNED) AS balance FROM ledger_entries
                        WHERE account = 'user' GROUP BY owner_id HAVING balance < 0
                        """),
                };
            });
        }).WithMetadata(adminOnly);

        app.MapPost("transfers/{id:guid}/retry", async (User me, Guid id, PaymentService payments) =>
        {
            await payments.RetryRefund(me, id);
            return Results.NoContent();
        }).WithMetadata(adminOnly);

        app.MapGet("settings", (Db db) => db.Read(async sql => (await Settings.Read(sql)).Values));

        app.MapPatch("settings", async (User me, Dictionary<string, long> body, Db db) =>
        {
            foreach (var (name, value) in body)
            {
                Check.That(Settings.Rules.ContainsKey(name), name, "unknown setting");
                var rule = Settings.Rules[name];
                Check.That(value >= rule.Min && value <= rule.Max, name, $"{rule.Min} to {rule.Max}");
            }
            return await db.Tx(async sql =>
            {
                foreach (var (name, value) in body)
                    await sql.Run("REPLACE INTO settings (name, value) VALUES (@name, @value)", new { name, value });
                await ShipmentService.Audit(sql, me, "settings", "settings", body);
                return (await Settings.Read(sql)).Values;
            });
        }).WithMetadata(adminOnly);

        app.MapPatch("users/{id:long}", async (User me, long id, AccountChange b, Db db) =>
        {
            if (b.Role is not null) Check.OneOf(b.Role, "role", "user", "staff", "admin");
            Check.That(b.Role is not null || b.Blocked is not null, "role", "role or blocked");
            if (id == me.Id) throw new AppError("forbidden"); // so the last admin can't lock everyone out
            await db.Tx(async sql =>
            {
                var found = await sql.Run(
                    "UPDATE users SET role = COALESCE(@Role, role), blocked = COALESCE(@Blocked, blocked) WHERE id = @id",
                    new { b.Role, b.Blocked, id });
                if (found == 0) throw new AppError("not_found");
                await ShipmentService.Audit(sql, me, "user", $"user:{id}", b);
            });
            return Results.NoContent();
        }).WithMetadata(adminOnly);

        app.MapGet("audit", (Db db) => db.Read(sql => sql.Rows("SELECT * FROM audit_log ORDER BY id DESC LIMIT 200")))
            .WithMetadata(adminOnly);
    }
}
