using System.Text.Json;

namespace Torod.Api;

/// <summary>SMS Misr's code messages, sent with a template they approved.</summary>
public sealed class SmsMisrSender : IOtpSender
{
    private const string Sent = "4901";
    private readonly SmsMisrConfig _config;
    private readonly bool _live;
    private readonly HttpClient _http;

    public SmsMisrSender(AppConfig config, HttpMessageHandler? handler = null)
    {
        _config = config.SmsMisr;
        _live = config.Live;
        _http = new HttpClient(handler ?? new SocketsHttpHandler { PooledConnectionLifetime = TimeSpan.FromMinutes(5) })
        {
            BaseAddress = new Uri("https://smsmisr.com/api/"), Timeout = TimeSpan.FromSeconds(15),
        };
    }

    public async Task Send(string phone, string code)
    {
        using var form = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["environment"] = _live ? "1" : "2", ["username"] = _config.Username, ["password"] = _config.Password,
            ["sender"] = _config.Sender, ["mobile"] = phone.TrimStart('+'), ["template"] = _config.Template, ["otp"] = code,
        });
        using var response = await _http.PostAsync("OTP/", form);
        var text = await response.Content.ReadAsStringAsync();
        var result = ResultCode(text);
        // They answer 200 for refusals too: only their own code says it was sent.
        if (result != Sent) throw new HttpRequestException($"SMS Misr refused: http {(int)response.StatusCode}, code {result ?? "none"}");
    }

    private static string? ResultCode(string text)
    {
        try
        {
            using var json = JsonDocument.Parse(text);
            if (json.RootElement.ValueKind != JsonValueKind.Object) return null;
            foreach (var p in json.RootElement.EnumerateObject())
                if (p.Name.Equals("code", StringComparison.OrdinalIgnoreCase)) return p.Value.ToString();
        }
        catch (JsonException)
        {
        }
        return null;
    }
}
