using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authorization;

namespace Torod.Api;

/// <summary>Whoever is calling. Endpoints get it by asking for a parameter of this type.</summary>
public sealed record User(long Id, string Phone, string Name, string Role)
{
    public bool IsStaff => Role != "user";

    public static ValueTask<User?> BindAsync(HttpContext http) => ValueTask.FromResult(http.Items["user"] as User);
}

/// <summary>Who may call an endpoint. "staff" lets admins in too.</summary>
public sealed record Needs(string Role);

/// <summary>Sends login codes. Replace with a real SMS company before launch.</summary>
public interface IOtpSender
{
    Task Send(string phone, string code);
}

/// <summary>Sends nothing: in DevMode the code is in the API reply.</summary>
public sealed class DevOtpSender : IOtpSender
{
    public Task Send(string phone, string code) => Task.CompletedTask;
}

/// <summary>Every endpoint needs a login unless it is marked AllowAnonymous.</summary>
public sealed class AuthMiddleware(RequestDelegate next, Db db)
{
    private sealed record Row(long Id, string Phone, string Name, string Role, bool Blocked);

    public async Task Invoke(HttpContext http)
    {
        var endpoint = http.GetEndpoint();
        if (endpoint is not null && endpoint.Metadata.GetMetadata<IAllowAnonymous>() is null)
        {
            var token = Auth.Token(http.Request);
            var row = token is null ? null : await db.Read(sql => sql.One<Row>(
                """
                SELECT u.id, u.phone, u.name, u.role, u.blocked FROM sessions s JOIN users u ON u.id = s.user_id
                WHERE s.token_hash = @hash AND s.expires_at > NOW(3)
                """, new { hash = Auth.Sha256(token) }));
            if (row is null) throw new AppError("login_required");
            if (row.Blocked) throw new AppError("blocked");
            foreach (var need in endpoint.Metadata.GetOrderedMetadata<Needs>())
                if (row.Role != "admin" && row.Role != need.Role) throw new AppError("forbidden");
            http.Items["user"] = new User(row.Id, row.Phone, row.Name, row.Role);
        }
        await next(http);
    }
}

public static class Auth
{
    public sealed record Start(string Phone);
    public sealed record Verify(string Phone, string Code);
    public sealed record Profile(string Name);
    private sealed record Otp(string CodeHash, int Attempts);

    public static string Sha256(string text) => Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(text)));

    public static string? Token(HttpRequest request)
    {
        var header = request.Headers.Authorization.ToString();
        return header.StartsWith("Bearer ") ? header["Bearer ".Length..] : null;
    }

    public static bool Same(string a, string b) =>
        CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(a), Encoding.UTF8.GetBytes(b));

    public static string Hmac(string secret, string text) =>
        Convert.ToHexStringLower(HMACSHA256.HashData(Encoding.UTF8.GetBytes(secret), Encoding.UTF8.GetBytes(text)));

    public static void Map(IEndpointRouteBuilder app)
    {
        app.MapPost("/auth/start", async (Start body, Db db, AppConfig config, IOtpSender sender) =>
        {
            var phone = Check.Phone(body.Phone);
            var code = RandomNumberGenerator.GetInt32(1_000_000).ToString("D6");
            await db.Tx(async sql =>
            {
                var fresh = await sql.Value<bool>(
                    "SELECT created_at > NOW(3) - INTERVAL 1 MINUTE FROM otps WHERE phone = @phone FOR UPDATE", new { phone });
                if (fresh) throw new AppError("too_soon");
                await sql.Run(
                    """
                    REPLACE INTO otps (phone, code_hash, attempts, created_at, expires_at)
                    VALUES (@phone, @hash, 0, NOW(3), NOW(3) + INTERVAL 5 MINUTE)
                    """, new { phone, hash = Hmac(config.Secret, $"login:{phone}:{code}") });
            });
            await sender.Send(phone, code);
            return config.DevMode ? Results.Ok(new { sent = true, devCode = code }) : Results.Ok(new { sent = true });
        }).AllowAnonymous().RequireRateLimiting("login");

        app.MapPost("/auth/verify", async (Verify body, Db db, AppConfig config) =>
        {
            var phone = Check.Phone(body.Phone);
            var hash = Hmac(config.Secret, $"login:{phone}:{Check.Code(body.Code)}");
            var token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(32));
            // A wrong try must be saved, so failure is returned and thrown after the commit.
            var failure = await db.Tx<string?>(async sql =>
            {
                var otp = await sql.One<Otp>(
                    "SELECT code_hash, attempts FROM otps WHERE phone = @phone AND expires_at > NOW(3) FOR UPDATE", new { phone });
                if (otp is null) return "wrong_code";
                if (otp.Attempts >= 5) return "code_locked";
                if (!Same(otp.CodeHash, hash))
                {
                    await sql.Run("UPDATE otps SET attempts = attempts + 1 WHERE phone = @phone", new { phone });
                    return "wrong_code";
                }
                await sql.Run("DELETE FROM otps WHERE phone = @phone", new { phone });
                await sql.Run("INSERT INTO users (phone) VALUES (@phone) ON DUPLICATE KEY UPDATE phone = phone", new { phone });
                await sql.Run(
                    """
                    INSERT INTO sessions (token_hash, user_id, expires_at)
                    SELECT @tokenHash, id, NOW(3) + INTERVAL 60 DAY FROM users WHERE phone = @phone
                    """, new { tokenHash = Sha256(token), phone });
                return null;
            });
            return failure is null ? Results.Ok(new { token }) : throw new AppError(failure);
        }).AllowAnonymous().RequireRateLimiting("login");

        app.MapPost("/auth/logout", async (HttpRequest request, Db db) =>
        {
            await db.Read(sql => sql.Run("DELETE FROM sessions WHERE token_hash = @hash", new { hash = Sha256(Token(request)!) }));
            return Results.NoContent();
        });

        app.MapGet("/me", (User me) => new { me.Id, me.Phone, me.Name, me.Role });

        app.MapPatch("/me", async (User me, Profile body, Db db) =>
        {
            var name = Check.Text(body.Name, "name", 2, 80);
            await db.Read(sql => sql.Run("UPDATE users SET name = @name WHERE id = @Id", new { name, me.Id }));
            return new { me.Id, me.Phone, Name = name, me.Role };
        });

        app.MapGet("/notifications", (User me, Db db) => db.Read(sql => sql.Rows(
            """
            SELECT id, shipment_id AS shipmentId, text, created_at AS at FROM notifications
            WHERE user_id = @Id ORDER BY id DESC LIMIT 50
            """, new { me.Id })));
    }
}
