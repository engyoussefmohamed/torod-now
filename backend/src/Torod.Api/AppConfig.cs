namespace Torod.Api;

public sealed class AppConfig
{
    /// <summary>Signs delivery codes and login codes. Changing it voids the codes in use.</summary>
    public string Secret { get; init; } = "";

    /// <summary>Allows the pretend services: login codes on screen, payments without money.</summary>
    public bool DevMode { get; init; }

    /// <summary>Real money and real messages. Off means the companies' test environments.</summary>
    public bool Live { get; init; }

    /// <summary>"fake" or "smsmisr".</summary>
    public string Sms { get; init; } = "fake";

    /// <summary>"fake" or "paymob".</summary>
    public string Payments { get; init; } = "fake";

    /// <summary>Where the internet reaches this server, e.g. https://api.example.com</summary>
    public string PublicUrl { get; init; } = "";

    /// <summary>When not empty, only these numbers can log in. For the first days with real money.</summary>
    public string[] AllowedPhones { get; init; } = [];

    /// <summary>The support team's WhatsApp number. The app hides the button while it is empty.</summary>
    public string SupportPhone { get; init; } = "";

    public string UploadDir { get; init; } = "uploads";

    /// <summary>Addresses of the admin site, e.g. https://admin.example.com</summary>
    public string[] WebOrigins { get; init; } = [];

    /// <summary>On only behind our own proxy: otherwise callers could fake their address.</summary>
    public bool TrustProxy { get; init; }

    /// <summary>Login requests allowed from one address every 10 minutes.</summary>
    public int LoginsPerIp { get; init; } = 30;

    /// <summary>Runs the deadline and transfer jobs in this process.</summary>
    public bool Workers { get; init; } = true;

    public PaymobConfig Paymob { get; init; } = new();
    public SmsMisrConfig SmsMisr { get; init; } = new();

    public bool FakeSms => Sms == "fake";
    public bool FakePayments => Payments == "fake";

    public void Validate(bool production)
    {
        static void Must(bool ok, string problem)
        {
            if (!ok) throw new InvalidOperationException(problem);
        }

        Must(Sms is "fake" or "smsmisr", "App:Sms must be fake or smsmisr");
        Must(Payments is "fake" or "paymob", "App:Payments must be fake or paymob");
        Must(!(DevMode && production), "App:DevMode must be off in production");
        Must(!(DevMode && Live), "App:Live can't be used with App:DevMode");
        Must(DevMode || (!FakeSms && !FakePayments), "Without App:DevMode, App:Sms and App:Payments must be real companies");
        Must(Secret.Length >= 32, "App:Secret must be at least 32 characters");
        Must(DevMode || !Secret.StartsWith("development-only"), "App:Secret is still the development one");
        Must(PublicUrl == "" || Uri.IsWellFormedUriString(PublicUrl, UriKind.Absolute), "App:PublicUrl must be a full address");
        Must(!Live || PublicUrl.StartsWith("https://"), "App:PublicUrl must be https when App:Live is on");
        foreach (var phone in AllowedPhones) Check.Phone(phone);
        if (SupportPhone != "") Check.Phone(SupportPhone);

        if (!FakeSms) Filled("SmsMisr", SmsMisr);
        if (FakePayments) return;
        Filled("Paymob", Paymob);
        Must(Paymob.Integrations.Length > 0, "App:Paymob:Integrations needs the card and wallet integration ids");
        // The wrong kind of key would move real money in a test, or pretend money for real people.
        Must(Paymob.SecretKey.Contains("_test_") != Live, Live
            ? "App:Live is on but App:Paymob:SecretKey is a test key"
            : "App:Live is off but App:Paymob:SecretKey is a live key");
        Must(Paymob.PayoutsUrl.StartsWith("https://"), "App:Paymob:PayoutsUrl must be https");
    }

    private static void Filled(string section, object values)
    {
        foreach (var p in values.GetType().GetProperties().Where(p => p.PropertyType == typeof(string)))
            if (string.IsNullOrWhiteSpace((string?)p.GetValue(values)))
                throw new InvalidOperationException($"App:{section}:{p.Name} is missing");
    }
}

/// <summary>From the Paymob dashboard, and from the Payouts account, which is a separate one.</summary>
public sealed class PaymobConfig
{
    public string SecretKey { get; init; } = "";
    public string PublicKey { get; init; } = "";
    public string ApiKey { get; init; } = "";
    public string HmacSecret { get; init; } = "";

    /// <summary>Cards and mobile wallets only: Paymob can't refund a kiosk payment.</summary>
    public long[] Integrations { get; init; } = [];

    /// <summary>Paymob insists on an email for every payer, and we don't ask people for theirs.</summary>
    public string BillingEmail { get; init; } = "";

    public string PayoutsUrl { get; init; } = "";
    public string PayoutsClientId { get; init; } = "";
    public string PayoutsClientSecret { get; init; } = "";
    public string PayoutsUsername { get; init; } = "";
    public string PayoutsPassword { get; init; } = "";
}

public sealed class SmsMisrConfig
{
    public string Username { get; init; } = "";
    public string Password { get; init; } = "";

    /// <summary>The approved sender's token, not its name.</summary>
    public string Sender { get; init; } = "";

    /// <summary>The approved message template's token.</summary>
    public string Template { get; init; } = "";
}
