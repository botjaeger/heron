using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Heron.Core;

/// <summary>
/// The AI accounts: reads them every 5 minutes (each hour for the plan, the resets and the token rows), renews
/// Heron's own sign-ins, waits after a failure and spends limit resets (AIUsageService.swift). All its members
/// run on the UI context: after each await the account can be gone, so the code asks again.
/// </summary>
internal sealed class AiService : IDisposable
{
    private const double Interval = 5 * 60, Hour = 3600;

    private sealed record Saved(IReadOnlyList<Account> Accounts, IReadOnlyDictionary<string, Reading> Readings);
    private sealed record Hourly(string? Plan, IReadOnlyList<Metric> Extras, IReadOnlyList<Grant> Grants);

    /// <summary>What Heron knows about one account and does not keep on the disk.</summary>
    private sealed class State
    {
        public int Failures;
        public double WaitUntil;
        public double? LastHourly;
        public Hourly? Hourly;
        /// <summary>One read at a time: a second caller waits for it.</summary>
        public Task? Read;
        /// <summary>One renewal at a time: a provider refuses the second use of one refresh token and ends the sign-in.</summary>
        public Task<Tokens?>? Renewal;
        /// <summary>Tokens that the secret store refused: kept for this session.</summary>
        public Tokens? Unsaved;
        /// <summary>By grant: the claim on its way, and the id that a retry sends again.</summary>
        public readonly Dictionary<string, Task<string?>> Claims = [];
        public readonly Dictionary<string, string> ClaimIds = [];
    }

    private static readonly JsonSerializerOptions FileJson = new(HeronCoreLibrary.Json)
    {
        RespectNullableAnnotations = true,
        RespectRequiredConstructorParameters = true,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase, allowIntegerValues: false) },
    };

    private readonly ISecretStore _secrets;
    private readonly Http _http;
    private readonly Borrowed _borrowed;
    private readonly TimeProvider _time;
    private readonly string _path;
    private readonly CancellationTokenSource _stop = new();
    private readonly Dictionary<string, State> _states = [];

    public List<Account> Accounts { get; } = [];
    public Dictionary<string, Reading> Readings { get; } = [];
    /// <summary>Something changed; true after new readings (the alerts look at them).</summary>
    public event Action<bool>? Changed;

    public AiService(ISecretStore secrets, Http http, Borrowed borrowed, TimeProvider time, string path)
    {
        (_secrets, _http, _borrowed, _time, _path) = (secrets, http, borrowed, time, path);
        try
        {
            if (AtomicFile.Read(path) is not { } bytes || JsonSerializer.Deserialize<Saved>(bytes, FileJson) is not { } saved) return;
            // A list in a file can hold a null.
            Accounts.AddRange(saved.Accounts.Where(a => a is not null));
            foreach (var a in Accounts)
            {
                _states[a.Id] = new();
                if (saved.Readings.TryGetValue(a.Id, out var reading)) Readings[a.Id] = reading;
            }
        }
        // A damaged file: the user signs in again. The sign-ins in the secret store stay there.
        catch (Exception e) when (e is JsonException or ArgumentException) { Accounts.Clear(); Readings.Clear(); }
    }

    private double Now => Text.Seconds(_time.GetUtcNow());
    private void Save() => AtomicFile.Write(_path, JsonSerializer.SerializeToUtf8Bytes(new Saved(Accounts, Readings), FileJson));
    public Account? Find(string id) => Accounts.Find(a => a.Id == id);
    private bool Exists(string id) => !_stop.IsCancellationRequested && Find(id) is not null;
    public bool IsRefreshing(string id) => _states.GetValueOrDefault(id)?.Read is { IsCompleted: false };

    public void Dispose()
    {
        _stop.Cancel();
        Changed = null;
    }

    // MARK: Accounts

    /// <summary>Adds an account, or gives the one with the same login its new sign-in. Returns its id.</summary>
    public string Add(Account account, Tokens? tokens)
    {
        if (Accounts.Find(a => a.Extra("identity") is { } identity && identity == account.Extra("identity")) is { } known)
        {
            if (tokens is not null) Store(known.Id, tokens);
            _ = RefreshSignedIn(known.Id);
            return known.Id;
        }
        Accounts.Add(account);
        _states[account.Id] = new();
        if (tokens is not null) Store(account.Id, tokens);
        Save();
        _ = RefreshSignedIn(account.Id);
        return account.Id;
    }

    /// <summary>"Sign in again": the account keeps its name and place and gets the new sign-in.</summary>
    public void RenewSignIn(string id, Account signedIn, Tokens? tokens)
    {
        if (Find(id) is not { } account) return;
        // An answer without an id never empties the one that is known.
        var extras = account.Extras.ToDictionary();
        foreach (var (key, value) in signedIn.Extras.Where(e => e.Value.Length > 0)) extras[key] = value;
        if (tokens is not null) Store(id, tokens);
        Update(account with { Extras = extras });
        _ = RefreshSignedIn(id);
    }

    /// <summary>A read that is on its way still uses the old sign-in, so it ends first.</summary>
    private async Task RefreshSignedIn(string id)
    {
        if (_states.GetValueOrDefault(id)?.Read is { } running) await running;
        if (Exists(id)) await Refresh(id, force: true);
        if (!_stop.IsCancellationRequested) Changed?.Invoke(true);
    }

    public void Update(Account account)
    {
        var i = Accounts.FindIndex(a => a.Id == account.Id);
        if (i < 0) return;
        Accounts[i] = account;
        Save();
        Changed?.Invoke(false);
    }

    public void Move(string id, int step)
    {
        var from = Accounts.FindIndex(a => a.Id == id);
        var to = Math.Clamp(from + step, 0, Accounts.Count - 1);
        if (from < 0 || from == to) return;
        var account = Accounts[from];
        Accounts.RemoveAt(from);
        Accounts.Insert(to, account);
        Save();
        Changed?.Invoke(false);
    }

    public void Remove(string id)
    {
        _secrets.Delete(id);
        Accounts.RemoveAll(a => a.Id == id);
        Readings.Remove(id);
        _states.Remove(id);
        Save();
        Changed?.Invoke(true);
    }

    // MARK: Tokens

    private Tokens? Load(string id)
    {
        if (_states.GetValueOrDefault(id)?.Unsaved is { } unsaved) return unsaved;
        try { return _secrets.Load(id) is { } secret ? JsonSerializer.Deserialize<Tokens>(secret, FileJson) : null; }
        catch (JsonException) { return null; }
    }

    private void Store(string id, Tokens tokens) =>
        _states[id].Unsaved = _secrets.Save(id, JsonSerializer.Serialize(tokens, FileJson)) ? null : tokens;

    /// <summary>Borrowed ones fresh from the tool; Heron's own, renewed near their end.</summary>
    private async Task<Tokens?> Usable(Account a)
    {
        if (a.Borrowed) return _borrowed.Read(a.Provider);
        if (Load(a.Id) is not { } t) return null;
        return t.NeedsRenewal(Now) ? await Renew(a, t) ?? t : t;
    }

    /// <summary>New tokens, or null when the renewal failed. Two callers share one renewal.</summary>
    private async Task<Tokens?> Renew(Account a, Tokens t)
    {
        if (_states.GetValueOrDefault(a.Id) is not { } state) return null;
        if (state.Renewal is not { IsCompleted: false }) state.Renewal = PerformRenewal(a, t);
        return await state.Renewal;
    }

    private async Task<Tokens?> PerformRenewal(Account a, Tokens t)
    {
        if (a.Borrowed || t.Refresh is not { } refresh) return null;
        HttpRequestMessage Claude(string scope) => Requests.PostJson(Requests.ClaudeToken,
            new { grant_type = "refresh_token", refresh_token = refresh, client_id = Requests.ClaudeClient, scope });
        HttpRequestMessage Form(string url, string client) =>
            Requests.PostForm(url, ("grant_type", "refresh_token"), ("client_id", client), ("refresh_token", refresh));
        var answer = await _http.Send(a.Provider switch
        {
            Provider.Claude => Claude(Requests.ClaudeScopes),
            Provider.Codex => Form(Requests.CodexToken, Requests.CodexClient),
            _ => Form(Requests.OpenCodeToken, Requests.OpenCodeClient),
        }, _stop.Token);
        if (a.Provider == Provider.Claude && answer is { Status: 400, ErrorCode: "invalid_scope" })
            answer = await _http.Send(Claude(Requests.ClaudeProfileScope), _stop.Token);
        if (answer is null || !Exists(a.Id)) return null;
        if (!answer.Ok || Requests.TokensOf(a.Provider, answer.Body, Now) is not { } renewed)
        {
            // Refused for good. The sign-in ends only when this refresh token is still the one in the store.
            if (answer.Status is 400 or 401 or 403
                && answer.ErrorCode is "invalid_grant" or "refresh_token_expired" or "refresh_token_reused" or "refresh_token_invalidated"
                && Load(a.Id)?.Refresh == refresh)
            {
                _secrets.Delete(a.Id);
                _states[a.Id].Unsaved = null;
            }
            return null;
        }
        renewed = renewed with { Refresh = renewed.Refresh ?? refresh };
        Store(a.Id, renewed);
        return renewed;
    }

    // MARK: Refresh

    public async Task RefreshAll(bool force)
    {
        await Task.WhenAll(Accounts.ToList().Select(a => Refresh(a.Id, force)));
        if (!_stop.IsCancellationRequested) Changed?.Invoke(true);
    }

    /// <param name="force">The user asked: skips Heron's own wait, never the one that the provider asked for.</param>
    public async Task Refresh(string id, bool force)
    {
        if (Find(id) is not { } account || _states.GetValueOrDefault(id) is not { } state) return;
        if (state.WaitUntil > Now && (!force || Readings.GetValueOrDefault(id)?.Problem?.Kind == ProblemKind.RateLimited)) return;
        if (state.Read is not { IsCompleted: false })
        {
            state.Read = PerformRefresh(account, state, force);
            Changed?.Invoke(false);
        }
        await state.Read;
    }

    private async Task PerformRefresh(Account account, State state, bool force)
    {
        var id = account.Id;
        var now = Now;
        Reading reading;
        try { reading = await Read(account, state, force); }
        catch (OperationCanceledException) { return; }
        catch (HeronCoreException) { reading = Reading.Failed(ProblemKind.Unreadable); }
        // Removed during the read: keep nothing for it.
        if (!Exists(id)) return;
        if (reading.Problem is { } problem)
        {
            // The last good values stay, with the problem beside them.
            if (Readings.TryGetValue(id, out var old)) reading = old with { Problem = problem };
            state.Failures++;
            state.WaitUntil = problem.Kind switch
            {
                ProblemKind.RateLimited => problem.Until,
                // Refused also after a renewal: it needs a new sign-in. The tool renews a borrowed one, so Heron asks again soon.
                ProblemKind.SignInExpired when !account.Borrowed => now + Hour,
                _ => now + Math.Min(Hour, Interval * Math.Pow(2, state.Failures - 1)),
            };
        }
        else
        {
            (state.Failures, state.WaitUntil) = (0, 0);
        }
        Readings[id] = reading;
        Save();
    }

    private async Task<Reading> Read(Account a, State state, bool force)
    {
        if (await Usable(a) is not { } t) return await LogOr(a, ProblemKind.SignInExpired);
        var now = Now;
        var answer = await _http.Send(Requests.Usage(a, t), _stop.Token);
        if (answer?.Status == 401 && !a.Borrowed && await Renew(a, t) is { } renewed)
        {
            t = renewed;
            answer = await _http.Send(Requests.Usage(a, t), _stop.Token);
        }
        if (answer is null) return await LogOr(a, ProblemKind.Offline);
        var (status, body) = (answer.Status, answer.Body);
        if (status == 401 || status == 403 && a.Provider != Provider.OpenCode) return await LogOr(a, ProblemKind.SignInExpired);
        if (status == 429)
        {
            var wait = HeronCoreLibrary.Call<double?>("parse.retryAfter", new { value = answer.RetryAfter, now }) ?? Interval;
            return Reading.Failed(ProblemKind.RateLimited, until: now + Math.Min(wait, Hour));
        }
        if (a.Provider == Provider.OpenCode && HeronCoreLibrary.Call<bool>("opencode.noSubscription", new { status, body }))
            return Reading.Failed(ProblemKind.NoSubscription);
        if (status != 200) return Reading.Failed(ProblemKind.Http, status);
        // Not an account with no limits: the last ones stay.
        if (!answer.Readable) return await LogOr(a, ProblemKind.Unreadable);

        List<Metric>? Usage(string? plan) => a.Provider switch
        {
            Provider.Claude => HeronCoreLibrary.Call<List<Metric>>("claude.usage", new { body, plan }),
            Provider.Codex => HeronCoreLibrary.Call<List<Metric>>("codex.usage", new { body, now }),
            // The time of the server tells if its 5 hours began.
            _ => HeronCoreLibrary.Call<List<Metric>>("opencode.usage", new { body, now = ServerTime(answer, now) }),
        };
        var fresh = Usage(null);
        if (fresh is null) return Reading.Failed(ProblemKind.Unreadable);
        var due = state.LastHourly is not { } last || now < last || now - last > (force ? 15 * 60 : Hour);
        // A reset spent somewhere else refills a limit early: read the resets again now.
        if (due || RefilledEarly(Readings.GetValueOrDefault(a.Id)?.Metrics ?? [], fresh, now))
        {
            state.Hourly = await ReadHourly(a, state.Hourly, t, body, now);
            state.LastHourly = now;
        }
        var hourly = state.Hourly;
        // The plan changes a title.
        var metrics = Usage(hourly?.Plan) ?? fresh;
        var grants = hourly?.Grants ?? [];
        if (a.Provider == Provider.Codex)
        {
            var (resets, embedded) = CodexResets(body, null);
            if (resets is not null && hourly?.Extras.Any(m => m.Key == "resets") != true)
            {
                metrics.Add(resets);
                if (grants.Count == 0) grants = embedded;
            }
            metrics.AddRange(await _borrowed.CodexDays(a));
        }
        metrics.AddRange((hourly?.Extras ?? []).Where(e => metrics.All(m => m.Key != e.Key)).ToList());
        return new(hourly?.Plan, metrics, grants, now);
    }

    private static double ServerTime(Answer answer, double now) =>
        // The seconds from 1970 to the date in the header.
        answer.Date is { } date && HeronCoreLibrary.Call<double?>("parse.retryAfter", new { value = date, now = 0 }) is { } at ? at : now;

    /// <summary>For the sign-in of Codex, its log has the last limits.</summary>
    private async Task<Reading> LogOr(Account a, ProblemKind problem) =>
        (a is { Provider: Provider.Codex, Borrowed: true } ? await _borrowed.LimitsFromLog() : null) ?? Reading.Failed(problem);

    /// <summary>The use fell by 5 points or more before the window ended: only a limit reset does that.</summary>
    private static bool RefilledEarly(IReadOnlyList<Metric> old, IReadOnlyList<Metric> fresh, double now) => fresh.Any(m =>
        m.IsPercent && old.FirstOrDefault(o => o.Key == m.Key) is { IsPercent: true } before
        && before.Value.ResetsAt > now + 60 && before.Value.Used - m.Value.Used >= 5);

    private sealed record Resets(Metric? Metric, IReadOnlyList<Grant> Grants);

    private static Resets CodexResets(JsonObject usage, JsonObject? list) => HeronCoreLibrary.Call<Resets>("codex.resets", new { usage, list })!;

    /// <summary>The second reads. One that fails keeps what the last one gave.</summary>
    private async Task<Hourly> ReadHourly(Account a, Hourly? old, Tokens t, JsonObject usage, double now)
    {
        var plan = old?.Plan;
        List<Metric> extras = [];
        IReadOnlyList<Grant> grants = [];
        void Take(Resets resets) { if (resets.Metric is { } m) extras.Add(m); grants = resets.Grants; }
        void Keep(string key) => extras.AddRange(old?.Extras.Where(e => e.Key == key) ?? []);
        void KeepResets() { Keep("resets"); grants = old?.Grants ?? []; }
        async Task<JsonObject?> Get(HttpRequestMessage r) => await _http.Send(r, _stop.Token) is { Status: 200, Readable: true } answer ? answer.Body : null;
        switch (a.Provider)
        {
            case Provider.Claude:
                if (await Get(Requests.ClaudeProfile(t)) is { } profile)
                {
                    plan = HeronCoreLibrary.Call<string>("claude.plan", new { profile });
                    // The account as it is now: the user can rename it during the read.
                    if (profile.At("organization", "uuid").Text() is { } org && Guid.TryParse(org, out _)
                        && Find(a.Id) is { } current && current.Extra("org_uuid") != org)
                        Update(current with { Extras = new Dictionary<string, string>(current.Extras) { ["org_uuid"] = org } });
                }
                if (await Get(Requests.ClaudeGrants(t)) is { } body) Take(HeronCoreLibrary.Call<Resets>("claude.grants", new { body, now })!);
                else KeepResets();
                break;
            case Provider.Codex:
                plan = HeronCoreLibrary.Call<string>("codex.plan", new { raw = usage["plan_type"].Text() });
                if (await Get(Requests.CodexResets(a, t)) is { } list) Take(CodexResets(usage, list));
                else KeepResets();
                if (await Get(Requests.CodexAnalytics(a, t, _time.GetUtcNow())) is { } counts
                    && HeronCoreLibrary.Call("codex.dailyTokens", new { body = counts }) is { } days)
                    extras.AddRange(HeronCoreLibrary.Call<List<Metric>>("codex.tokenRows", new { days, now })!);
                else Keep("last30");
                break;
            default:
                if (await Get(Requests.OpenCodeStatus(a, t)) is { } state) plan = HeronCoreLibrary.Call<string>("opencode.plan", new { body = state });
                break;
        }
        return new(plan, extras, grants);
    }

    // MARK: Limit resets

    /// <summary>Spends one reset. Null when it is done, else the reason. Two fast clicks share one request.</summary>
    public Task<string?> Claim(string id, string grantId)
    {
        if (_states.GetValueOrDefault(id) is not { } state) return Task.FromResult<string?>("Account removed");
        if (state.Claims.GetValueOrDefault(grantId) is not { IsCompleted: false } running) state.Claims[grantId] = running = PerformClaim(id, state, grantId);
        return running;
    }

    private const string NoneLeft = "No reset left to use.";
    private const string NotReachable = "Not reachable";

    private async Task<string?> PerformClaim(string id, State state, string grantId)
    {
        // Now the claim is on its way for the caller, also when it ends at once.
        await Task.Yield();
        if (Readings.GetValueOrDefault(id)?.Grants.FirstOrDefault(g => g.Id == grantId) is not { } grant || Find(id) is not { } account) return NoneLeft;
        if (!grant.UsableNow) return "Not available right now";
        try
        {
            if (await Usable(account) is not { } t) return "Sign-in expired";
            if (!Exists(id)) return "Account removed";
            if (!state.ClaimIds.TryGetValue(grantId, out var request)) state.ClaimIds[grantId] = request = Guid.NewGuid().ToString();
            var (done, settled, reason) = account.Provider == Provider.Claude
                ? await ClaimClaude(account, grantId, request, t) : await ClaimCodex(account, grantId, request, t);
            // The provider decided: the next claim of this grant is a new one.
            if (settled) state.ClaimIds.Remove(grantId);
            if (settled && (done || reason == NothingToReset) && Exists(id))
            {
                state.LastHourly = null;
                await RefreshSignedIn(id);
            }
            return done ? null : reason;
        }
        catch (OperationCanceledException) { return NotReachable; }
    }

    private const string NothingToReset = "Nothing to reset: this limit isn’t reached.";
    private const string NotPermitted = "This account may not use resets.";

    private async Task<(bool Done, bool Settled, string? Reason)> ClaimClaude(Account a, string grant, string request, Tokens t)
    {
        if (!Guid.TryParse(a.Extra("org_uuid"), out var organization)) return (false, false, "Organization unknown yet; try after the next refresh");
        if (await _http.Send(Requests.ClaudeClaim(organization, grant, request, t), _stop.Token) is not { } answer) return (false, false, NotReachable);
        if (answer.Status is 401 or 403) return (false, true, NotPermitted);
        var result = answer.Body["result"].Text();
        return (result == "unavailable" ? answer.Body["reason"].Text() : result) switch
        {
            "reset" or "already_used" => (true, true, null),
            "not_limited" => (false, true, NothingToReset),
            "ineligible" or "no_grant" or "unknown_grant" => (false, true, NoneLeft),
            "not_next_grant" => (false, true, "Use the reset that expires first"),
            "cooldown" or "paused" or "low_priority_active" => (false, true, "Not available right now"),
            _ => (false, false, "Not confirmed; try again"),
        };
    }

    private async Task<(bool Done, bool Settled, string? Reason)> ClaimCodex(Account a, string credit, string request, Tokens t)
    {
        if (await _http.Send(Requests.CodexClaim(a, credit, request, t), _stop.Token) is not { } answer) return (false, false, NotReachable);
        if (answer.Status is 401 or 403) return (false, true, NotPermitted);
        return answer.Body["code"].Text() switch
        {
            "reset" or "already_redeemed" => (true, true, null),
            "nothing_to_reset" => (false, true, NothingToReset),
            "no_credit" => (false, true, NoneLeft),
            _ => (false, false, "Refused"),
        };
    }
}
