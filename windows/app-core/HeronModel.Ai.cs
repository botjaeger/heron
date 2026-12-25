namespace Heron.Core;

/// <summary>One limit of one account, ready to show. Id is "account/key", as in the core.</summary>
internal sealed record AiLine(
    string Id, Account Account, Metric Metric, string Name, string Short, double Left, string Value, string? OutIn, string? Resets, Level Level, string? Initials);

// What the surfaces show of the AI accounts.
public sealed partial class HeronModel
{
    private const int CardRows = 4, DetailRows = 12;

    private (IReadOnlyList<AiLine> Lines, double At)? _aiLines;

    /// <summary>In % left: where a limit is low, and where it is critical. The ranking, the alerts and the Alerts page all use these.</summary>
    public sealed record Levels(int Warning, int Critical);
    public static Levels AiLevels { get; } = HeronCoreLibrary.Call<Levels>("ai.thresholds", new { warning = 30, critical = 10 })!;

    private static object CoreAccount(Account a, IEnumerable<string>? pinned = null) =>
        new { id = a.Id, provider = a.Provider.Key(), label = a.Label, pinned = pinned ?? [] };

    private sealed record Reason(string Type, double? Runway);
    private sealed record Entry(string Id, Reason? Reason, string? Note, string Severity);
    private sealed record Board(
        IReadOnlyList<Entry> Pinned, IReadOnlyList<Entry> RunningOut, IReadOnlyList<Entry> UseItOrLoseIt, IReadOnlyList<Entry> UsedUp);

    private IEnumerable<(Account Account, Metric Metric)> Limits => _ai.Accounts.SelectMany(a =>
        (_ai.Readings.GetValueOrDefault(a.Id)?.Metrics ?? []).Where(m => m.IsPercent).Select(m => (a, m)));

    /// <summary>Each limit with a share, the most urgent first. Kept for half a minute: every surface asks for it.</summary>
    private IReadOnlyList<AiLine> AiLines
    {
        get
        {
            var now = Now;
            if (_aiLines is { } known && Math.Abs(now - known.At) < 30) return known.Lines;
            var lines = MakeAiLines(now);
            _aiLines = (lines, now);
            return lines;
        }
    }

    private IReadOnlyList<AiLine> MakeAiLines(double now)
    {
        var limits = Limits.ToList();
        if (limits.Count == 0) return [];
        var style = Style;
        // Every limit is pinned for this question: then the core tells about each one, also a calm one.
        Board Ask(bool pinned) => HeronCoreLibrary.Call<Board>("ai.board", new
        {
            lines = limits.Select(l => new { account = CoreAccount(l.Account, pinned ? [l.Metric.Key] : null), metric = l.Metric }),
            options = new { thresholds = AiLevels }, now, zone = style.Zone,
        })!;
        static IEnumerable<Entry> All(Board b) => [.. b.Pinned, .. b.RunningOut, .. b.UseItOrLoseIt, .. b.UsedUp];
        var entries = All(Ask(true)).ToDictionary(e => e.Id);
        var rank = All(Ask(false)).Select((e, i) => (e.Id, i)).ToDictionary();
        var several = _ai.Accounts.GroupBy(a => a.Provider).Where(g => g.Count() > 1).Select(g => g.Key).ToHashSet();
        return [.. limits.Select(l =>
        {
            var id = $"{l.Account.Id}/{l.Metric.Key}";
            var entry = entries[id];
            var left = Math.Max(0, 1 - l.Metric.Value.Used!.Value / l.Metric.Value.Limit!.Value);
            var burning = entry.Reason is { Type: "burningFast" } or { Runway: not null };
            var initials = several.Contains(l.Account.Provider) ? Initials(l.Account.Label) : null;
            var who = l.Account.Provider.Name() + (initials is null ? "" : $" {initials}");
            var brief = l.Metric.Key switch { "session" => "5 h", "weekly" => "week", _ => l.Metric.Title };
            return new AiLine(id, l.Account, l.Metric, $"{who} {l.Metric.Title}", $"{who} {brief}", left, $"{Text.Percent(left * 100)} left",
                burning ? entry.Note : null, Text.Clock(l.Metric.Value.ResetsAt, now, style),
                burning || entry.Severity == "critical" ? Level.Warning : entry.Severity == "warning" ? Level.Caution : Level.Normal, initials);
        }).OrderBy(l => rank.GetValueOrDefault(l.Id, int.MaxValue))];
    }

    /// <summary>For accounts of one provider: "Personal" is P, "Work 2" is W2, "jane@example.com" is JE.</summary>
    private static string Initials(string label)
    {
        var words = label.Split([' ', '@', '.'], StringSplitOptions.RemoveEmptyEntries);
        if (words.Length < 2) return label[..Math.Min(1, label.Length)].ToUpperInvariant();
        return string.Concat(new[] { words[0], words[^1].All(char.IsAsciiDigit) ? words[^1] : words[1] }
            .Select(w => char.IsAsciiDigit(w[0]) ? w : w[..1].ToUpperInvariant()));
    }

    private static string Message(Account a, Problem p) => p.Kind switch
    {
        ProblemKind.SignInExpired when a.Borrowed => $"Sign-in expired. Open {a.Provider.Tool()} to renew it.",
        ProblemKind.SignInExpired => "Sign-in expired",
        ProblemKind.NoSubscription => "No OpenCode Go subscription on this account.",
        ProblemKind.RateLimited => "Asked to wait; trying again later",
        ProblemKind.Http => $"The server answered {p.Status}",
        ProblemKind.Offline => "Not reachable",
        _ => "An answer Heron does not understand",
    };

    // MARK: Overview card and details

    /// <summary>The urgent limits, then the first limit of each account that has none there.</summary>
    private Card? AiCard()
    {
        if (_ai.Accounts.Count == 0) return null;
        List<AiLine> shown = [];
        foreach (var line in AiLines)
        {
            if (shown.Count < CardRows && (line.Level > Level.Normal || shown.All(s => s.Account.Id != line.Account.Id))) shown.Add(line);
        }
        var problem = _ai.Accounts.Select(a => (Account: a, _ai.Readings.GetValueOrDefault(a.Id)?.Problem)).FirstOrDefault(p => p.Problem is not null);
        var more = AiLines.Select(l => l.Account.Id).Distinct().Count() - shown.Select(l => l.Account.Id).Distinct().Count();
        return new(Section.Ai, Title(Section.Ai), null, null, null,
            problem.Problem is { } p ? $"{problem.Account.Provider.Name()}: {Message(problem.Account, p)}" : shown.Count == 0 ? "No account has reported yet." : null,
            more > 0 ? $"{Count(more, "more account")}" : null,
            [.. shown.Select(l => new LimitRow(l.Short, l.Left, l.Value, l.Resets ?? "", l.Level))], LevelOf(Section.Ai));
    }

    private static string Count(int n, string what) => $"{n} {what}{(n == 1 ? "" : "s")}";

    private Detail? AiDetail(TimeSpan span)
    {
        if (_ai.Accounts.Count == 0) return null;
        var first = AiLines.FirstOrDefault();
        // In the order of the accounts; with very many, the most urgent ones.
        var shown = AiLines.Take(DetailRows).ToList();
        if (AiLines.Count <= DetailRows) shown = [.. Limits.Select(l => AiLines.First(s => s.Id == $"{l.Account.Id}/{l.Metric.Key}"))];
        List<Row> rows = [.. shown.Select(l => new Row(l.Name, Join(l.Value, l.Resets)!, l.Level))];
        if (AiLines.Count > shown.Count) rows.Add(new("More in Heron", Count(AiLines.Count - shown.Count, "limit")));
        foreach (var account in _ai.Accounts)
        {
            if (_ai.Readings.GetValueOrDefault(account.Id)?.Problem is { } p && rows.Count < 2 * DetailRows) rows.Add(new(account.Label, Message(account, p), Level.Caution));
        }
        // The date of a limit is in its row, so only the free resets are here.
        rows.AddRange(Strips().SelectMany(s => s.Dates.Where(d => d.Key.Contains("free", StringComparison.OrdinalIgnoreCase))).Take(DetailRows));
        return new(Section.Ai, Title(Section.Ai), Count(_ai.Accounts.Count, "account"),
            first is null ? null : Text.Figure(Text.Percent(first.Left * 100)), first is null ? null : $"left of {first.Short}",
            first is null ? null : ShareChart(span, first.Short, Graph.Ai(first)), rows, [], LevelOf(Section.Ai));
    }

    // MARK: AI usage page

    public AiPage Ai => new([.. _ai.Accounts.Select(AccountCard)], Strips());

    private AiAccount AccountCard(Account a)
    {
        var reading = _ai.Readings.GetValueOrDefault(a.Id);
        var limits = (reading?.Metrics ?? [])
            // The strip shows these with their dates.
            .Where(m => m.Key != "resets" || reading!.Grants.Count == 0)
            .Select(m => AiLines.FirstOrDefault(l => l.Id == $"{a.Id}/{m.Key}") is { } l
                ? new AiLimit(m.Key, m.Title, l.Left, l.Value, l.OutIn ?? (l.Resets is null ? null : $"Resets {l.Resets}"), l.Level)
                : new AiLimit(m.Key, m.Title, null, Amount(m.Value), Text.Clock(m.Value.ResetsAt, Now, Style) is { } at ? $"Resets {at}" : null, Level.Normal));
        var problem = reading?.Problem;
        return new(a.Id, a.Provider, a.Provider.Name(), a.Label, reading?.Plan, [.. limits], problem is null ? null : Message(a, problem),
            problem?.Kind == ProblemKind.SignInExpired, a.Borrowed, _ai.IsRefreshing(a.Id), Updated(reading));
    }

    private string? Updated(Reading? reading) => reading is not { FetchedAt: > 0 } ? null
        : Now - reading.FetchedAt < 60 ? "Updated just now" : $"Updated {Text.Duration(reading.FetchedAt, Now, Style)} ago";

    /// <summary>A value with no bar: "$12.40 of $50", "3 available", "1.2M tokens".</summary>
    private static string Amount(MetricValue v)
    {
        static string Plain(double value, string format) => value.ToString(format, System.Globalization.CultureInfo.InvariantCulture);
        static string Money(double value) => "$" + Plain(value, Math.Round(value * 100) % 100 == 0 ? "0" : "0.00");
        static string In(double value, string? unit) => unit == "usd" ? Money(value) : $"{Plain(Math.Round(value), "0")} credits";
        return v.Type switch
        {
            "limit" when v.Unit == "usd" => $"{Money(v.Used!.Value)} of {Money(v.Limit!.Value)}",
            "limit" => $"{In(Math.Max(0, v.Limit!.Value - v.Used!.Value), v.Unit)} left",
            "amount" => $"{In(v.Amount!.Value, v.Unit)} {v.Label}",
            "resets" => v.Count == 0 ? "None available" : $"{v.Count} available",
            _ => v.Tokens switch
            {
                null or < 1000 => $"{v.Tokens ?? 0}",
                < 1_000_000 => Plain(v.Tokens.Value / 1e3, "0.#") + "K",
                < 1_000_000_000 => Plain(v.Tokens.Value / 1e6, "0.#") + "M",
                _ => Plain(v.Tokens.Value / 1e9, "0.#") + "B",
            } + " tokens",
        };
    }

    // MARK: Limit resets

    private sealed record Plan(
        IReadOnlyList<double> Later, IReadOnlyList<Lane> Lanes, IReadOnlyList<ResetKind> Kinds, Advice? Advice, int Count, IReadOnlyList<Beyond> Beyond);
    private sealed record Lane(string Key, string Title, IReadOnlyList<double> Refills, double? Period, Out? Out);
    private sealed record Out(double LowerBound, double UpperBound);
    private sealed record ResetKind(string Kind, int Count, IReadOnlyList<double?> Expiries, Grant? Usable);
    private sealed record Advice(string Text);
    private sealed record Beyond(string Kind, int Count, double? Date);
    private sealed record KindWords(string Kind, string FreeTitle, string FreeName, string Summary);

    private static readonly Lazy<Dictionary<string, KindWords>> Words =
        new(() => HeronCoreLibrary.Call<List<KindWords>>("ai.resetKinds", new { })!.ToDictionary(w => w.Kind));

    private IReadOnlyList<ResetStrip> Strips()
    {
        var (now, style) = (Now, Style);
        return [.. _ai.Accounts.Where(a => _ai.Readings.GetValueOrDefault(a.Id)?.Grants.Count > 0).Select(a => Strip(a, now, style)).OfType<ResetStrip>()];
    }

    private ResetStrip? Strip(Account a, double now, Style style)
    {
        const double span = 30 * 86400.0, day = 86400;
        var reading = _ai.Readings[a.Id];
        var plan = HeronCoreLibrary.Call<Plan>("ai.resetPlan", new
        {
            account = CoreAccount(a), reading = new { reading.Metrics, reading.Grants }, soon = Text.ResetSoon, now,
            zone = style.Zone, clock = style.Clock, dates = style.Dates,
        })!;
        if (plan.Count == 0) return null;
        double At(double date) => Math.Clamp((date - now) / span, 0, 1);
        string Many(string kind, int count) => count == 1 ? Words.Value[kind].FreeTitle : $"{count} {Words.Value[kind].FreeName}s";
        string Expire(int count) => count == 1 ? "expires" : "expire";

        List<ResetMark> free = [.. plan.Kinds.SelectMany(k => k.Expiries.OfType<double>().Where(d => d <= now + span).GroupBy(d => d)
            .Select(g => (Date: g.Key, Text: $"{Many(k.Kind, g.Count())} {Expire(g.Count())} {Text.When(g.Key, now, style)}")))
            .OrderBy(m => m.Date).Select(m => new ResetMark(At(m.Date), false, m.Text))];
        // One hollow mark at the end stands for the resets that expire later or have no date.
        if (plan.Beyond.Count > 0)
            free.Add(new(1, true, string.Join("\n", plan.Beyond.Select(b => b.Date is { } date
                ? $"{Many(b.Kind, b.Count)} {Expire(b.Count)} {Text.Clock(date, now, style)}" : $"{Many(b.Kind, b.Count)}, no end date"))));

        var lanes = plan.Lanes.Select(l =>
        {
            // A limit that refills each few hours has one mark: more are too close to draw.
            var often = l.Period < day;
            var every = often ? $", then every {Text.Duration(now, now + l.Period!.Value, style)}" : "";
            return new ResetLane(l.Title, [.. l.Refills.Take(often ? 1 : int.MaxValue)
                .Select(d => new ResetMark(At(d), false, $"{l.Title} resets {Text.When(d, now, style)}{every}"))],
                l.Out is { } o ? (At(o.LowerBound), At(o.UpperBound)) : null);
        });

        List<Row> dates = [];
        if (plan.Lanes.FirstOrDefault(l => l.Key == "weekly") is { Refills: [var back, ..] } weekly) dates.Add(new($"{weekly.Title} resets", Text.When(back, now, style)));
        foreach (var k in plan.Kinds)
        {
            var title = Many(k.Kind, k.Count);
            if (k.Expiries[0] is not { } first) { dates.Add(new(title, "no end date")); continue; }
            var same = k.Expiries.Distinct().Count() == 1;
            dates.Add(new($"{title} {(same ? Expire(k.Count) : "· first expires")}", Text.When(first, now, style),
                Text.IsResetExpiringSoon(first, now) ? Level.Caution : Level.Normal));
        }

        return new(a.Id, $"{a.Provider.Name()} · {a.Label}", plan.Count, free, plan.Beyond.Count > 0, [.. lanes], dates, plan.Advice?.Text,
            [.. plan.Kinds.Select(k => new ResetUse(k.Usable?.Id ?? "", Words.Value[k.Kind].FreeTitle, k.Count,
                k.Expiries[0] is { } end ? $"expires {Text.When(end, now, style)}" : null, k.Usable is not null, k.Usable?.Detail ?? Words.Value[k.Kind].Summary))]);
    }
}
