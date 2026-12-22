namespace Torod.Api;

/// <summary>
/// Messages between the people on one shipment. Anyone on it reads them; they can be sent from when
/// the deal is agreed until it ends. Staff read them when deciding a report.
/// </summary>
public static class Chat
{
    public sealed record NewMessage(string Text);

    private const int PerMinute = 20;

    /// <summary>The shipment, if this person is on it.</summary>
    private static async Task<Shipment> Mine(Sql sql, User me, long id, bool forUpdate = false)
    {
        var s = await sql.One<Shipment>(
            $"SELECT {Shipment.Columns} FROM shipments s WHERE s.id = @id{(forUpdate ? " FOR UPDATE" : "")}", new { id })
            ?? throw new AppError("not_found");
        if (s.RolesOf(me.Id).Count == 0 && !me.IsStaff) throw new AppError("not_found");
        return s;
    }

    /// <summary>Not before the other side agreed, and not after the end.</summary>
    public static bool Open(string status) => status != "awaiting_approval" && !Status.Finished.Contains(status);

    public static Task<long> Unread(Sql sql, long shipmentId, long userId) => sql.Value<long>(
        """
        SELECT COUNT(*) FROM messages m
        WHERE m.shipment_id = @shipmentId AND m.sender_id <> @userId
          AND m.id > COALESCE((SELECT last_id FROM message_reads WHERE shipment_id = @shipmentId AND user_id = @userId), 0)
        """, new { shipmentId, userId });

    private static Task Read(Sql sql, long shipmentId, long userId, long lastId) => sql.Run(
        """
        INSERT INTO message_reads (shipment_id, user_id, last_id) VALUES (@shipmentId, @userId, @lastId)
        ON DUPLICATE KEY UPDATE last_id = GREATEST(last_id, @lastId)
        """, new { shipmentId, userId, lastId });

    private static async Task<List<Dictionary<string, object?>>> List(Sql sql, long id, long me)
    {
        var rows = await sql.Rows(
        """
        SELECT * FROM (
          SELECT m.id, m.sender_id AS `from`, u.name, m.text, m.created_at AS at, m.sender_id = @me AS mine
          FROM messages m JOIN users u ON u.id = m.sender_id
          WHERE m.shipment_id = @id ORDER BY m.id DESC LIMIT 300
        ) AS last ORDER BY id
        """, new { id, me });
        foreach (var r in rows) r["mine"] = Convert.ToInt64(r["mine"]) == 1;
        return rows;
    }

    public static void Map(IEndpointRouteBuilder root)
    {
        var app = root.MapGroup("/shipments/{id:long}/messages");

        app.MapGet("", (User me, long id, Db db) => db.Tx(async sql =>
        {
            var s = await Mine(sql, me, id);
            var messages = await List(sql, id, me.Id);
            if (messages.Count > 0 && s.RolesOf(me.Id).Count > 0) await Read(sql, id, me.Id, (long)messages[^1]["id"]!);
            return new { open = Open(s.Status) && s.RolesOf(me.Id).Count > 0, messages };
        }));

        app.MapPost("", (User me, long id, NewMessage b, Db db) =>
        {
            var text = Check.Text(b.Text, "text", 1, 1000);
            return db.Tx(async sql =>
            {
                var s = await Mine(sql, me, id, forUpdate: true);
                if (s.RolesOf(me.Id).Count == 0 || !Open(s.Status)) throw new AppError("wrong_status", new { status = s.Status });
                var lately = await sql.Value<long>(
                    "SELECT COUNT(*) FROM messages WHERE sender_id = @Id AND created_at > NOW(3) - INTERVAL 1 MINUTE", new { me.Id });
                if (lately >= PerMinute) throw new AppError("too_many");

                var before = await sql.Value<long?>("SELECT MAX(id) FROM messages WHERE shipment_id = @id", new { id }) ?? 0;
                await sql.Run("INSERT INTO messages (shipment_id, sender_id, text) VALUES (@id, @me, @text)", new { id, me = me.Id, text });
                var made = await sql.Value<long>("SELECT LAST_INSERT_ID()");
                await Read(sql, id, me.Id, made);

                // One notice for each new conversation, not one per message.
                foreach (var other in s.Everyone.Where(u => u is not null && u != me.Id).Distinct())
                {
                    var seen = await sql.Value<long?>(
                        "SELECT last_id FROM message_reads WHERE shipment_id = @id AND user_id = @other", new { id, other }) ?? 0;
                    if (seen >= before)
                        await ShipmentService.Tell(sql, id, [other], $"رسالة جديدة من {(me.Name == "" ? "مستخدم" : me.Name)} في شحنة رقم {id}.");
                }
                return new { open = true, messages = await List(sql, id, me.Id) };
            });
        });
    }
}
