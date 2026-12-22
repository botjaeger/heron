using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;

namespace Heron.Core;

/// <summary>A provider's answer: the status, the JSON body and two headers.</summary>
internal sealed record Answer(int Status, JsonObject Body, string? RetryAfter, string? Date)
{
    public bool Ok => Status is >= 200 and < 300;

    /// <summary>False when the answer was no JSON object: the login page of a hotel network also answers 200.</summary>
    public bool Readable { get; init; } = true;

    /// <summary>The "error" of an OAuth answer: a text, "error.code" or "code".</summary>
    public string? ErrorCode => Body["error"].Text() ?? Body.At("error", "code").Text() ?? Body["code"].Text();

    public string ErrorMessage =>
        Body.At("error", "message").Text() ?? Body["error_description"].Text() ?? ErrorCode ?? Body.At("error", "type").Text() ?? "";
}

/// <summary>The addresses, headers and fields of the three providers, as in AIProviders.swift. These are the only AI requests.</summary>
internal static class Requests
{
    public const string ClaudeClient = "9d1c250a-e61b-44d9-88ed-5944d1962f5e";
    public const string ClaudeAuthorize = "https://claude.ai/oauth/authorize";
    public const string ClaudeToken = "https://platform.claude.com/v1/oauth/token";
    public const string ClaudeScopes = "user:profile user:inference";
    public const string ClaudeProfileScope = "user:profile";
    private const string ClaudeUsageUrl = "https://api.anthropic.com/api/oauth/usage";

    public const string CodexClient = "app_EMoamEEZ73f0CkXaXp7hrann";
    public const string CodexAuthorize = "https://auth.openai.com/oauth/authorize";
    public const string CodexToken = "https://auth.openai.com/oauth/token";
    public const string CodexScopes = "openid profile email offline_access";
    public const int CodexPort = 1455;
    public const string CodexCallback = "/auth/callback";
    private const string CodexCredits = "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits";

    public const string OpenCodeClient = "opencode-cli";
    public const string OpenCodeDevice = "https://opencode.ai/console/auth/device/code";
    public const string OpenCodeToken = "https://opencode.ai/console/auth/device/token";

    public static HttpRequestMessage Usage(Account a, Tokens t) => a.Provider switch
    {
        Provider.Claude => Claude(ClaudeUsageUrl, t),
        Provider.Codex => Codex("https://chatgpt.com/backend-api/wham/usage", a, t),
        _ => OpenCode("https://opencode.ai/zen/go/v1/usage", t, a.Extra("org_id"), "x-opencode-org-id"),
    };

    public static HttpRequestMessage ClaudeProfile(Tokens t) => Claude("https://api.anthropic.com/api/oauth/profile", t, claudeCode: false);
    public static HttpRequestMessage ClaudeGrants(Tokens t) => Claude(ClaudeUsageUrl + "?cedar_ember=1&skip_spend=1", t);

    /// <param name="organization">A GUID: it goes into the path.</param>
    public static HttpRequestMessage ClaudeClaim(Guid organization, string grant, string request, Tokens t) =>
        Claude($"https://api.anthropic.com/api/organizations/{organization}/reset_rate_limits", t,
            new { program = "cedar_ember", grant_id = grant, request_id = request });

    public static HttpRequestMessage CodexResets(Account a, Tokens t) => Codex(CodexCredits, a, t, resets: true);

    public static HttpRequestMessage CodexClaim(Account a, string credit, string request, Tokens t) =>
        Codex(CodexCredits + "/consume", a, t, resets: true, new { credit_id = credit, redeem_request_id = request });

    /// <summary>The provider counts these days in UTC.</summary>
    public static HttpRequestMessage CodexAnalytics(Account a, Tokens t, DateTimeOffset now) => Codex(
        "https://chatgpt.com/backend-api/wham/analytics/daily-workspace-usage-counts"
        + $"?start_date={now.UtcDateTime.AddDays(-29):yyyy-MM-dd}&end_date={now.UtcDateTime:yyyy-MM-dd}&group_by=day&workspace_user=true", a, t);

    public static HttpRequestMessage OpenCodeStatus(Account a, Tokens t) =>
        OpenCode("https://opencode.ai/console/api/go/status", t, a.Extra("org_id"), "x-org-id");

    public static HttpRequestMessage OpenCodeUser(Tokens t, string organization) =>
        OpenCode("https://opencode.ai/console/api/user", t, organization, "x-org-id");

    private static HttpRequestMessage Claude(string url, Tokens t, object? body = null, bool claudeCode = true)
    {
        var r = Request(url, t, body);
        r.Headers.TryAddWithoutValidation("anthropic-beta", "oauth-2025-04-20");
        if (!claudeCode) return r;
        // Anthropic refuses an unknown client for limit resets, so Heron names itself as Claude Code does.
        r.Headers.TryAddWithoutValidation("User-Agent", "claude-cli/2.1.294 (external, cli)");
        // .NET keeps this header with a content, also when there is nothing to send.
        r.Content ??= new ByteArrayContent([]) { Headers = { ContentType = new("application/json") } };
        return r;
    }

    private static HttpRequestMessage Codex(string url, Account a, Tokens t, bool resets = false, object? body = null)
    {
        var r = Request(url, t, body);
        r.Headers.TryAddWithoutValidation("User-Agent", "Heron");
        if (a.Extra("chatgpt_account_id") is { } id) r.Headers.TryAddWithoutValidation("ChatGPT-Account-Id", id);
        if (!resets) return r;
        r.Headers.TryAddWithoutValidation("OpenAI-Beta", "codex-1");
        r.Headers.TryAddWithoutValidation("originator", "Codex Desktop");
        return r;
    }

    private static HttpRequestMessage OpenCode(string url, Tokens t, string? organization, string header)
    {
        var r = Request(url, t, null);
        if (organization is not null) r.Headers.TryAddWithoutValidation(header, organization);
        return r;
    }

    private static HttpRequestMessage Request(string url, Tokens t, object? body)
    {
        var r = new HttpRequestMessage(body is null ? HttpMethod.Get : HttpMethod.Post, url);
        r.Headers.TryAddWithoutValidation("Authorization", $"Bearer {t.Access.Trim()}");
        r.Headers.Accept.Add(new("application/json"));
        if (body is not null) r.Content = JsonBody(body);
        return r;
    }

    public static HttpRequestMessage PostJson(string url, object body) => Post(url, JsonBody(body));

    public static HttpRequestMessage PostForm(string url, params (string Name, string Value)[] fields) =>
        Post(url, new FormUrlEncodedContent(fields.Select(f => KeyValuePair.Create(f.Name, f.Value))));

    private static HttpRequestMessage Post(string url, HttpContent content)
    {
        var r = new HttpRequestMessage(HttpMethod.Post, url) { Content = content };
        r.Headers.Accept.Add(new("application/json"));
        return r;
    }

    private static StringContent JsonBody(object body) =>
        new(System.Text.Json.JsonSerializer.Serialize(body), Encoding.UTF8, new MediaTypeHeaderValue("application/json"));

    /// <summary>The tokens of a sign-in or a renewal; null when the answer has none.</summary>
    public static Tokens? TokensOf(Provider provider, JsonObject body, double now)
    {
        if (body["access_token"].Text() is not { Length: > 0 } access) return null;
        var end = now + body["expires_in"].Number();
        if (provider == Provider.Codex && Json.Claims(access)["exp"].Number() is { } exp) end = exp;
        return new(access, body["refresh_token"].Text(), end);
    }

    public static string? CodexAccount(string accessToken) =>
        Json.Claims(accessToken).At("https://api.openai.com/auth", "chatgpt_account_id").Text();
}

/// <summary>Sends the requests, each with its own time limit.</summary>
internal sealed class Http(HttpMessageHandler handler, TimeProvider time) : IDisposable
{
    private readonly HttpClient _client = new(handler, disposeHandler: false)
    {
        Timeout = Timeout.InfiniteTimeSpan,
        MaxResponseContentBufferSize = 8 * 1024 * 1024,
    };

    /// <summary>Null when there is no answer (offline, or too late). A cancelled caller gets its exception.</summary>
    public async Task<Answer?> Send(HttpRequestMessage request, CancellationToken stop)
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(request.Method == HttpMethod.Post ? 25 : 10), time);
        using var both = CancellationTokenSource.CreateLinkedTokenSource(stop, limit.Token);
        try
        {
            using (request)
            using (var r = await _client.SendAsync(request, both.Token))
            {
                var body = Json.ObjectOrNull(await r.Content.ReadAsByteArrayAsync(both.Token));
                return new((int)r.StatusCode, body ?? [], Header(r, "Retry-After"), Header(r, "Date")) { Readable = body is not null };
            }
        }
        catch (Exception e) when (e is HttpRequestException or IOException || e is OperationCanceledException && !stop.IsCancellationRequested)
        {
            return null;
        }
    }

    private static string? Header(HttpResponseMessage r, string name) =>
        r.Headers.NonValidated.TryGetValues(name, out var values) ? values.ToString() : null;

    public void Dispose() => _client.Dispose();
}
