namespace Torod.Api;

public sealed class AppConfig
{
    /// <summary>Signs delivery codes and login codes. Changing it voids the codes in use.</summary>
    public string Secret { get; init; } = "";

    /// <summary>Login codes are returned by the API and payments are simulated.</summary>
    public bool DevMode { get; init; }

    public string UploadDir { get; init; } = "uploads";

    /// <summary>Addresses of the admin site, e.g. https://admin.example.com</summary>
    public string[] WebOrigins { get; init; } = [];

    /// <summary>On only behind our own proxy: otherwise callers could fake their address.</summary>
    public bool TrustProxy { get; init; }

    /// <summary>Login requests allowed from one address every 10 minutes.</summary>
    public int LoginsPerIp { get; init; } = 30;

    /// <summary>Runs the deadline and transfer jobs in this process.</summary>
    public bool Workers { get; init; } = true;

    public void Validate(bool production)
    {
        if (DevMode && production) throw new InvalidOperationException("App:DevMode must be off in production");
        if (Secret.Length < 32) throw new InvalidOperationException("App:Secret must be at least 32 characters");
        if (!DevMode && Secret.StartsWith("development-only"))
            throw new InvalidOperationException("App:Secret is still the development one");
        if (!DevMode)
            throw new InvalidOperationException("No SMS or payment company is connected yet, so only App:DevMode can run");
    }
}
