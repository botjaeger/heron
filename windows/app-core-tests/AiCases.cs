using System.Net;
using System.Text;
using System.Text.Json;

namespace Heron.Core.Tests;

static partial class Cases
{
    static AiAccount Account(this HeronModel m, string id = "a") => m.Ai.Accounts.Single(a => a.Id == id);
    static string Limits(this AiAccount a) => string.Join("; ", a.Limits.Select(l => $"{l.Title} {l.Value} ({l.Note}) {l.Level}"));

    static World ClaudeWorld(string label = "Personal")
    {
        var w = new World();
        w.SaveAccounts(("a", Provider.Claude, label, false));
        w.ClaudeWorks();
        return w;
    }

    static string Token(string access, string? refresh = null, int seconds = 28800) =>
        JsonSerializer.Serialize(new { access_token = access, refresh_token = refresh, expires_in = seconds });

    // MARK: 6a, AI on every surface

    public static void R6a_AnAiLimitIsTheSameEverywhere()
    {
        using var w = new World();
        w.SaveAccounts(("a", Provider.Claude, "Personal", false), ("b", Provider.Codex, "Work", false));
        w.ClaudeWorks(grants: () => w.ClaudeGrants(w.Grant("g", 15.4)));
        var claude = w.Http.Answer;
        w.Http.Answer = r => r.Url.Contains("chatgpt.com") && r.Path.EndsWith("/usage")
            ? Task.FromResult(FakeHttp.Json(JsonSerializer.Serialize(new { plan_type = "plus", rate_limit = new
            {
                primary_window = new { used_percent = 19, limit_window_seconds = 18000, reset_at = w.Now + 13140 },
                secondary_window = new { used_percent = 42, limit_window_seconds = 604800, reset_at = w.Now + 3 * 86400 },
            } }))) : claude(r);
        w.Read(World.Full, 5);
        w.Refresh();
        w.Pass(5);
        w.Read();
        var m = w.Model;
        m.Settings = m.Settings with { TrayIcon = TrayIcon.Ai };
        var card = m.CardOf(Section.Ai)!;
        Check.Sequence(["Claude week 24% left Thu 17:38 Warning", "ChatGPT 5 h 81% left 18:05 Normal"],
            card.Limits.Select(l => $"{l.Title} {l.Value} {l.Note} {l.Level}"));
        Check.Equal(("24", "Heron · CPU 45% · Memory 54% · Claude week 24% left", Level.Warning), (m.Tray.Text, m.Tray.Tooltip, m.Tray.Level));
        // The pill and the headline are about this PC. The limits have their own pill, and a row on the Overview page.
        Check.Equal(("All normal", "All normal", "1 running out", Level.Warning), (m.Overview.Status, m.Home.Headline, card.Pill, card.PillLevel));
        Check.Equal("Claude Weekly runs low: 24% left. Runs out in 1d 12h at this pace. Resets Thu 17:38.", string.Join(" | ", m.Home.Also.Select(a => $"{a.Title}: {a.Text}")));
        Check.Equal(("24% left", "Claude, weekly"), (m.TileOf(Section.Ai)!.Value, m.TileOf(Section.Ai)!.Note));
        var detail = m.Detail(Section.Ai, TenMinutes)!;
        Check.Equal(("24%", "left of Claude week", "2 accounts"), (Whole(detail.Hero), detail.HeroNote, detail.Subtitle));
        Check.Sequence(
        [
            "Claude 5 hours: 62% left · 16:41", "Claude Weekly: 24% left · Thu 17:38", "ChatGPT 5 hours: 81% left · 18:05",
            "ChatGPT Weekly: 58% left · Fri 14:26", "Free weekly reset expires: Jan 7 · 15d 9h",
        ], detail.Rows.Select(r => $"{r.Key}: {r.Value}"));
        Check.Equal("5 hours 62% left (Resets 16:41) Normal; Weekly 24% left (Out in 1d 12h · Resets Thu 17:38) Warning", m.Account().Limits());
        Check.Equal(("Claude", "Personal", "Max", "Updated just now"), (m.Account().ProviderName, m.Account().Label, m.Account().Plan, m.Account().Updated));
        Check.Equal("Plus", m.Account("b").Plan);
    }

    public static void R6a_ManyAccountsStayInTheRoomOfTheSurface()
    {
        using var w = new World();
        w.SaveAccounts([.. Enumerable.Range(0, 100).Select(i => ($"a{i}", Provider.Claude, $"Work {i}", false))]);
        w.ClaudeWorks();
        w.Read();
        w.Refresh();
        var card = w.Model.CardOf(Section.Ai)!;
        Check.Equal((4, "Claude W0 week", "96 more accounts"), (card.Limits.Count, card.Limits[0].Title, card.Foot));
        var rows = w.Model.Detail(Section.Ai, TenMinutes)!.Rows;
        Check.Equal((13, "188 limits"), (rows.Count, rows[^1].Value));
        Check.Equal(("100 running out", 3, 100), (card.Pill, w.Model.Home.Also.Count, w.Model.Ai.Accounts.Count));
    }

    public static void R6a_NoAccountIsNoCardAndNoReadingSaysSo()
    {
        using var w = new World();
        w.Read();
        Check.Equal(null, w.Model.CardOf(Section.Ai), "no account");
        using var one = ClaudeWorld();
        one.Read();
        Check.Equal(("No account has reported yet.", 0), (one.Model.CardOf(Section.Ai)!.Foot, one.Model.CardOf(Section.Ai)!.Limits.Count));
    }

    public static void ValuesWithoutABarAreText()
    {
        using var w = ClaudeWorld();
        w.ClaudeWorks(() => """{"five_hour":{"utilization":100,"resets_at":null},"extra_usage":{"is_enabled":true,"used_credits":1240,"monthly_limit":5000}}""");
        w.Refresh();
        Check.Equal("5 hours 0% left () Warning; Extra usage $12.40 of $50 () Normal", w.Model.Account().Limits());
        Check.Equal(null, w.Model.Account().Limits[1].Fraction);
    }

    // MARK: 6d, refresh

    public static void R6d_ARateLimitWaitsAsLongAsTheProviderAsks()
    {
        using var w = ClaudeWorld();
        w.Refresh();
        var good = w.Model.Account().Limits();
        var works = w.Http.Answer;
        w.Http.Answer = _ => Task.FromResult(FakeHttp.Json("{}", 429, ("retry-after", "120")));
        w.Pass(60);
        w.Refresh();
        Check.Equal((good, "Asked to wait; trying again later", false), (w.Model.Account().Limits(), w.Model.Account().Problem, w.Model.Account().CanSignInAgain));
        var sent = w.Http.Requests.Count;
        w.Http.Answer = works;
        w.Pass(119);
        w.Refresh();
        Check.Equal(sent, w.Http.Requests.Count, "the Refresh button before the time");
        w.Pass(2);
        w.Refresh();
        Check.Equal((true, (string?)null), (w.Http.Requests.Count > sent, w.Model.Account().Problem), "after the time");
        // The very first answer can be this one. A date is allowed too.
        using var first = ClaudeWorld();
        first.Http.Answer = _ => Task.FromResult(FakeHttp.Json("{}", 429, ("Retry-After", first.Time.GetUtcNow().AddSeconds(90).ToString("R"))));
        first.Refresh();
        first.Pass(89);
        first.Refresh();
        Check.Equal(1, first.Http.Requests.Count, "89 of 90 s");
        first.Pass(2);
        first.Refresh();
        Check.Equal(2, first.Http.Requests.Count, "91 of 90 s");
    }

    public static void R6d_AServerErrorWaitsLongerEachTime()
    {
        using var w = ClaudeWorld();
        w.Http.Answer = _ => Task.FromResult(FakeHttp.Json("oops", 500));
        w.Model.Start();
        w.Quiet();
        List<int> counts = [w.Http.Count("/usage")];
        for (var i = 0; i < 7; i++) { w.Pass(300); UiLoop.Settle(); w.Quiet(); counts.Add(w.Http.Count("/usage")); }
        // Waits of 5, 10 and 20 minutes.
        Check.Sequence([1, 2, 2, 3, 3, 3, 3, 4], counts);
        Check.Equal("The server answered 500", w.Model.Account().Problem);
        w.Refresh();
        Check.Equal(5, w.Http.Count("/usage"), "the Refresh button does not wait");
    }

    public static void R6d_OfflineKeepsTheLastValues()
    {
        using var w = ClaudeWorld();
        w.Refresh();
        var good = w.Model.Account().Limits();
        w.Http.Answer = _ => throw new HttpRequestException("no network");
        w.Pass(600);
        w.Refresh();
        Check.Equal((good, "Not reachable", "Updated 10m ago"), (w.Model.Account().Limits(), w.Model.Account().Problem, w.Model.Account().Updated));
        w.Read();
        Check.Equal("Claude: Not reachable", w.Model.CardOf(Section.Ai)!.Foot);
        // An answer that never comes is the same.
        w.Http.Answer = _ => new TaskCompletionSource<HttpResponseMessage>().Task;
        w.Model.RefreshAi();
        Check.Equal(true, w.Model.Account().Refreshing);
        w.Pass(11);
        w.Quiet();
        Check.Equal("Not reachable", w.Model.Account().Problem);
    }

    public static void R6d_AnAnswerThatIsNoJsonIsNoCrash()
    {
        foreach (var body in new[] { "<html>", "[]", "{\"a\":1,\"a\":2}", "" })
        {
            // The login page of a hotel network: the last values stay, each of them, also those of the hourly reads.
            using var w = ResetWorld(_ => throw new HttpRequestException("no claim here"));
            w.Refresh();
            var works = w.Http.Answer;
            w.Pass(3700);
            string Values() => string.Join(", ", w.Model.Account().Limits.Select(l => l.Value)) + $", {w.Model.Ai.Strips.Single().Available}";
            var good = Values();
            // Only the usage answers.
            w.Http.Answer = r => r.Url.EndsWith("/usage") ? works(r) : Task.FromResult(FakeHttp.Json(body));
            w.Refresh();
            Check.Equal((good, (string?)null, "Max"), (Values(), w.Model.Account().Problem, w.Model.Account().Plan), body);
            w.Http.Answer = _ => Task.FromResult(FakeHttp.Json(body));
            w.Refresh();
            Check.Equal((good, "An answer Heron does not understand"), (Values(), w.Model.Account().Problem), body);
        }
        foreach (var body in new[] { "{\"five_hour\":7,\"limits\":{}}", "{}" })
        {
            using var w = ClaudeWorld();
            w.Http.Answer = _ => Task.FromResult(FakeHttp.Json(body));
            w.Refresh();
            Check.Equal((0, (string?)null, "Updated just now"), (w.Model.Account().Limits.Count, w.Model.Account().Problem, w.Model.Account().Updated), body);
        }
    }

    public static void R6d_OneReadAtATime()
    {
        using var w = ClaudeWorld();
        var gate = new TaskCompletionSource<HttpResponseMessage>();
        w.Http.Answer = _ => gate.Task;
        for (var i = 0; i < 3; i++) w.Model.RefreshAi();
        UiLoop.Settle();
        Check.Equal((1, true), (w.Http.Count("/usage"), w.Model.Account().Refreshing));
        w.ClaudeWorks();
        gate.SetResult(FakeHttp.Json(w.ClaudeUsage()));
        w.Quiet();
        Check.Equal((1, false), (w.Http.Requests.Count(r => r.Url.EndsWith("/usage")), w.Model.Account().Refreshing));
    }

    public static void R6d_AnAccountRemovedDuringAReadStaysAway()
    {
        using var w = ClaudeWorld();
        var gate = new TaskCompletionSource<HttpResponseMessage>();
        w.Http.Answer = _ => gate.Task;
        w.Model.RefreshAi();
        UiLoop.Settle();
        w.Model.RemoveAccount("a");
        w.ClaudeWorks();
        gate.SetResult(FakeHttp.Json(w.ClaudeUsage()));
        UiLoop.Settle();
        Check.Equal((0, 0), (w.Model.Ai.Accounts.Count, w.Secrets.Kept.Count));
        Check.Equal(false, File.ReadAllText(w.Data("ai.json")).Contains("five_hour") || File.ReadAllText(w.Data("ai.json")).Contains("weekly"), "a reading in the file");
        // The same during a renewal: its tokens are not stored.
        using var renewing = ClaudeWorld();
        renewing.SaveToken("a", 60);
        var token = new TaskCompletionSource<HttpResponseMessage>();
        renewing.Http.Answer = _ => token.Task;
        renewing.Model.RefreshAi();
        UiLoop.Settle();
        renewing.Model.RemoveAccount("a");
        token.SetResult(FakeHttp.Json(Token("new", "newer")));
        UiLoop.Settle();
        Check.Equal(0, renewing.Secrets.Kept.Count, "tokens after the removal");
    }

    public static void R6d_ThePlanAndTheResetsAreReadEachHour()
    {
        using var w = ClaudeWorld();
        w.Model.Start();
        w.Quiet();
        for (var i = 0; i < 12; i++) { w.Pass(300); UiLoop.Settle(); w.Quiet(); }
        Check.Equal((13, 1), (w.Http.Requests.Count(r => r.Url.EndsWith("/usage")), w.Http.Count("/profile")), "in an hour");
        void Next(int profiles, string what) { w.Pass(300); UiLoop.Settle(); w.Quiet(); Check.Equal(profiles, w.Http.Count("/profile"), what); }
        Next(2, "after the hour");
        Next(2, "in the next hour");
        // The weekly limit is full again before its time: a reset was spent on another computer.
        w.ClaudeWorks(() => w.ClaudeUsage(weekly: 0));
        Next(3, "after a refill");
        Next(3, "after the same refill");
        // A second read that fails keeps the plan.
        var works = w.Http.Answer;
        w.Http.Answer = r => r.Path.EndsWith("/profile") ? Task.FromResult(FakeHttp.Json("{}", 503)) : works(r);
        w.Pass(3700);
        w.Refresh();
        Check.Equal((4, "Max"), (w.Http.Count("/profile"), w.Model.Account().Plan));
    }

    public static async Task R6d_TheLastValuesAreThereAfterARestart()
    {
        using var w = ClaudeWorld();
        w.Refresh();
        var good = w.Model.Account().Limits();
        w.Pass(300);
        Check.Equal((good, "Updated 5m ago"), ((await w.Restart()).Account().Limits(), w.Model.Account().Updated));
        w.Model.RenameAccount("a", "  Home ");
        w.Model.RenameAccount("a", " ");
        Check.Equal("Home", (await w.Restart()).Account().Label);
        foreach (var bad in new[] { "{", "", "{\"accounts\":[null],\"readings\":{}}", "{\"accounts\":3}", "{\"accounts\":[{\"id\":\"x\"}],\"readings\":{}}" })
        {
            await w.Restart();
            using var other = new World();
            File.WriteAllText(other.Data("ai.json"), bad);
            Check.Equal(0, other.Model.Ai.Accounts.Count, bad);
        }
    }

    public static void TheRequestsAreThoseOfTheMac()
    {
        using var w = new World();
        w.SaveAccounts(("a", Provider.Claude, "A", false), ("b", Provider.Codex, "B", false), ("c", Provider.OpenCode, "C", false));
        w.Http.Answer = r => Task.FromResult(FakeHttp.Json(r.Url.Contains("opencode") ? """{"usage":{"rolling":{"percent":3,"resetsAt":"2026-12-22T17:00:00Z"}}}""" : "{}"));
        w.Refresh();
        Check.Sequence(
        [
            "GET https://api.anthropic.com/api/oauth/profile", "GET https://api.anthropic.com/api/oauth/usage",
            "GET https://api.anthropic.com/api/oauth/usage?cedar_ember=1&skip_spend=1",
            "GET https://chatgpt.com/backend-api/wham/analytics/daily-workspace-usage-counts?start_date=2026-11-23&end_date=2026-12-22&group_by=day&workspace_user=true",
            "GET https://chatgpt.com/backend-api/wham/rate-limit-reset-credits", "GET https://chatgpt.com/backend-api/wham/usage",
            "GET https://opencode.ai/console/api/go/status", "GET https://opencode.ai/zen/go/v1/usage",
        ], w.Http.Requests.Select(r => $"{r.Method} {r.Url}").Order(StringComparer.Ordinal));
        string Headers(string end) => string.Join("; ", w.Http.Requests.First(r => r.Path.EndsWith(end)).Headers
            .Where(h => h.Key is not ("Authorization" or "Accept" or "Content-Length")).Select(h => $"{h.Key}: {h.Value}"));
        Check.Equal("anthropic-beta: oauth-2025-04-20; User-Agent: claude-cli/2.1.294 (external, cli); Content-Type: application/json", Headers("oauth/usage"));
        Check.Equal("anthropic-beta: oauth-2025-04-20", Headers("/profile"));
        Check.Equal("User-Agent: Heron; ChatGPT-Account-Id: acct-1; OpenAI-Beta: codex-1; originator: Codex Desktop", Headers("credits"));
        Check.True(w.Http.Requests.All(r => r.Bearer!.StartsWith("secret-access-") && r.Headers["Accept"] == "application/json"), "the token and Accept");
        Check.Equal("5 hours 97% left (Resets 18:00) Normal", w.Model.Account("c").Limits());
    }

    // MARK: 6e, renewal

    static void Renews(this World w, string answer, int status = 200)
    {
        w.ClaudeWorks();
        var works = w.Http.Answer;
        w.Http.Answer = r => r.Path.EndsWith("/token") ? Task.FromResult(FakeHttp.Json(answer, status)) : works(r);
    }

    public static async Task R6e_TwoRenewalsAtOnceSendOne()
    {
        using var w = ClaudeWorld();
        w.ClaudeWorks(grants: () => w.ClaudeGrants(w.Grant("g", 10)));
        w.Refresh();
        w.SaveToken("a", 60);
        w.Pass(1);
        var works = w.Http.Answer;
        var gate = new TaskCompletionSource<HttpResponseMessage>();
        w.Http.Answer = r => r.Path.EndsWith("/token") ? gate.Task
            : r.Path.EndsWith("/reset_rate_limits") ? Task.FromResult(FakeHttp.Json("""{"result":"reset"}""")) : works(r);
        // A read and a claim need the token at the same time.
        w.Model.RefreshAi();
        var claim = w.Model.UseReset("a", "g");
        UiLoop.Settle();
        gate.SetResult(FakeHttp.Json(Token("new-access", "new-refresh")));
        Check.Equal(null, await claim);
        w.Quiet();
        Check.Equal(1, w.Http.Count("/token"));
        Check.True(w.Secrets.Kept["a"].Contains("new-refresh") && w.Secrets.Kept["a"].Contains("new-access"), "the new tokens in the store");
        Check.Equal("new-access", w.Http.Requests.Last().Bearer);
        var body = w.Http.Requests.Single(r => r.Path.EndsWith("/token")).Body;
        Check.Equal("""{"grant_type":"refresh_token","refresh_token":"secret-refresh-a","client_id":"9d1c250a-e61b-44d9-88ed-5944d1962f5e","scope":"user:profile user:inference"}""", body);
    }

    public static void R6e_AStoreThatRefusesKeepsTheTokenInMemory()
    {
        using var w = ClaudeWorld();
        w.SaveToken("a", 60);
        w.Secrets.Refuses = true;
        w.Renews(Token("second", "refresh-2", 3600));
        w.Refresh();
        Check.True(w.Secrets.Kept["a"].Contains("secret-refresh-a"), "the store kept the old one");
        w.Pass(3400);
        w.Refresh();
        // The provider refuses the first refresh token now: the second one must go out.
        Check.True(w.Http.Requests.Last(r => r.Path.EndsWith("/token")).Body.Contains("refresh-2"), "the last refresh token");
        Check.Equal((2, "second"), (w.Http.Count("/token"), w.Http.Requests.Last().Bearer));
        w.Secrets.Refuses = false;
        w.Pass(3400);
        w.Refresh();
        Check.True(w.Secrets.Kept["a"].Contains("refresh-2"), "stored when the store works again");
    }

    public static void R6e_OnlyARefusalForGoodEndsTheSignIn()
    {
        using var w = ClaudeWorld();
        w.SaveToken("a", 60);
        w.Renews("{}", 503);
        w.Refresh();
        Check.Equal(((string?)null, 1), (w.Model.Account().Problem, w.Secrets.Kept.Count), "the old token is still good for a minute");
        w.Renews("""{"error":"invalid_grant"}""", 400);
        w.Pass(1);
        w.Refresh();
        Check.Equal((0, (string?)null), (w.Secrets.Kept.Count, w.Model.Account().Problem), "refused, this read still worked");
        w.Pass(1);
        w.Refresh();
        Check.Equal(("Sign-in expired", true), (w.Model.Account().Problem, w.Model.Account().CanSignInAgain));
        Check.True(w.Model.Account().Limits.Count > 0, "the last values");
    }

    public static void R6e_ARefusedTokenIsRenewedOnceAndReadAgain()
    {
        using var w = ClaudeWorld();
        w.Renews(Token("fresh"));
        var works = w.Http.Answer;
        w.Http.Answer = r => r.Bearer == "secret-access-a" ? Task.FromResult(FakeHttp.Json("{}", 401)) : works(r);
        w.Refresh();
        Check.Equal(((string?)null, 1), (w.Model.Account().Problem, w.Http.Count("/token")));
        // The answer had no new refresh token: the old one stays.
        Check.True(w.Secrets.Kept["a"].Contains("secret-refresh-a"), "the refresh token");
        // An old sign-in without all the rights renews with fewer.
        using var old = ClaudeWorld();
        old.SaveToken("a", 1);
        old.ClaudeWorks();
        var reads = old.Http.Answer;
        old.Http.Answer = r => !r.Path.EndsWith("/token") ? reads(r)
            : Task.FromResult(r.Body.Contains("inference") ? FakeHttp.Json("""{"error":{"code":"invalid_scope"}}""", 400) : FakeHttp.Json(Token("less")));
        old.Refresh();
        Check.Equal("less", old.Http.Requests.Last().Bearer);
    }

    // MARK: 6f, borrowed sign-ins

    static string Jwt(object claims) => $"h.{Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(claims)).TrimEnd('=').Replace('+', '-').Replace('/', '_')}.s";
    static string ClaudeFile(this World w, string token, double hours) =>
        JsonSerializer.Serialize(new { claudeAiOauth = new { accessToken = token, refreshToken = "cli-refresh", expiresAt = (w.Now + hours * 3600) * 1000 } });

    public static void R6f_ABorrowedSignInIsOnlyRead()
    {
        using var w = new World();
        w.ClaudeWorks();
        // Near its end: Heron's own sign-in would be renewed now.
        File.WriteAllText(w.Claude, w.ClaudeFile("cli-one", 0.01));
        File.SetLastWriteTimeUtc(w.Claude, new(2026, 12, 1, 0, 0, 0, DateTimeKind.Utc));
        var file = File.ReadAllBytes(w.Claude);
        w.Model.UseBorrowed(Provider.Claude);
        w.Quiet();
        var a = w.Model.Ai.Accounts.Single();
        Check.Equal(("Claude Code", true, (string?)null, "cli-one"), (a.Label, a.Borrowed, a.Problem, w.Http.Requests[0].Bearer));
        // The tool renewed its sign-in: the next read has the new token.
        File.WriteAllText(w.Claude, w.ClaudeFile("cli-two", 8));
        w.Refresh();
        Check.Equal("cli-two", w.Http.Requests.Last().Bearer);
        // The provider refuses it. It is the tool that must renew, never Heron.
        File.WriteAllBytes(w.Claude, file);
        File.SetLastWriteTimeUtc(w.Claude, new(2026, 12, 1, 0, 0, 0, DateTimeKind.Utc));
        w.Http.Answer = _ => Task.FromResult(FakeHttp.Json("{}", 401));
        w.Pass(3600);
        w.Refresh();
        Check.Equal(("Sign-in expired. Open Claude Code to renew it.", true), (w.Model.Ai.Accounts[0].Problem, w.Model.Ai.Accounts[0].CanSignInAgain));
        w.Model.BeginSignIn(Provider.Claude, a.Id);
        Check.Equal("Claude Code’s own sign-in has expired. Open Claude Code to renew it, then try again.", (w.Model.SignIn as SignIn.Failed)?.Reason);
        File.Delete(w.Claude);
        w.Model.BeginSignIn(Provider.Claude, a.Id);
        Check.Equal("Claude Code is not signed in on this PC.", (w.Model.SignIn as SignIn.Failed)?.Reason);
        w.Refresh();
        Check.Equal("Sign-in expired. Open Claude Code to renew it.", w.Model.Ai.Accounts[0].Problem, "no file");
        File.WriteAllBytes(w.Claude, file);
        Check.Equal((0, 0), (w.Http.Requests.Count(r => r.Method == "POST"), w.Secrets.Kept.Count), "renewals and stored tokens");
        Check.Equal(false, w.Http.Requests.Any(r => (r.Body + r.Bearer).Contains("cli-refresh")), "the refresh token of the tool");
    }

    public static void R6f_TheFileOfTheToolIsNeverWritten()
    {
        using var w = new World();
        File.WriteAllText(w.Claude, w.ClaudeFile("cli-one", -1));
        File.WriteAllText(w.Codex("auth.json"), JsonSerializer.Serialize(new { tokens = new { access_token = Jwt(new { exp = 5 }), refresh_token = "cli-refresh", account_id = "x" } }));
        var watched = new[] { w.Claude, w.Codex("auth.json") };
        foreach (var f in watched) File.SetLastWriteTimeUtc(f, new(2026, 12, 1, 0, 0, 0, DateTimeKind.Utc));
        var before = watched.Select(f => Convert.ToHexString(File.ReadAllBytes(f)) + File.GetLastWriteTimeUtc(f).Ticks).ToList();
        w.Http.Answer = _ => Task.FromResult(FakeHttp.Json("""{"error":"invalid_grant"}""", 401));
        w.Model.UseBorrowed(Provider.Claude);
        w.Model.UseBorrowed(Provider.Codex);
        w.Quiet();
        foreach (var a in w.Model.Ai.Accounts) { w.Model.BeginSignIn(a.Provider, a.Id); w.Model.RemoveAccount(a.Id); }
        Check.Sequence(before, watched.Select(f => Convert.ToHexString(File.ReadAllBytes(f)) + File.GetLastWriteTimeUtc(f).Ticks));
        Check.Equal(4, Directory.EnumerateFileSystemEntries(w.Folder, "*", SearchOption.AllDirectories).Count(f => !f.Contains("data")), "new files beside them");
    }

    static string LogLine(string at, long tokens, long total, double used = 12) => JsonSerializer.Serialize(new
    {
        timestamp = at,
        payload = new
        {
            type = "token_count", info = new { last_token_usage = new { total_tokens = tokens }, total_token_usage = new { total_tokens = total } },
            rate_limits = new { primary = new { used_percent = used, window_minutes = 300, resets_at = 1798000000 }, secondary = new { used_percent = 40, window_minutes = 10080, resets_at = 1798200000 }, plan_type = "plus" },
        },
    });

    public static void R6f_TheLogsOfCodexAnswerWhenTheProviderDoesNot()
    {
        using var w = new World();
        File.WriteAllText(w.Codex("auth.json"), JsonSerializer.Serialize(new { tokens = new { access_token = "cli", account_id = "acct-1" } }));
        Directory.CreateDirectory(w.Codex("sessions/2026/12/20"));
        var log = w.Codex("sessions/2026/12/20/rollout.jsonl");
        // Berlin is one hour before UTC: 23:30Z is 00:30 of the next day there. The last line is not complete yet.
        File.WriteAllLines(log,
        [
            "not json", LogLine("2026-12-20T22:59:00Z", 1000, 1000), LogLine("2026-12-20T23:30:00Z", 200, 1200), LogLine("2026-12-21T23:30:00Z", 30, 1230),
            LogLine("2026-12-21T23:31:00Z", 30, 1230), LogLine("2026-12-22T12:00:00Z", 4, 1234, used: 55), "{\"payload\":{\"rate_limits\":",
        ]);
        File.SetLastWriteTimeUtc(log, new(2026, 12, 22, 12, 0, 0, DateTimeKind.Utc));
        w.Http.Answer = _ => throw new HttpRequestException("offline");
        // Codex has the file open for writing.
        using (new FileStream(log, FileMode.Append, FileAccess.Write, FileShare.ReadWrite))
        {
            w.Model.UseBorrowed(Provider.Codex);
            w.Quiet();
        }
        var a = w.Model.Ai.Accounts.Single();
        Check.Equal(("Plus", (string?)null, "Updated 1h 26m ago"), (a.Plan, a.Problem, a.Updated));
        Check.Sequence(["5 hours 45% left", "Weekly 60% left"], a.Limits.Select(l => $"{l.Title} {l.Value}"));
        // Online: the days are the user's own days, and an event that comes twice counts once.
        w.Http.Answer = r => Task.FromResult(FakeHttp.Json(r.Path.EndsWith("/usage") ? """{"rate_limit":{"primary_window":{"used_percent":1,"limit_window_seconds":18000}}}""" : "{}"));
        w.Pass(1);
        w.Refresh();
        Check.Sequence(["5 hours 99% left", "Today 34 tokens", "Yesterday 200 tokens"], w.Model.Ai.Accounts[0].Limits.Select(l => $"{l.Title} {l.Value}"));
    }

    public static void R6f_TheLogsOfAnotherLoginAreNotCounted()
    {
        using var w = new World();
        w.SaveAccounts(("b", Provider.Codex, "Work", false));
        Directory.CreateDirectory(w.Codex("sessions"));
        File.WriteAllText(w.Codex("auth.json"), JsonSerializer.Serialize(new { tokens = new { access_token = "cli", account_id = "someone-else" } }));
        w.Http.Answer = r => Task.FromResult(FakeHttp.Json(r.Path.EndsWith("/usage") ? """{"rate_limit":{"primary_window":{"used_percent":1}}}""" : "{}"));
        w.Refresh();
        Check.Sequence(["5 hours"], w.Model.Account("b").Limits.Select(l => l.Title));
    }

    // MARK: 6h, limit resets

    static World ResetWorld(Func<Sent, Task<HttpResponseMessage>> claim, params object[] grants)
    {
        var w = ClaudeWorld();
        w.ClaudeWorks(grants: () => w.ClaudeGrants(grants.Length > 0 ? grants : [w.Grant("g", 15.4)]));
        var works = w.Http.Answer;
        w.Http.Answer = r => r.Path.EndsWith("/reset_rate_limits") ? claim(r) : works(r);
        w.Refresh();
        return w;
    }

    public static async Task R6h_TwoFastClicksSendOneRequest()
    {
        var gate = new TaskCompletionSource<HttpResponseMessage>();
        using var w = ResetWorld(_ => gate.Task);
        var first = w.Model.UseReset("a", "g");
        var second = w.Model.UseReset("a", "g");
        UiLoop.Settle();
        Check.Equal(1, w.Http.Count("/reset_rate_limits"));
        var sent = w.Http.Requests.Last();
        Check.Equal($"https://api.anthropic.com/api/organizations/{World.Org}/reset_rate_limits", sent.Url);
        Check.True(sent.Body.StartsWith("""{"program":"cedar_ember","grant_id":"g","request_id":" """.TrimEnd()), sent.Body);
        var reads = w.Http.Count("/usage");
        gate.SetResult(FakeHttp.Json("""{"result":"reset"}"""));
        Check.Equal((null, null), (await first, await second));
        Check.Equal((1, reads + 2), (w.Http.Count("/reset_rate_limits"), w.Http.Count("/usage")), "one claim, then the limits and the resets again");
    }

    public static async Task R6h_AFailureGivesItsReason()
    {
        var answer = () => FakeHttp.Json("{}", 502);
        using var w = ResetWorld(_ => Task.FromResult(answer()));
        string Id() => JsonDocument.Parse(w.Http.Requests.Last(r => r.Path.EndsWith("/reset_rate_limits")).Body).RootElement.GetProperty("request_id").GetString()!;
        Check.Equal("Not confirmed; try again", await w.Model.UseReset("a", "g"));
        var id = Id();
        answer = () => throw new HttpRequestException("offline");
        Check.Equal("Not reachable", await w.Model.UseReset("a", "g"));
        Check.Equal(id, Id(), "a retry has the same id, so the provider spends one");
        foreach (var (body, reason) in new[]
        {
            ("""{"result":"unavailable","reason":"cooldown"}""", "Not available right now"), ("""{"result":"not_next_grant"}""", "Use the reset that expires first"),
            ("""{"result":"no_grant"}""", "No reset left to use."), ("""{"result":"not_limited"}""", "Nothing to reset: this limit isn’t reached."),
        })
        {
            answer = () => FakeHttp.Json(body);
            Check.Equal(reason, await w.Model.UseReset("a", "g"), body);
        }
        Check.True(id != Id(), "the provider decided: a new claim has a new id");
        answer = () => FakeHttp.Json("{}", 403);
        Check.Equal("This account may not use resets.", await w.Model.UseReset("a", "g"));
        Check.Equal("No reset left to use.", await w.Model.UseReset("a", "other"), "a grant that is not there");
        Check.Equal("Account removed", await w.Model.UseReset("x", "g"));
    }

    public static async Task R6h_AResetThatIsNotUsableIsNotSent()
    {
        using var w = ResetWorld(_ => throw new InvalidOperationException());
        w.ClaudeWorks(grants: () => w.ClaudeGrants(w.Grant("g", 15.4, usable: false)));
        w.Pass(1000);
        w.Refresh();
        Check.Equal(("Not available right now", 0), (await w.Model.UseReset("a", "g"), w.Http.Count("/reset_rate_limits")));
        Check.Equal(false, w.Model.Ai.Strips.Single().Uses.Single().Usable);
    }

    public static async Task R6h_AChatGptResetIsSpentWithItsOwnRequest()
    {
        using var w = new World();
        w.SaveAccounts(("b", Provider.Codex, "Work", false));
        var said = """{"code":"nothing_to_reset"}""";
        w.Http.Answer = r => Task.FromResult(FakeHttp.Json(r.Path.EndsWith("/consume") ? said
            : r.Path.EndsWith("credits") ? """{"available_count":1,"credits":[{"id":"c","status":"available"}]}"""
            : r.Path.EndsWith("/usage") ? """{"rate_limit_reset_credits":{"available_count":1}}""" : "{}"));
        w.Refresh();
        Check.Equal("Nothing to reset: this limit isn’t reached.", await w.Model.UseReset("b", "c"));
        foreach (var (code, reason) in new[] { ("no_credit", "No reset left to use."), ("new_word", "Refused"), ("already_redeemed", null) })
        {
            said = JsonSerializer.Serialize(new { code });
            Check.Equal(reason, await w.Model.UseReset("b", "c"), code);
        }
        var sent = w.Http.Requests.Last(r => r.Path.EndsWith("/consume"));
        Check.Equal(("https://chatgpt.com/backend-api/wham/rate-limit-reset-credits/consume", "acct-1"), (sent.Url, sent.Headers["ChatGPT-Account-Id"]));
        Check.True(sent.Body.StartsWith("""{"credit_id":"c","redeem_request_id":" """.TrimEnd()), sent.Body);
    }

    public static void R6d_AnAccountWithNoSubscriptionSaysSo()
    {
        using var w = new World();
        w.SaveAccounts(("c", Provider.OpenCode, "C", false));
        w.Http.Answer = _ => Task.FromResult(FakeHttp.Json("""{"error":{"type":"EntitlementError"}}""", 403));
        w.Refresh();
        Check.Equal(("No OpenCode Go subscription on this account.", false), (w.Model.Account("c").Problem, w.Model.Account("c").CanSignInAgain));
        // Another 403 says nothing about the subscription.
        w.Http.Answer = _ => Task.FromResult(FakeHttp.Json("{}", 403));
        w.Refresh();
        Check.Equal("The server answered 403", w.Model.Account("c").Problem);
    }

    public static void TheStripHasTheDatesOfTheMockup()
    {
        using var w = new World();
        w.SaveAccounts(("a", Provider.Claude, "Personal", false));
        var fable = new { id = "f", resets_left = 2, ends_at = w.Now + 104 * 86400, usable_now = true, type = "weekly", clears = new[] { "seven_day_overage_included" }, gives_back_weekly = true };
        w.ClaudeWorks(grants: () => w.ClaudeGrants(w.Grant("g", 15.4), fable));
        w.Refresh();
        var s = w.Model.Ai.Strips.Single();
        Check.Equal(("Claude · Personal", 3, true), (s.Account, s.Available, s.MoreAfter));
        Check.Sequence(["Weekly resets: Thu 17:38 · 2d 3h", "Free weekly reset expires: Jan 7 · 15d 9h", "2 free Fable resets expire: Apr 5 · 3mo 14d"],
            s.Dates.Select(d => $"{d.Key}: {d.Value}"));
        Check.Sequence(["0.51 False Free weekly reset expires Jan 7 · 15d 9h", "1.00 True 2 free Fable resets expire Apr 5"],
            s.Free.Select(f => $"{f.Position:0.00} {f.Hollow} {f.Tooltip}"));
        var lane = s.Lanes.Single();
        Check.Sequence(["0.07", "0.30", "0.54", "0.77"], lane.Refills.Select(r => $"{r.Position:0.00}"));
        Check.True(lane is { Title: "Weekly", Out: ({ } from, { } to) } && from > 0 && from < to && Math.Abs(to - lane.Refills[0].Position) < 1e-9, "out until the refill");
        Check.True(s.Advice!.StartsWith("At this pace Weekly runs out in 1d 12h"), s.Advice);
        Check.Sequence(["g Free weekly reset 1 True Refills your weekly limit now. This can't be undone.",
            "f Free Fable reset 2 True Refills your Fable limit now and gives back what Fable used of your weekly limit. This can't be undone."],
            s.Uses.Select(u => $"{u.GrantId} {u.Title} {u.Count} {u.Usable} {u.Confirmation}"));
    }

    public static void TimesFollowTheClockAndTheZoneOfTheUser()
    {
        using var w = ClaudeWorld();
        w.System.TwelveHour = w.System.DayFirst = true;
        w.Time.Zone = TimeZoneInfo.FindSystemTimeZoneById("America/New_York");
        w.ClaudeWorks(grants: () => w.ClaudeGrants(w.Grant("g", 15.4)));
        w.Refresh();
        Check.Equal("Resets 10:41\u202fam", w.Model.Account().Limits[0].Note);
        Check.Equal("6 Jan · 15d 9h", w.Model.Ai.Strips[0].Dates[1].Value);
        // A zone that the core does not know: the time is still the local one.
        using var odd = ClaudeWorld();
        odd.Time.Zone = TimeZoneInfo.CreateCustomTimeZone("Odd PC", TimeSpan.FromHours(-7), "Odd", "Odd");
        odd.Refresh();
        Check.Equal("Resets 08:41", odd.Model.Account().Limits[0].Note);
    }

    public static void TheLimitsReadAsTheUserWants()
    {
        using var w = ClaudeWorld();
        w.ClaudeWorks();
        w.Read();
        w.Refresh();
        var left = w.Model.Account().Limits[1];
        Check.Equal(("24% left", true), (left.Value, left.Pace is > 0 and < 1));
        w.Model.Settings = w.Model.Settings with { AiShowUsed = true, AiTimeLeft = true };
        var used = w.Model.Account().Limits[1];
        Check.Equal(("76% used", "76% used"), (used.Value, w.Model.TileOf(Section.Ai)!.Value));
        Check.Equal((1.0, 1.0), (Math.Round(left.Fraction!.Value + used.Fraction!.Value, 6), Math.Round(left.Pace!.Value + used.Pace!.Value, 6)), "the bar and its mark turn round");
        Check.True(used.Note!.Contains("Resets in "), used.Note);
        w.Model.Settings = w.Model.Settings with { AiPaceMarks = false, AiLowAt = 20, AiCriticalAt = 5 };
        Check.Equal((null, new Levels(20, 5)), (w.Model.Account().Limits[1].Pace, w.Model.AiLevels));
    }

    public static void TheTitleOfALimitIsTheLevelOfTheCore()
    {
        using var w = ClaudeWorld();
        // 10.4% left reads as 10%, and the core calls it critical. Its week ends soon, so the pace is no reason.
        w.ClaudeWorks(() => w.ClaudeUsage(session: 10, weekly: 89.6, weeklyHours: 10));
        w.Read();
        w.Refresh();
        Check.Equal("Claude Weekly is nearly used up", w.Model.Home.Also.Single().Title);
    }

    public static async Task AnAccountMovesAndStaysThere()
    {
        using var w = new World();
        w.SaveAccounts(("a", Provider.Claude, "A", false), ("b", Provider.Claude, "B", false), ("c", Provider.Claude, "C", false));
        string Order(HeronModel m) => string.Concat(m.Ai.Accounts.Select(a => a.Id));
        w.Model.MoveAccount("c", -1);
        Check.Equal("acb", Order(w.Model));
        w.Model.MoveAccount("a", -1);
        w.Model.MoveAccount("nobody", 1);
        Check.Equal("acb", Order(w.Model), "no place to go");
        Check.Equal("acb", Order(await w.Restart()));
    }

    // MARK: 6i, AI alerts

    /// <summary>The Alerts page shows these. The core refused the question for them when it had no numbers.</summary>
    public static void R6i_TheLevelsOfTheAlertsAreKnown() => Check.Equal(new Levels(30, 10), new World().Model.AiLevels);

    public static async Task R6i_AnAiAlertComesOnceAndNoFileHasItsText()
    {
        using var w = new World();
        w.SaveAccounts(("a", Provider.Claude, "jane@example.com", false), ("b", Provider.Claude, "Work", false));
        double used = 10;
        w.ClaudeWorks(() => w.ClaudeUsage(session: used, weekly: 10, sessionHours: 4));
        w.Refresh();
        Check.Equal(0, w.System.Notices.Count, "the first reading");
        used = 92;
        w.Pass(1);
        w.Refresh();
        Check.Equal(4, w.System.Notices.Count, "critical and burning fast, for two accounts");
        Check.True(w.System.Notices.All(n => n.Route == "Ai") && w.System.Notices[0].Title.StartsWith("Claude jane@example.com 5 hours: 8% left"), w.System.Notices[0].Title);
        w.Pass(1);
        w.Refresh();
        Check.Equal(4, w.System.Notices.Count, "still low");
        w.Read();
        await w.Restart();
        var files = w.AllFiles();
        foreach (var n in w.System.Notices) Check.Equal(false, files.Contains(n.Title) || files.Contains(n.Body), "an alert in a file");
        // Only the list of accounts has the name.
        Check.Equal(1, files.Split("jane@example.com").Length - 1, "places with the name");
        w.Refresh();
        Check.Equal(4, w.System.Notices.Count, "after a restart");
    }

    public static void R6i_PrivacyModeAndTheSwitchesHold()
    {
        using var w = new World();
        w.SaveAccounts(("a", Provider.Claude, "jane@example.com", false), ("b", Provider.Claude, "Work", false));
        w.Model.Settings = w.Model.Settings with { PrivacyMode = true, AiBurningFast = false };
        double used = 10;
        w.ClaudeWorks(() => w.ClaudeUsage(session: used, weekly: 10, sessionHours: 4));
        w.Refresh();
        used = 92;
        w.Pass(1);
        w.Refresh();
        Check.Equal(2, w.System.Notices.Count);
        Check.True(w.System.Notices.All(n => n.Title.StartsWith("Claude 5 hours: 8% left")), "a name in Privacy Mode");
    }

    // MARK: 6k, secrets

    public static async Task R6k_ATokenIsOnlyInTheSecretStore()
    {
        using var w = ClaudeWorld();
        w.SaveToken("a", 60);
        w.Renews(Token("secret-access-2", "secret-refresh-2", 60));
        File.WriteAllText(w.Claude, w.ClaudeFile("secret-cli", 8));
        w.Model.UseBorrowed(Provider.Claude);
        List<string> texts = [];
        w.Read();
        w.Refresh();
        // The provider and the network repeat the token in their errors.
        foreach (var failure in new Func<Sent, HttpResponseMessage>[]
        {
            r => FakeHttp.Json($"{{\"error\":{{\"message\":\"bad {r.Bearer}\"}}}}", 500), r => throw new HttpRequestException($"failed with {r.Bearer}"),
            r => FakeHttp.Json($"{r.Bearer}", 200), _ => FakeHttp.Json("""{"error":"invalid_grant"}""", 400),
        })
        {
            w.Http.Answer = r => Task.FromResult(failure(r));
            w.Pass(4000);
            w.Refresh();
            w.Read();
            var page = w.Model.Ai;
            texts.AddRange(page.Accounts.Select(a => $"{a} {a.Limits()}"));
            texts.Add($"{w.Model.Overview} {w.Model.CardOf(Section.Ai)} {w.Model.Tray} {string.Join(" ", w.Model.Detail(Section.Ai, TenMinutes)!.Rows)}");
        }
        texts.Add(new Tokens("secret-access", "secret-refresh", 1).ToString());
        texts.Add(new HeronCoreException("ai.board").Message);
        texts.AddRange(w.System.Notices.Select(n => n.ToString()));
        await w.Model.DisposeAsync();
        texts.Add(w.AllFiles());
        foreach (var text in texts) Check.Equal(false, text.Contains("secret-"), $"a token in: {text}");
        Check.True(w.AllFiles().Contains("Personal") && w.Http.Requests.Any(r => r.Bearer == "secret-cli"), "the files and requests of this case");
    }

    public static void R6k_AnErrorOfTheCoreDoesNotRepeatItsInput()
    {
        try { HeronCoreLibrary.Call("claude.usage", new { body = "secret-access" }); }
        catch (HeronCoreException e) { Check.Equal("The core refused claude.usage.", e.Message); return; }
        throw new CheckException("no error");
    }

    // MARK: 6g, sign-in

    /// <summary>What the browser does at the end: it opens the address on this PC.</summary>
    static async Task<(HttpStatusCode Status, string Page)> Return(this SignIn.Waiting step, string query)
    {
        var redirect = new Uri(System.Web.HttpUtility.ParseQueryString(step.Address.Query)["redirect_uri"]!);
        using var browser = new HttpClient();
        var answer = await browser.GetAsync($"http://127.0.0.1:{redirect.Port}{redirect.AbsolutePath}?{query}");
        return (answer.StatusCode, await answer.Content.ReadAsStringAsync());
    }

    static string StateOf(this SignIn.Waiting step) => System.Web.HttpUtility.ParseQueryString(step.Address.Query)["state"]!;
    static bool Listens(this SignIn.Waiting step)
    {
        using var client = new System.Net.Sockets.TcpClient();
        try { client.Connect(IPAddress.Loopback, new Uri(System.Web.HttpUtility.ParseQueryString(step.Address.Query)["redirect_uri"]!).Port); return true; }
        catch (System.Net.Sockets.SocketException) { return false; }
    }

    static World SignInWorld()
    {
        var w = new World();
        w.Renews(Token("secret-access", "secret-refresh"));
        return w;
    }

    static SignIn.Waiting BeginClaude(this World w, string? renew = null)
    {
        w.Model.BeginSignIn(Provider.Claude, renew);
        return w.Model.SignIn as SignIn.Waiting ?? throw new CheckException($"no browser step: {w.Model.SignIn}");
    }

    public static async Task R6g_AWrongStateIsRefusedAndTheRightOneSignsIn()
    {
        using var w = SignInWorld();
        var step = w.BeginClaude();
        Check.Equal((step.Address, true), (w.System.Opened.Single(), step.CanPasteCode));
        Check.True(step.Address.ToString().StartsWith("https://claude.ai/oauth/authorize?client_id=9d1c250a-e61b-44d9-88ed-5944d1962f5e&response_type=code"), "address");
        // Any web page can send these: they must not end the sign-in.
        foreach (var query in new[] { "code=evil&state=wrong", "code=evil", "error=access_denied&state=wrong", $"state={step.StateOf()}" })
            Check.Equal(HttpStatusCode.BadRequest, (await step.Return(query)).Status, query);
        Check.Equal((step, 0), (w.Model.SignIn, w.Http.Requests.Count), "still waiting");
        var (status, page) = await step.Return($"code=good%2Bcode&state={step.StateOf()}");
        Check.Equal((HttpStatusCode.OK, true), (status, page.Contains("Sign-in complete")));
        UiLoop.Until(() => w.Model.SignIn is SignIn.Done, "end of the sign-in");
        w.Quiet();
        var account = w.Model.Ai.Accounts.Single();
        Check.Equal(("jane@example.com", ((SignIn.Done)w.Model.SignIn!).AccountId, false), (account.Label, account.Id, account.Borrowed));
        var body = JsonDocument.Parse(w.Http.Requests[0].Body).RootElement;
        Check.Equal(("good+code", "authorization_code", step.StateOf()), (body.GetProperty("code").GetString(), body.GetProperty("grant_type").GetString(), body.GetProperty("state").GetString()));
        // PKCE: the address has the hash of the text that the token request sends.
        var hash = System.Security.Cryptography.SHA256.HashData(Encoding.ASCII.GetBytes(body.GetProperty("code_verifier").GetString()!));
        Check.Equal(Convert.ToBase64String(hash).TrimEnd('=').Replace('+', '-').Replace('/', '_'), System.Web.HttpUtility.ParseQueryString(step.Address.Query)["code_challenge"]);
        Check.Equal(false, step.Listens(), "the port after the sign-in");
        Check.True(w.Secrets.Kept[account.Id].Contains("secret-refresh"), "the tokens in the store");
        // The same login again: no second account.
        w.Renews(Token("secret-access-3", "secret-refresh-3"));
        step = w.BeginClaude();
        w.Model.PasteCode($"code#{step.StateOf()}");
        UiLoop.Until(() => w.Model.SignIn is SignIn.Done, "second sign-in");
        w.Quiet();
        Check.Equal((1, true), (w.Model.Ai.Accounts.Count, w.Secrets.Kept[account.Id].Contains("secret-refresh-3")));
    }

    public static void R6g_APastedCodeMustBeOfThisSignIn()
    {
        foreach (var (make, good) in new (Func<string, string>, bool)[]
        {
            (s => $"  abc#{s}\n", true), (s => $"https://platform.claude.com/oauth/code/callback?code=abc&state={s}", true),
            (_ => "abc", false), (_ => "abc#other", false), (s => $"#{s}", false), (_ => "https://x.example/?code=abc&state=other", false), (_ => "", false),
        })
        {
            using var w = SignInWorld();
            var step = w.BeginClaude();
            var pasted = make(step.StateOf());
            w.Model.PasteCode(pasted);
            UiLoop.Until(() => w.Model.SignIn is SignIn.Done or SignIn.Failed, pasted);
            w.Quiet();
            Check.Equal(good, w.Model.SignIn is SignIn.Done, pasted);
            Check.Equal(false, step.Listens(), $"the port after {pasted}");
            if (!good) Check.Equal(("That code does not belong to this sign-in. Start again.", 0), (((SignIn.Failed)w.Model.SignIn!).Reason, w.Http.Requests.Count));
        }
    }

    public static async Task R6g_CancelFreesThePortAndAddsNothing()
    {
        using var w = SignInWorld();
        var step = w.BeginClaude();
        Check.True(step.Listens(), "it listens");
        w.Model.CancelSignIn();
        Check.Equal((null, false), (w.Model.SignIn, step.Listens()));
        // Cancelled when the last answer is on its way.
        var gate = new TaskCompletionSource<HttpResponseMessage>();
        w.Http.Answer = _ => gate.Task;
        step = w.BeginClaude();
        await step.Return($"code=a&state={step.StateOf()}");
        UiLoop.Until(() => w.Http.Requests.Count == 1, "token request");
        w.Model.CancelSignIn();
        gate.TrySetResult(FakeHttp.Json(Token("late", "late")));
        UiLoop.Settle();
        Check.Equal((null, 0, 0), (w.Model.SignIn, w.Model.Ai.Accounts.Count, w.Secrets.Kept.Count));
        // Nobody signs in for 15 minutes.
        step = w.BeginClaude();
        w.Pass(901);
        UiLoop.Until(() => w.Model.SignIn is SignIn.Failed, "time limit");
        Check.Equal(("The sign-in timed out.", false), (((SignIn.Failed)w.Model.SignIn!).Reason, step.Listens()));
    }

    public static async Task R6g_ASecondSignInReplacesTheFirst()
    {
        using var w = new World();
        // ChatGPT always needs port 1455, so the first one must free it at once.
        w.Model.BeginSignIn(Provider.Codex);
        var first = (SignIn.Waiting)w.Model.SignIn!;
        Check.True(first.Address.ToString().Contains("redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fauth%2Fcallback"), first.Address.ToString());
        w.Model.BeginSignIn(Provider.Codex);
        var second = w.Model.SignIn as SignIn.Waiting ?? throw new CheckException($"{w.Model.SignIn}");
        Check.Equal(HttpStatusCode.BadRequest, (await second.Return($"code=a&state={first.StateOf()}")).Status, "the first browser page");
        w.Http.Answer = r => Task.FromResult(r.Path.EndsWith("/token") ? FakeHttp.Json(JsonSerializer.Serialize(new
        {
            access_token = Jwt(new Dictionary<string, object> { ["exp"] = w.Now + 9000, ["https://api.openai.com/auth"] = new { chatgpt_account_id = "acct-9" } }),
            refresh_token = "r", id_token = Jwt(new { email = "sam@example.com" }),
        })) : FakeHttp.Json("{}"));
        await second.Return($"code=a&state={second.StateOf()}");
        UiLoop.Until(() => w.Model.SignIn is SignIn.Done, "end of the second one");
        w.Quiet();
        Check.Equal(("sam@example.com", "acct-9"), (w.Model.Ai.Accounts.Single().Label, w.Http.Requests.Last().Headers["ChatGPT-Account-Id"]));
        Check.True(w.Http.Requests[0].Body.StartsWith("grant_type=authorization_code&client_id=app_EMoamEEZ73f0CkXaXp7hrann&code=a&code_verifier="), w.Http.Requests[0].Body);
        // Another program has the port.
        var other = new System.Net.Sockets.TcpListener(IPAddress.Loopback, 1455);
        other.Start();
        try
        {
            w.Model.BeginSignIn(Provider.Codex);
            Check.Equal("Port 1455 is busy (Codex may be signing in). Close it and try again.", (w.Model.SignIn as SignIn.Failed)?.Reason);
        }
        finally { other.Stop(); }
    }

    public static void R6g_AnotherLoginNeverTakesThePlaceOfAnAccount()
    {
        using var w = SignInWorld();
        w.SaveAccounts(("a", Provider.Claude, "Personal", false));
        var before = w.Secrets.Kept["a"];
        var step = w.BeginClaude(renew: "a");
        w.Model.PasteCode($"abc#{step.StateOf()}");
        UiLoop.Until(() => w.Model.SignIn is SignIn.Done or SignIn.Failed, "end");
        Check.Equal("You signed in as jane@example.com, not the account Personal. Switch accounts in your browser, then try again.", (w.Model.SignIn as SignIn.Failed)?.Reason);
        Check.Equal((1, before), (w.Model.Ai.Accounts.Count, w.Secrets.Kept["a"]));
        // The right login: the account keeps its name.
        using var right = SignInWorld();
        right.SaveAccounts(("a", Provider.Claude, "Personal", false));
        File.WriteAllText(right.Data("ai.json"), File.ReadAllText(right.Data("ai.json")).Replace("identity-a", $"user-1/{World.Org}"));
        step = right.BeginClaude(renew: "a");
        right.Model.PasteCode($"abc#{step.StateOf()}");
        UiLoop.Until(() => right.Model.SignIn is SignIn.Done or SignIn.Failed, "end");
        right.Quiet();
        Check.Equal((new SignIn.Done("a"), "Personal", true), (right.Model.SignIn, right.Model.Account().Label, right.Secrets.Kept["a"].Contains("secret-access\"")));
    }

    public static void R6g_ASignInOnThisPcIsOfferedOnce()
    {
        using var w = SignInWorld();
        File.WriteAllText(w.Claude, w.ClaudeFile("cli", 8));
        w.Model.BeginSignIn(Provider.Claude);
        Check.Equal(new SignIn.Borrow(Provider.Claude, "claude"), w.Model.SignIn);
        // The user wants the browser: the same call goes on there.
        w.BeginClaude();
        w.Model.UseBorrowed(Provider.Claude);
        w.Quiet();
        w.BeginClaude();
        Check.Equal(1, w.Model.Ai.Accounts.Count, "borrowed already: no offer");
        w.Model.UseBorrowed(Provider.Codex);
        Check.Equal("Codex is not signed in on this PC.", (w.Model.SignIn as SignIn.Failed)?.Reason);
    }

    public static void R6g_ARefusedSignInSaysWhy()
    {
        foreach (var (answer, reason) in new (Func<HttpResponseMessage>, string)[]
        {
            (() => FakeHttp.Json("""{"error":"invalid_client","error_description":"Bad client"}""", 401), "The server answered 401: Bad client."),
            (() => FakeHttp.Json("""{"error":{"message":"Slow down"}}""", 429), "The provider is limiting sign-ins right now (Slow down). Wait a minute, then try again."),
            (() => FakeHttp.Json("{}"), "The provider’s answer was missing the sign-in. Try again."),
            (() => throw new HttpRequestException("x"), "Sign-in failed: the provider is not reachable. Check your connection, then try again."),
        })
        {
            using var w = new World();
            w.Http.Answer = _ => Task.FromResult(answer());
            var step = w.BeginClaude();
            w.Model.PasteCode($"abc#{step.StateOf()}");
            UiLoop.Until(() => w.Model.SignIn is SignIn.Failed, reason);
            Check.Equal(reason, ((SignIn.Failed)w.Model.SignIn!).Reason);
        }
    }

    public static void R6g_ADeviceCodeWaitsAsTheServerAsks()
    {
        using var w = new World();
        var polls = new Queue<string>(["""{"error":"authorization_pending"}""", """{"error":"slow_down"}""", """{"access_token":"t","refresh_token":"r","org_id":"org-1","expires_in":900}"""]);
        w.Http.Answer = r => Task.FromResult(
            r.Path.EndsWith("/code") ? FakeHttp.Json("""{"device_code":"d","user_code":"ABCD-1234","verification_uri":"/console/device","verification_uri_complete":"http://evil.example/","interval":0}""")
            : r.Path.EndsWith("/token") ? polls.Dequeue() is var p && p.Contains("error") ? FakeHttp.Json(p, 400) : FakeHttp.Json(p)
            : r.Path.EndsWith("/user") ? FakeHttp.Json("""{"id":"u","email":"kim@example.com"}""") : FakeHttp.Json("""{"usage":{}}"""));
        w.Model.BeginSignIn(Provider.OpenCode);
        UiLoop.Until(() => w.Model.SignIn is SignIn.Code, "code");
        Check.Equal(new SignIn.Code(Provider.OpenCode, "ABCD-1234", new("https://opencode.ai/console/device")), w.Model.SignIn, "only an https page");
        void After(double seconds, int count)
        {
            UiLoop.Settle();
            w.Pass(seconds);
            UiLoop.Settle();
            Check.Equal(count, w.Http.Count("/token"), $"questions after {seconds} s more");
        }
        After(0.9, 0);
        After(0.2, 1);
        After(1, 2);
        After(5.7, 2);
        After(0.3, 3);
        UiLoop.Until(() => w.Model.SignIn is SignIn.Done, "end");
        w.Quiet();
        Check.Equal("kim@example.com", w.Model.Ai.Accounts.Single().Label);
    }
}
