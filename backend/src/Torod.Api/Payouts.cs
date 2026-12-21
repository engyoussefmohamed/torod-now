using System.Numerics;
using System.Text.RegularExpressions;

namespace Torod.Api;

/// <summary>Where a withdrawal goes.</summary>
/// <param name="Holder">The account holder's name; banks refuse a transfer without it.</param>
public sealed partial record PayoutTo(string Method, string Number, string? Holder, string? Bank)
{
    public static readonly string[] Wallets = ["vodafone", "etisalat", "orange", "bank_wallet"];
    public const string BankTransfer = "instant_bank";

    /// <summary>Paymob's smallest instant bank transfer.</summary>
    public const long BankMinimum = 11_200;

    /// <summary>Paymob's codes for instant bank transfers.</summary>
    public static readonly string[] Banks =
    [
        "NBE", "MISR", "CIB", "QNB", "BDC", "BOA", "AAIB", "ADIB", "ADCB", "ABK", "ABE", "ABRK", "AIB", "AIBANK", "ARAB", "AUB",
        "ABC", "BBE", "CAE", "CBE", "CITIBANK", "EALB", "EBE", "EGB", "ENBD", "FAB", "FAIB", "HDB", "HSBC", "IDBD", "MASH", "MCDR",
        "MIDBANK", "NBG", "NBK", "NIB", "NSB", "POST", "SAIB", "SCB", "UB", "DEIBEGCXXXX",
    ];

    public PayoutTo Checked(long amount)
    {
        Check.OneOf(Method, "method", [.. Wallets, BankTransfer]);
        if (Method != BankTransfer)
            return new PayoutTo(Method, Check.Phone(Number, "number"),
                Method == "bank_wallet" ? Check.Text(Holder ?? "", "holder", 5, 100) : null, null);
        Check.That(amount >= BankMinimum, "amount", $"at least {BankMinimum} piastres to a bank");
        Check.That(Banks.Contains(Bank), "bank", "unknown bank");
        var iban = string.Concat(Number.Where(c => !char.IsWhiteSpace(c))).ToUpperInvariant();
        Check.That(IsIban(iban), "number", "Egyptian IBAN");
        return new PayoutTo(Method, iban, Check.Text(Holder ?? "", "holder", 5, 100), Bank);
    }

    /// <summary>The check digits catch a mistyped number before the money goes to a stranger.</summary>
    private static bool IsIban(string iban)
    {
        if (!EgyptianIban().IsMatch(iban)) return false;
        // The first four characters move to the end, with EG written as 1416.
        return BigInteger.Parse(iban[4..] + "1416" + iban[2..4]) % 97 == 1;
    }

    [GeneratedRegex(@"\AEG[0-9]{27}\z")]
    private static partial Regex EgyptianIban();
}
