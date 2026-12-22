using System.Text.Json.Serialization;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.HttpOverrides;
using Torod.Api;

var builder = WebApplication.CreateBuilder(args);
var config = builder.Configuration.GetSection("App").Get<AppConfig>() ?? new AppConfig();
config.Validate(builder.Environment.IsProduction());
var db = await Db.Open(builder.Configuration.GetConnectionString("Db")
    ?? throw new InvalidOperationException("ConnectionStrings:Db is missing"));

if (args is ["make-admin", var number])
{
    var phone = Check.Phone(number);
    await db.Read(sql => sql.Run(
        "INSERT INTO users (phone, role) VALUES (@phone, 'admin') ON DUPLICATE KEY UPDATE role = 'admin'", new { phone }));
    await db.DisposeAsync();
    Console.WriteLine($"{phone} is now an admin");
    return;
}

builder.WebHost.ConfigureKestrel(k => k.Limits.MaxRequestBodySize = 10 * 1024 * 1024);
builder.Services.AddSingleton(config);
builder.Services.AddSingleton(_ => db); // through a factory, so it is closed with the app
if (config.FakeSms) builder.Services.AddSingleton<IOtpSender, DevOtpSender>();
else builder.Services.AddSingleton<IOtpSender>(_ => new SmsMisrSender(config));
if (config.FakePayments) builder.Services.AddSingleton<IPaymentProvider, FakePaymentProvider>();
else builder.Services.AddSingleton<IPaymentProvider>(_ => new PaymobProvider(config));
builder.Services.AddSingleton<Otp>();
builder.Services.AddSingleton<ShipmentService>();
builder.Services.AddSingleton<PaymentService>();
builder.Services.AddSingleton<Cleanup>();
if (config.Workers) builder.Services.AddHostedService<Workers>();

builder.Services.Configure<RouteHandlerOptions>(o => o.ThrowOnBadRequest = true);
builder.Services.ConfigureHttpJsonOptions(o =>
{
    // Missing, null or mistyped fields are refused instead of becoming zeros.
    o.SerializerOptions.RespectRequiredConstructorParameters = true;
    o.SerializerOptions.RespectNullableAnnotations = true;
    o.SerializerOptions.NumberHandling = JsonNumberHandling.Strict;
});
builder.Services.AddRateLimiter(o =>
{
    o.AddPolicy("login", http => RateLimitPartition.GetFixedWindowLimiter(
        http.Connection.RemoteIpAddress?.ToString() ?? "unknown",
        _ => new FixedWindowRateLimiterOptions { PermitLimit = config.LoginsPerIp, Window = TimeSpan.FromMinutes(10) }));
    o.OnRejected = (context, _) => new ValueTask(new AppError("too_many").Write(context.HttpContext));
});
// The phone apps don't need this; browsers do, for the admin site.
builder.Services.AddCors(o => o.AddDefaultPolicy(p => p
    .SetIsOriginAllowed(origin => config.WebOrigins.Contains(origin) || (config.DevMode && new Uri(origin).IsLoopback))
    .WithHeaders("authorization", "content-type").WithMethods("GET", "POST", "PATCH", "DELETE")
    .SetPreflightMaxAge(TimeSpan.FromHours(1))));

var app = builder.Build();
if (config.TrustProxy)
{
    var forwarded = new ForwardedHeadersOptions { ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto };
    forwarded.KnownIPNetworks.Clear();
    forwarded.KnownProxies.Clear();
    app.UseForwardedHeaders(forwarded);
}
app.UseMiddleware<ErrorMiddleware>();
app.UseRouting();
app.UseCors();
app.UseRateLimiter();
app.UseMiddleware<AuthMiddleware>();

Account.Map(app);
Auth.Map(app);
Files.Map(app);
Carriers.Map(app);
ShipmentEndpoints.Map(app);
Pricing.Map(app);
Chat.Map(app);
PaymentEndpoints.Map(app, config);
Admin.Map(app);

await app.RunAsync();

/// <summary>Deadlines and money transfers, in the background.</summary>
internal sealed class Workers(ShipmentService shipments, PaymentService payments, Cleanup cleanup, AppConfig config, ILogger<Workers> log) : BackgroundService
{
    protected override Task ExecuteAsync(CancellationToken stop) => Task.WhenAll(
        Every(TimeSpan.FromSeconds(15), shipments.Sweep, stop),
        Every(TimeSpan.FromSeconds(5), payments.SendTransfers, stop),
        Every(TimeSpan.FromSeconds(10), payments.FindLostPayments, stop),
        Every(TimeSpan.FromDays(1), cleanup.Run, stop),
        // Pretend payments have no one to compare with.
        config.FakePayments ? Task.CompletedTask : Every(TimeSpan.FromHours(1), payments.CheckYesterday, stop));

    private async Task Every(TimeSpan time, Func<Task> job, CancellationToken stop)
    {
        using var timer = new PeriodicTimer(time);
        try
        {
            do
            {
                try
                {
                    await job();
                }
                catch (Exception e)
                {
                    log.LogError(e, "background job failed");
                }
            } while (await timer.WaitForNextTickAsync(stop));
        }
        catch (OperationCanceledException)
        {
            // The server is stopping.
        }
    }
}
