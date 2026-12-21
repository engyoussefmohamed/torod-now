using System.Text.RegularExpressions;

namespace Torod.Api;

/// <summary>Checks on what callers send. Each failure names the field.</summary>
public static partial class Check
{
    public const long MaxAmount = 10_000_000_000;

    public static void That(bool ok, string field, string problem)
    {
        if (!ok) throw AppError.BadField(field, problem);
    }

    public static string Text(string? value, string field, int min, int max)
    {
        var text = (value ?? "").Trim();
        That(text.Length >= min && text.Length <= max, field, $"{min} to {max} characters");
        return text;
    }

    public static string OneOf(string value, string field, params string[] allowed)
    {
        That(allowed.Contains(value), field, "one of: " + string.Join(", ", allowed));
        return value;
    }

    public static long Amount(long value, string field, long min = 0)
    {
        That(value >= min && value <= MaxAmount, field, $"piastres, {min} to {MaxAmount}");
        return value;
    }

    public static void Point(double lat, double lng)
    {
        That(lat is >= -90 and <= 90, "lat", "-90 to 90");
        That(lng is >= -180 and <= 180, "lng", "-180 to 180");
    }

    public static string Code(string value)
    {
        That(SixDigits().IsMatch(value), "code", "six digits");
        return value;
    }

    /// <summary>An Egyptian mobile number, in any usual spelling, as +201xxxxxxxxx.</summary>
    public static string Phone(string value, string field = "phone")
    {
        var digits = string.Concat(value.Where(c => c is not (' ' or '-'))
            .Select(c => c is >= '٠' and <= '٩' ? (char)(c - '٠' + '0') : c));
        var match = Mobile().Match(digits);
        That(match.Success, field, "Egyptian mobile number");
        return "+20" + match.Groups[1].Value;
    }

    [GeneratedRegex(@"\A(?:\+?20|0)?(1[0125][0-9]{8})\z")]
    private static partial Regex Mobile();

    [GeneratedRegex(@"\A[0-9]{6}\z")]
    private static partial Regex SixDigits();
}
