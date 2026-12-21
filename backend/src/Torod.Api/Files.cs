namespace Torod.Api;

public static class Files
{
    private const int MaxBytes = 8 * 1024 * 1024;
    private sealed record Row(long OwnerId, string Mime);

    /// <summary>Trusts the file's first bytes, never the name or type the phone claims.</summary>
    private static string? ImageType(ReadOnlySpan<byte> b)
    {
        if (b.StartsWith((ReadOnlySpan<byte>)[0xff, 0xd8, 0xff])) return "image/jpeg";
        if (b.StartsWith((ReadOnlySpan<byte>)[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) return "image/png";
        if (b.Length > 12 && b.StartsWith("RIFF"u8) && b[8..].StartsWith("WEBP"u8)) return "image/webp";
        return null;
    }

    public static string PathOf(AppConfig config, string id) => Path.Combine(config.UploadDir, id);

    public static async Task MustOwn(Sql sql, long userId, params Guid[] files)
    {
        var ids = files.Distinct().Select(f => f.ToString()).ToArray();
        // Locked, so Cleanup can't remove one while it is being attached.
        var found = await sql.All<string>("SELECT id FROM files WHERE owner_id = @userId AND id IN @ids FOR SHARE", new { userId, ids });
        Check.That(found.Count == ids.Length, "file", "unknown file");
    }

    public static void Map(IEndpointRouteBuilder app)
    {
        app.MapPost("/files", async (User me, IFormFile file, Db db, AppConfig config) =>
        {
            Check.That(file.Length is > 0 and <= MaxBytes, "file", "up to 8 MB");
            using var memory = new MemoryStream();
            await file.CopyToAsync(memory);
            var bytes = memory.ToArray();
            var mime = ImageType(bytes) ?? throw AppError.BadField("file", "jpeg, png or webp image");
            var id = Guid.NewGuid().ToString();
            Directory.CreateDirectory(config.UploadDir);
            await File.WriteAllBytesAsync(PathOf(config, id), bytes);
            await db.Read(sql => sql.Run("INSERT INTO files (id, owner_id, mime) VALUES (@id, @owner, @mime)",
                new { id, owner = me.Id, mime }));
            return Results.Created((string?)null, new { id });
        }).DisableAntiforgery(); // logins travel in a header, not a cookie

        // Identity papers: owner and staff only. Goods and report photos: also the people
        // on the shipment. Goods photos: also approved carriers while it is open.
        app.MapGet("/files/{id:guid}", async (Guid id, User me, Db db, AppConfig config, HttpResponse response) =>
        {
            var file = await db.Read(async sql =>
            {
                var row = await sql.One<Row>("SELECT owner_id, mime FROM files WHERE id = @id", new { id = id.ToString() });
                if (row is null || row.OwnerId == me.Id || me.IsStaff) return row;
                var allowed = await sql.Value<bool>(
                    """
                    SELECT EXISTS (SELECT 1 FROM shipments s
                      LEFT JOIN shipment_photos p ON p.shipment_id = s.id AND p.file_id = @id
                      WHERE (p.file_id IS NOT NULL OR s.pickup_photo = @id) AND (
                        @me IN (s.buyer_id, s.seller_id, s.carrier_id)
                        OR (s.status = 'awaiting_approval' AND s.counterparty_phone = @phone)
                        OR (s.status = 'open' AND p.file_id IS NOT NULL AND EXISTS (
                          SELECT 1 FROM carrier_profiles c WHERE c.user_id = @me AND c.status = 'approved'))))
                      OR EXISTS (SELECT 1 FROM dispute_photos p JOIN disputes d ON d.id = p.dispute_id
                        JOIN shipments s ON s.id = d.shipment_id
                        WHERE p.file_id = @id AND @me IN (s.buyer_id, s.seller_id, s.carrier_id))
                    """, new { id = id.ToString(), me = me.Id, phone = me.Phone });
                return allowed ? row : null;
            });
            if (file is null) throw new AppError("not_found");
            response.Headers.XContentTypeOptions = "nosniff";
            response.Headers.CacheControl = "private, max-age=3600";
            return Results.File(await File.ReadAllBytesAsync(PathOf(config, id.ToString())), file.Mime);
        });
    }
}
