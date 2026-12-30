namespace Heron.Core;

/// <summary>One limit of one account, ready to show. Id is "account/key", as in the core.</summary>
internal sealed record AiLine(
    string Id, Account Account, Metric Metric, string Name, string Short, double Left, string Value, string? OutIn, string? Resets, Level Level, string? Initials)
{
    /// <summary>The share that Value says: what is left, or what is used.</summary>
    public double Shown { get; init; }
    /// <summary>Where an even use would be by now, as a share of the same bar.</summary>
    public double? Pace { get; init; }
    /// <summary>Why the limit needs a look, as the core says it; null when it needs none.</summary>
    public string? Reason { get; init; }
    /// <summary>It is used up in this time, at the pace of now.</summary>
    public string? RunsOutIn { get; init; }
    /// <summary>The core calls it critical.</summary>
    public bool Critical { get; init; }
}

// What the surfaces show of the AI accounts.
public sealed partial class HeronModel
{
    private const int CardRows = 4, DetailRows = 12;

    private (IReadOnlyList<AiLine> Lines, double At)? _aiLines;

    private (int, int) _levelsOf;
    private Levels? _levels;

    /// <summary>The ranking, the alerts and the Alerts page all use these. The core keeps them in their ranges.</summary>
    public Levels AiLevels
    {
        get
        {
            var wanted = (_settings.AiLowAt, _settings.AiCriticalAt);
            if (_levels is null || wanted != _levelsOf)
                (_levels, _levelsOf) = (HeronCoreLibrary.Call<Levels>("ai.thresholds", new { warning = wanted.AiLowAt, critical = wanted.AiCriticalAt })!, wanted);
            return _levels;
        }
    }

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
            var v = l.Metric.Value;
            var shown = _settings.AiShowUsed ? 1 - left : left;
            var elapsed = _settings.AiPaceMarks
                ? HeronCoreLibrary.Call<PaceNow>("ai.pace", new { used = v.Used, limit = v.Limit, resetsAt = v.ResetsAt, period = v.Period, now })?.Share : null;
            return new AiLine(id, l.Account, l.Metric, $"{who} {l.Metric.Title}", $"{who} {brief}", left, $"{Text.Percent(shown * 100)} {Word}",
                burning ? entry.Note : null, ResetTime(v.ResetsAt, now, style),
                burning || entry.Severity == "critical" ? Level.Warning : entry.Severity == "warning" ? Level.Caution : Level.Normal, initials)
            {
                Critical = entry.Severity == "critical", Shown = shown, Pace = elapsed is { } share ? _settings.AiShowUsed ? share : 1 - share : null, Reason = entry.Reason?.Type,
                RunsOutIn = entry.Reason?.Runway is { } runway && double.IsFinite(runway) ? Text.Duration(now, now + runway, style) : null,
            };
        }).OrderBy(l => rank.GetValueOrDefault(l.Id, int.MaxValue))];
    }

    private sealed record PaceNow(double Share);
    private string Word => _settings.AiShowUsed ? "used" : "left";

    /// <summary>"Thu 17:38", or "2d 3h" when the user wants the time left.</summary>
    private string? ResetTime(double? at, double now, Style style) => _settings.AiTimeLeft ? Text.Countdown(at, now, style) : Text.Clock(at, now, style);

    /// <summary>"Resets Thu 17:38", "Resets in 2d 3h", "Resets soon".</summary>
    private string? Resets(string? time) => time is null ? null : _settings.AiTimeLeft && time != "soon" ? $"Resets in {time}" : $"Resets {time}";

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
        int running = AiLines.Count(l => l.Reason is "low" or "burningFast"), gone = AiLines.Count(l => l.Reason == "usedUp");
        return new(Section.Ai, Title(Section.Ai), null, null, null,
            Join(problem.Problem is { } p ? $"{problem.Account.Provider.Name()}: {Message(problem.Account, p)}" : shown.Count == 0 ? "No account has reported yet." : null,
                more > 0 ? $"{Count(more, "more account")}" : null), LevelOf(Section.Ai))
        {
            Limits = [.. shown.Select(l => new LimitRow(l.Account.Provider, l.Short, l.Shown, l.Value, l.Resets ?? "", l.Level, l.Pace))],
            Pill = Join(running > 0 ? $"{running} running out" : null, gone > 0 ? $"{gone} used up" : null), PillLevel = LevelOf(Section.Ai),
        };
    }

    private Tile? AiTile() => AiLines.FirstOrDefault() is not { } first ? null
        : new(Section.Ai, Title(Section.Ai), first.Value, $"{first.Account.Provider.Name()}{(first.Initials is { } i ? $" {i}" : "")}, {first.Metric.Title.ToLowerInvariant()}",
            first.Level, Flat(first.Shown));

    /// <summary>The limits that need a look, for the Overview page. The last one says how many more there are.</summary>
    private IReadOnlyList<Concern> AiConcerns()
    {
        const int most = 3;
        var all = AiLines.Where(l => l.Reason is not null).ToList();
        List<Concern> shown = [.. all.Take(most).Select(l =>
        {
            // "Claude Weekly runs low": the name of a limit starts with a capital, as on the AI Usage page.
            var title = l.Reason switch
            {
                "usedUp" => "is used up",
                "burningFast" => "runs out before it resets",
                "useItOrLoseIt" => $"resets with {Text.Percent(l.Left * 100)} left",
                _ => l.Critical ? "is nearly used up" : "runs low",
            };
            string?[] parts = [l.Reason is "usedUp" or "useItOrLoseIt" ? null : $"{l.Value}.", l.RunsOutIn is { } time ? $"Runs out in {time} at this pace." : null,
                Resets(l.Resets) is { } resets ? $"{resets}." : null];
            return new Concern(Section.Ai, $"{l.Name} {title}", string.Join(' ', parts.OfType<string>()), l.Reason == "useItOrLoseIt" ? Level.Caution : l.Level);
        })];
        if (all.Count - shown.Count is > 0 and var more)
            shown[^1] = shown[^1] with { Text = $"{shown[^1].Text} {(more == 1 ? "1 more limit needs a look." : $"{more} more limits need a look.")}" };
        return shown;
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
            first is null ? null : Text.Figure(Text.Percent(first.Shown * 100)), first is null ? null : $"{Word} of {first.Short}",
            first is null ? null : AiChart(span, first), rows, [], LevelOf(Section.Ai));
    }

    /// <summary>The history has what is left; the chart says what the text says.</summary>
    private Chart? AiChart(TimeSpan span, AiLine line) => ShareChart(span, line.Short, Graph.Ai(line)) is not { } chart ? null : !_settings.AiShowUsed ? chart
        : chart with { Series = [.. chart.Series.Select(s => s with { Points = [.. s.Points.Select(p => p with { Value = 1 - p.Value })] })] };

    // MARK: AI usage page

    public AiPage Ai => new([.. _ai.Accounts.Select(AccountCard)], Strips());

    private AiAccount AccountCard(Account a)
    {
        var reading = _ai.Readings.GetValueOrDefault(a.Id);
        var limits = (reading?.Metrics ?? [])
            // The strip shows these with their dates.
            .Where(m => m.Key != "resets" || reading!.Grants.Count == 0)
            .Select(m => AiLines.FirstOrDefault(l => l.Id == $"{a.Id}/{m.Key}") is { } l
                ? new AiLimit(m.Key, m.Title, l.Shown, l.Value, Join(l.OutIn, Resets(l.Resets)), l.Level, l.Pace)
                : new AiLimit(m.Key, m.Title, null, Amount(m.Value), Resets(ResetTime(m.Value.ResetsAt, Now, Style)), Level.Normal));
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
