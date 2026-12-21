namespace Torod.Api;

/// <summary>Removes what is no longer needed: abandoned photos, replaced identity papers, and old logins.</summary>
public sealed class Cleanup(Db db, AppConfig config, ILogger<Cleanup> log)
{
    /// <summary>True for a file (table alias f) that nothing refers to.</summary>
    public const string Unused =
        """
        NOT EXISTS (SELECT 1 FROM shipment_photos WHERE file_id = f.id)
        AND NOT EXISTS (SELECT 1 FROM dispute_photos WHERE file_id = f.id)
        AND NOT EXISTS (SELECT 1 FROM shipments WHERE pickup_photo = f.id)
        AND NOT EXISTS (SELECT 1 FROM vehicles WHERE licence_file = f.id)
        AND NOT EXISTS (SELECT 1 FROM carrier_profiles WHERE f.id IN (id_front_file, id_back_file, selfie_file))
        """;

    public async Task Run()
    {
        // A day is plenty to finish the form a photo was taken for.
        var old = await db.Read(sql => sql.All<string>(
            $"SELECT f.id FROM files f WHERE f.created_at < NOW(3) - INTERVAL 1 DAY AND {Unused} LIMIT 1000"));
        foreach (var id in old)
        {
            var gone = await db.Tx(async sql =>
            {
                // Files.MustOwn holds this row while a form is being saved, so look again once it is ours.
                await sql.Value<string>("SELECT id FROM files WHERE id = @id FOR UPDATE", new { id });
                return await sql.Run($"DELETE f FROM files f WHERE f.id = @id AND {Unused}", new { id }) == 1;
            });
            if (gone) DeleteFromDisk(id);
        }
        await db.Read(sql => sql.Run(
            """
            DELETE FROM sessions WHERE expires_at < NOW(3);
            DELETE FROM otps WHERE expires_at < NOW(3) - INTERVAL 1 DAY;
            DELETE FROM otp_sends WHERE day < CURRENT_DATE - INTERVAL 1 DAY;
            """));
    }

    public void DeleteFromDisk(string id)
    {
        try
        {
            File.Delete(Files.PathOf(config, id));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            log.LogError(e, "could not delete file {Id}", id);
        }
    }
}
