using System.Security.Cryptography;

namespace Torod.Api;

/// <summary>Sends a code to a phone. Throws when it couldn't be sent.</summary>
public interface IOtpSender
{
    Task Send(string phone, string code);
}

/// <summary>Sends nothing: in DevMode the code is in the API reply.</summary>
public sealed class DevOtpSender : IOtpSender
{
    public Task Send(string phone, string code) => Task.CompletedTask;
}

/// <summary>Six-digit codes sent to a phone, for logging in and for taking money out.</summary>
public sealed class Otp(Db db, AppConfig config, IOtpSender sender, ILogger<Otp> log)
{
    public const string Login = "login", Withdraw = "withdraw";
    private const int PerDay = 15;
    private sealed record Row(string CodeHash, int Attempts);

    /// <summary>One waiting code per phone and use, so asking for one doesn't void the other.</summary>
    public static string Key(string phone, string use) => use == Login ? phone : "w" + phone;

    private string Hash(string phone, string use, string code) => Auth.Hmac(config.Secret, $"{use}:{phone}:{code}");

    /// <summary>Returns the code itself only when messages are pretend.</summary>
    public async Task<string?> Send(string phone, string use)
    {
        var code = RandomNumberGenerator.GetInt32(1_000_000).ToString("D6");
        var key = Key(phone, use);
        await db.Tx(async sql =>
        {
            var fresh = await sql.Value<bool>(
                "SELECT created_at > NOW(3) - INTERVAL 1 MINUTE FROM otps WHERE phone = @key FOR UPDATE", new { key });
            if (fresh) throw new AppError("too_soon");
            // Each message costs money, so one number can't be used to burn the balance.
            await sql.Run(
                """
                INSERT INTO otp_sends (phone, day, sent) VALUES (@phone, CURRENT_DATE, 1)
                ON DUPLICATE KEY UPDATE sent = sent + 1
                """, new { phone });
            if (await sql.Value<int>("SELECT sent FROM otp_sends WHERE phone = @phone AND day = CURRENT_DATE", new { phone }) > PerDay)
                throw new AppError("too_many");
            await sql.Run(
                """
                REPLACE INTO otps (phone, code_hash, attempts, created_at, expires_at)
                VALUES (@key, @hash, 0, NOW(3), NOW(3) + INTERVAL 5 MINUTE)
                """, new { key, hash = Hash(phone, use, code) });
        });
        try
        {
            await sender.Send(phone, code);
        }
        catch (Exception e)
        {
            log.LogError(e, "could not send a code");
            // Nothing arrived, so asking again straight away is fine.
            await db.Read(sql => sql.Run("DELETE FROM otps WHERE phone = @key AND code_hash = @hash",
                new { key, hash = Hash(phone, use, code) }));
            throw new AppError("sms_failed");
        }
        return config.DevMode && config.FakeSms ? code : null;
    }

    /// <summary>Uses the code up. Returns the refusal, to be thrown after the commit so a wrong try is counted.</summary>
    public async Task<string?> Use(Sql sql, string phone, string use, string code)
    {
        var key = Key(phone, use);
        var otp = await sql.One<Row>(
            "SELECT code_hash, attempts FROM otps WHERE phone = @key AND expires_at > NOW(3) FOR UPDATE", new { key });
        if (otp is null) return "wrong_code";
        if (otp.Attempts >= 5) return "code_locked";
        if (!Auth.Same(otp.CodeHash, Hash(phone, use, Check.Code(code))))
        {
            await sql.Run("UPDATE otps SET attempts = attempts + 1 WHERE phone = @key", new { key });
            return "wrong_code";
        }
        await sql.Run("DELETE FROM otps WHERE phone = @key", new { key });
        return null;
    }
}
