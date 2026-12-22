using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Web;

namespace Heron.Core;

/// <summary>A sign-in that ended, with the text for the user.</summary>
internal sealed class SignInException(string reason) : Exception(reason);

/// <summary>
/// Signs an account in, or again (AISignInFlow.swift). Claude and ChatGPT: the browser, with the answer on
/// this PC or a pasted code. OpenCode: a code that the user types on its page. Runs on the UI context.
/// </summary>
internal sealed class SignInFlow(AiService service, Http http, Borrowed borrowed, TimeProvider time, Action<Uri> openBrowser) : IDisposable
{
    private const string WrongCode = "That code does not belong to this sign-in. Start again.";
    private const string TimedOut = "The sign-in timed out.";

    private CancellationTokenSource? _running;
    private Loopback? _server;

    public SignIn? Step { get; private set; }
    public event Action? Changed;

    private void Show(SignIn? step) { Step = step; Changed?.Invoke(); }

    public void Begin(Provider provider, string? renewId)
    {
        var offered = Step is SignIn.Borrow b && b.Provider == provider;
        Stop();
        var renewing = renewId is null ? null : service.Find(renewId);
        if (renewing is { Borrowed: true }) { RenewBorrowed(renewing); return; }
        // The first time Heron offers the sign-in that is on this PC. To begin again goes on in the browser.
        if (renewing is null && !offered && borrowed.Read(provider) is not null && !service.Accounts.Any(a => a.Borrowed && a.Provider == provider))
        {
            Show(new SignIn.Borrow(provider, provider == Provider.Claude ? "claude" : "codex"));
            return;
        }
        _running = new();
        _ = Run(renewing?.Provider ?? provider, renewing, _running.Token);
    }

    private async Task Run(Provider provider, Account? renewing, CancellationToken stop)
    {
        try
        {
            var (account, tokens) = provider switch
            {
                Provider.Claude => await Claude(stop),
                Provider.Codex => await Codex(stop),
                _ => await OpenCode(stop),
            };
            // Cancelled when the last answer was on its way: add nothing.
            stop.ThrowIfCancellationRequested();
            if (renewing is not null && service.Find(renewing.Id) is { } current)
            {
                if (Mismatch(current, account) is { } problem) throw new SignInException(problem);
                service.RenewSignIn(current.Id, account, tokens);
                Show(new SignIn.Done(current.Id));
                return;
            }
            Show(new SignIn.Done(service.Add(account, tokens)));
        }
        catch (OperationCanceledException) { }
        catch (SignInException e) { if (!stop.IsCancellationRequested) Show(new SignIn.Failed(provider, e.Message)); }
        catch (TimeoutException) { if (!stop.IsCancellationRequested) Show(new SignIn.Failed(provider, TimedOut)); }
        finally { if (!stop.IsCancellationRequested) CloseServer(); }
    }

    /// <summary>Adds the sign-in of Claude Code or Codex. Heron only reads it.</summary>
    public void UseBorrowed(Provider provider)
    {
        Stop();
        if (provider == Provider.OpenCode) { Show(new SignIn.Failed(provider, "OpenCode signs in with a device code.")); return; }
        if (borrowed.Read(provider) is null) { Show(new SignIn.Failed(provider, $"{provider.Tool()} is not signed in on this PC.")); return; }
        var extras = new Dictionary<string, string> { ["identity"] = $"borrowed:{provider.Key()}" };
        if (provider == Provider.Codex) extras["chatgpt_account_id"] = borrowed.Codex()?.Account ?? "";
        Show(new SignIn.Done(service.Add(new(NewId(), provider, provider.Tool(), true, extras), null)));
    }

    private void RenewBorrowed(Account account)
    {
        var tool = account.Provider.Tool();
        if (borrowed.Read(account.Provider) is not { } t)
            Show(new SignIn.Failed(account.Provider, $"{tool} is not signed in on this PC."));
        else if (t.ExpiresAt <= Text.Seconds(time.GetUtcNow()))
            Show(new SignIn.Failed(account.Provider, $"{tool}’s own sign-in has expired. Open {tool} to renew it, then try again."));
        else
        {
            service.RenewSignIn(account.Id, account, null);
            Show(new SignIn.Done(account.Id));
        }
    }

    /// <summary>Another login never takes the place of the account. Null when it is the same one.</summary>
    private static string? Mismatch(Account account, Account signedIn)
    {
        // The name that a login gets when the profile did not read.
        var unnamed = $"{account.Provider.Name()} Account";
        if (account.Extra("identity") is not { } was || was.Contains(unnamed)) return null;
        if (signedIn.Extra("identity") is not { } now || now == was) return null;
        return now.Contains(unnamed)
            ? $"{account.Provider.Name()} did not say which account signed in. Try again."
            : $"You signed in as {signedIn.Label}, not the account {account.Label}. Switch accounts in your browser, then try again.";
    }

    public void Paste(string text)
    {
        if (_server is not { } server || Step is not SignIn.Waiting waiting) return;
        if (server.Accept(text)) return;
        Stop();
        Show(new SignIn.Failed(waiting.Provider, WrongCode));
    }

    public void Cancel()
    {
        Stop();
        Show(null);
    }

    public void Dispose()
    {
        Changed = null;
        Stop();
    }

    /// <summary>Ends the sign-in and frees its port at once: the next one can need the same port.</summary>
    private void Stop()
    {
        _running?.Cancel();
        _running = null;
        CloseServer();
        Step = null;
    }

    private void CloseServer()
    {
        _server?.Dispose();
        _server = null;
    }

    // MARK: Flows

    private static string NewId() => Guid.NewGuid().ToString();
    private static string RandomText() => System.Buffers.Text.Base64Url.EncodeToString(RandomNumberGenerator.GetBytes(32));

    /// <summary>Opens the browser and waits for the code: from the browser, or pasted.</summary>
    private async Task<(string Code, string Verifier, Loopback Server)> Browser(
        Provider provider, int port, string path, string authorize, string client, string scope, string extra, CancellationToken stop)
    {
        Loopback server;
        try { server = _server = new(port, path, RandomText()); }
        catch (SocketException) { throw new SignInException($"Port {port} is busy (Codex may be signing in). Close it and try again."); }
        var verifier = RandomText();
        var challenge = System.Buffers.Text.Base64Url.EncodeToString(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)));
        var address = new Uri($"{authorize}?client_id={client}&response_type=code&redirect_uri={Uri.EscapeDataString(server.Redirect)}"
            + $"&scope={Uri.EscapeDataString(scope)}&code_challenge={challenge}&code_challenge_method=S256&state={server.State}{extra}");
        Show(new SignIn.Waiting(provider, address, CanPasteCode: true));
        openBrowser(address);
        return (await server.Code.WaitAsync(TimeSpan.FromMinutes(15), time, stop), verifier, server);
    }

    private static SignInException Refused(Answer? answer)
    {
        if (answer is null) return new("Sign-in failed: the provider is not reachable. Check your connection, then try again.");
        if (answer.Ok) return new("The provider’s answer was missing the sign-in. Try again.");
        var said = answer.ErrorMessage is { Length: > 200 } text ? text[..200] : answer.ErrorMessage;
        return new(answer.Status == 429
            ? $"The provider is limiting sign-ins right now{(said == "" ? "" : $" ({said})")}. Wait a minute, then try again."
            : $"The server answered {answer.Status}{(said == "" ? "" : $": {said}")}.");
    }

    private Tokens TokensOf(Provider provider, Answer? answer) =>
        answer is { Ok: true } && Requests.TokensOf(provider, answer.Body, Text.Seconds(time.GetUtcNow())) is { } t ? t : throw Refused(answer);

    private async Task<(Account, Tokens)> Claude(CancellationToken stop)
    {
        var (code, verifier, server) = await Browser(
            Provider.Claude, 0, "/callback", Requests.ClaudeAuthorize, Requests.ClaudeClient, Requests.ClaudeScopes, "&code=true", stop);
        var tokens = TokensOf(Provider.Claude, await http.Send(Requests.PostJson(Requests.ClaudeToken, new
        {
            grant_type = "authorization_code", client_id = Requests.ClaudeClient, code, state = server.State,
            redirect_uri = server.Redirect, code_verifier = verifier,
        }), stop));
        // The profile names the account. The sign-in is good also when this read fails.
        var profile = (await http.Send(Requests.ClaudeProfile(tokens), stop))?.Body;
        var email = profile.At("account", "email").Text() ?? profile.At("email").Text() ?? "Claude Account";
        var org = profile.At("organization", "uuid").Text() ?? "";
        return (new(NewId(), Provider.Claude, email, false, new Dictionary<string, string>
        {
            ["identity"] = $"{profile.At("account", "uuid").Text() ?? email}/{org}",
            ["org_uuid"] = Guid.TryParse(org, out _) ? org : "",
        }), tokens);
    }

    private async Task<(Account, Tokens)> Codex(CancellationToken stop)
    {
        var (code, verifier, server) = await Browser(
            Provider.Codex, Requests.CodexPort, Requests.CodexCallback, Requests.CodexAuthorize, Requests.CodexClient, Requests.CodexScopes,
            "&id_token_add_organizations=true&codex_cli_simplified_flow=true&originator=pi", stop);
        var answer = await http.Send(Requests.PostForm(Requests.CodexToken,
            ("grant_type", "authorization_code"), ("client_id", Requests.CodexClient), ("code", code),
            ("code_verifier", verifier), ("redirect_uri", server.Redirect)), stop);
        var tokens = TokensOf(Provider.Codex, answer);
        var id = Requests.CodexAccount(tokens.Access) ?? "";
        var email = Json.Claims(answer!.Body["id_token"].Text() ?? "")["email"].Text() ?? "ChatGPT Account";
        return (new(NewId(), Provider.Codex, email, false,
            new Dictionary<string, string> { ["identity"] = $"{id}/{email}", ["chatgpt_account_id"] = id }), tokens);
    }

    private async Task<(Account, Tokens)> OpenCode(CancellationToken stop)
    {
        var begun = await http.Send(Requests.PostForm(Requests.OpenCodeDevice, ("client_id", Requests.OpenCodeClient), ("supports_org_scope", "true")), stop);
        if (begun is not { Ok: true } || begun.Body["device_code"].Text() is not { } device || begun.Body["user_code"].Text() is not { } user
            || (Page(begun, "verification_uri_complete") ?? Page(begun, "verification_uri")) is not { } page) throw Refused(begun);
        stop.ThrowIfCancellationRequested();
        Show(new SignIn.Code(Provider.OpenCode, user, page));
        openBrowser(page);
        // From one second to a minute between two questions, and an hour in all, whatever the server says.
        static double Pause(double seconds) => Math.Clamp(seconds, 1, 60);
        var pause = Pause(begun.Body["interval"].Number() ?? 5);
        var end = time.GetUtcNow().AddSeconds(Math.Min(3600, begun.Body["expires_in"].Number() ?? 900));
        while (time.GetUtcNow() < end)
        {
            await Task.Delay(TimeSpan.FromSeconds(pause), time, stop);
            var answer = await http.Send(Requests.PostForm(Requests.OpenCodeToken, ("client_id", Requests.OpenCodeClient),
                ("device_code", device), ("grant_type", "urn:ietf:params:oauth:grant-type:device_code")), stop);
            if (answer is null) continue;
            if (Requests.TokensOf(Provider.OpenCode, answer.Body, Text.Seconds(time.GetUtcNow())) is { } tokens)
            {
                if (answer.Body["org_id"].Text() is not { } org) throw Refused(answer);
                var profile = (await http.Send(Requests.OpenCodeUser(tokens, org), stop))?.Body;
                var email = profile.At("email").Text() ?? "OpenCode Account";
                return (new(NewId(), Provider.OpenCode, email, false, new Dictionary<string, string>
                {
                    ["identity"] = $"opencode:{profile.At("id").Text() ?? email}:{org}", ["org_id"] = org,
                }), tokens);
            }
            switch (answer.ErrorCode)
            {
                case "authorization_pending": break;
                case "slow_down": pause = Pause(pause + 5); break;
                case "expired_token": throw new SignInException(TimedOut);
                case "access_denied": throw new SignInException("Sign-in was refused (access_denied).");
                default: if (answer.Status is >= 400 and < 500) throw Refused(answer); break;
            }
        }
        throw new SignInException(TimedOut);
    }

    private static Uri? Page(Answer answer, string field) =>
        answer.Body[field].Text() is { } text && Uri.TryCreate(new Uri(Requests.OpenCodeDevice), text, out var page) && page.Scheme == "https" ? page : null;
}

/// <summary>Takes the answer of the browser on 127.0.0.1, for this PC only.</summary>
internal sealed class Loopback : IDisposable
{
    private readonly TcpListener _listener;
    private readonly string _path;
    private readonly CancellationTokenSource _stop = new();
    private readonly TaskCompletionSource<string> _code = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public string State { get; }
    public string Redirect { get; }
    public Task<string> Code => _code.Task;

    /// <param name="port">0 takes a free one. ChatGPT needs 1455.</param>
    public Loopback(int port, string path, string state)
    {
        (_path, State) = (path, state);
        _listener = new(IPAddress.Loopback, port);
        // On Windows another program can take the same port without this.
        if (OperatingSystem.IsWindows()) _listener.ExclusiveAddressUse = true;
        _listener.Start();
        Redirect = $"http://localhost:{((IPEndPoint)_listener.LocalEndpoint).Port}{path}";
        _ = Task.Run(Listen);
    }

    /// <summary>A pasted code: the whole address, or "code#state". False when it is not of this sign-in.</summary>
    public bool Accept(string pasted)
    {
        pasted = pasted.Trim();
        string? code, state;
        if (Uri.TryCreate(pasted, UriKind.Absolute, out var address) && address.Host != "")
        {
            var query = HttpUtility.ParseQueryString(address.Query);
            (code, state) = (query["code"], query["state"]);
        }
        else
        {
            var parts = pasted.Split('#', 2);
            (code, state) = (parts[0], parts.ElementAtOrDefault(1));
        }
        if (string.IsNullOrEmpty(code) || state != State) return false;
        _code.TrySetResult(code);
        return true;
    }

    private async Task Listen()
    {
        try
        {
            while (true) _ = Answer(await _listener.AcceptTcpClientAsync(_stop.Token));
        }
        catch (Exception e) when (e is OperationCanceledException or SocketException or ObjectDisposedException or InvalidOperationException) { }
    }

    private async Task Answer(TcpClient client)
    {
        using (client)
        {
            try
            {
                using var limit = CancellationTokenSource.CreateLinkedTokenSource(_stop.Token);
                limit.CancelAfter(TimeSpan.FromSeconds(10));
                var stream = client.GetStream();
                var request = new byte[16 * 1024];
                var length = 0;
                while (length < request.Length && !request.AsSpan(0, length).Contains((byte)'\n'))
                {
                    var read = await stream.ReadAsync(request.AsMemory(length), limit.Token);
                    if (read == 0) break;
                    length += read;
                }
                var (status, text, finish) = Reply(Encoding.ASCII.GetString(request, 0, length).Split('\r', '\n')[0]);
                var page = $"<!doctype html><meta charset=utf-8><title>Heron</title><body style=\"font:15px 'Segoe UI',sans-serif;padding:40px\">{text}</body>";
                var head = $"HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {Encoding.UTF8.GetByteCount(page)}\r\nConnection: close\r\n\r\n";
                await stream.WriteAsync(Encoding.UTF8.GetBytes(head + page), limit.Token);
                // After the page: the end of the sign-in closes this connection too.
                finish?.Invoke();
            }
            catch (Exception e) when (e is IOException or OperationCanceledException or SocketException or ObjectDisposedException) { }
        }
    }

    private (string Status, string Text, Action? Finish) Reply(string line)
    {
        const string bad = "400 Bad Request", ok = "200 OK";
        var parts = line.Split(' ');
        if (parts.Length < 2 || parts[0] != "GET" || !Uri.TryCreate("http://localhost" + parts[1], UriKind.Absolute, out var address) || address.AbsolutePath != _path)
            return (bad, "Heron could not read this sign-in.", null);
        var query = HttpUtility.ParseQueryString(address.Query);
        // The state first: a page that is not of this sign-in can never end it, also not with an error.
        if (query["state"] != State) return (bad, "This sign-in does not match. Start it again from Heron.", null);
        if (query["error"] is { } error)
            return (ok, "Sign-in was cancelled.", () => _code.TrySetException(new SignInException($"Sign-in was refused ({(error.Length > 100 ? error[..100] : error)}).")));
        return query["code"] is { Length: > 0 } code
            ? (ok, "Sign-in complete. You may close this page.", () => _code.TrySetResult(code)) : (bad, "Heron could not read this sign-in.", null);
    }

    public void Dispose()
    {
        _stop.Cancel();
        _listener.Dispose();
        _code.TrySetCanceled();
        // Nobody waits any more when an error came after the end.
        _ = _code.Task.Exception;
    }
}
