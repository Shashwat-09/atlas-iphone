import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AtlasKit

/// Signing in with ChatGPT and its answers while the laptop is off. Everything runs against FakeOpenAI.
final class ChatGPTTests: XCTestCase {
    /// Inside the made-up token's hour.
    static let now = Date(timeIntervalSince1970: 1_790_001_000)
    static let scopes = "chatgpt.tokens.use.direct email offline_access openid profile resource.invoke"

    // MARK: Helpers

    func fields(_ url: URL?) throws -> [String: String] {
        let u = try XCTUnwrap(url).absoluteString
        let cut = try XCTUnwrap(u.firstIndex(of: "?"))
        XCTAssertEqual(String(u[..<cut]), "https://auth.openai.com/api/accounts/authorize")
        return try XCTUnwrap(ChatGPTCallback.query(String(u[u.index(after: cut)...])))
    }

    /// Three different "random" values, so state, nonce and verifier can be told apart.
    func counted() -> (Int) -> Data {
        var n: UInt8 = 0
        return { count in
            n += 1
            return Data(repeating: n, count: count)
        }
    }

    func attempt(clientId: String? = nil, hint: String? = nil, askAgain: Bool = false) -> ChatGPTAttempt {
        return ChatGPTAttempt(clientId: clientId, hostId: "urn:uuid:host-1", port: 50123, idTokenHint: hint,
                              askAgain: askAgain, random: counted())
    }

    func get(_ target: String) -> Data {
        return Data(("GET " + target + " HTTP/1.1\r\nHost: 127.0.0.1:50123\r\n\r\n").utf8)
    }

    func tokens(_ access: String, refresh: String?, id: String? = nil, scope: String? = scopes) -> String {
        var o: [String: Any] = ["access_token": access, "expires_in": 3600, "token_type": "Bearer"]
        if let r = refresh { o["refresh_token"] = r }
        if let i = id { o["id_token"] = i }
        if let s = scope { o["scope"] = s }
        return JSON.encodeString(o) ?? ""
    }

    /// Sam, signed in, with the access token good for `left` seconds.
    func sam(left: Double = 3000) -> ChatGPTRecord {
        var r = ChatGPTRecord()
        r.hostId = "urn:uuid:host-1"
        r.clientId = "oaiapp_test1"
        r.subject = "user-sam"
        r.email = "sam@example.com"
        r.idToken = "id-old"
        r.accessToken = "access-1"
        r.refreshToken = "refresh-1"
        r.expiresAt = ChatGPTTests.now.timeIntervalSince1970 + left
        r.scopes = ChatGPTTests.scopes.components(separatedBy: " ")
        return r
    }

    func session(_ record: ChatGPTRecord, _ net: FakeOpenAI, _ kept: KeptBox = KeptBox(),
                 now: Date = ChatGPTTests.now) -> ChatGPTSession {
        return ChatGPTSession(record: record, net: net, check: { _, _, _ in true }, now: { now },
                              keep: { kept.add($0) })
    }

    func delta(_ t: String) -> String {
        return "data: " + (JSON.encodeString(["type": "response.output_text.delta", "delta": t]) ?? "")
    }

    let done = "data: {\"type\":\"response.completed\",\"response\":{}}"

    @MainActor
    func ask(_ s: ChatGPTSession, _ net: FakeOpenAI) async throws -> String {
        var got = ""
        let text = try await ChatGPTAnswers.ask(session: s, net: net, instructions: "sys",
                                                history: [(user: "hi", atlas: "hello")], question: "now?",
                                                retryAfter: 0) { got += $0 }
        XCTAssertEqual(text, got)
        return text
    }

    @MainActor
    func failure(_ s: ChatGPTSession, _ net: FakeOpenAI) async -> ChatGPTFailure? {
        do {
            _ = try await ask(s, net)
            return nil
        } catch {
            return error as? ChatGPTFailure
        }
    }

    // MARK: The sign-in link

    func testAuthorizeLinkFirstTime() throws {
        let a = attempt()
        XCTAssertTrue(a.firstTime)
        let f = try fields(a.authorizeURL)
        XCTAssertEqual(f["client_id"], "dynamic_agent_client")
        XCTAssertEqual(f["agent_name_hint"], "Atlas")
        XCTAssertEqual(f["ext_agent_host_id"], "urn:uuid:host-1")
        XCTAssertEqual(f["response_type"], "code")
        XCTAssertEqual(f["redirect_uri"], "http://127.0.0.1:50123/auth/callback")
        XCTAssertEqual(f["scope"], "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
        XCTAssertEqual(f["resource"], "https://api.openai.com/v1")
        XCTAssertEqual(f["state"], DeviceKeyMath.base64url(Data(repeating: 1, count: 32)))
        XCTAssertEqual(f["nonce"], DeviceKeyMath.base64url(Data(repeating: 2, count: 32)))
        XCTAssertEqual(f["code_challenge_method"], "S256")
        XCTAssertEqual(f["code_challenge"], ChatGPT.challenge(for: a.verifier))
        XCTAssertNil(f["id_token_hint"])
        XCTAssertNil(f["prompt"])
        XCTAssertEqual(f.count, 11)
        XCTAssertFalse(try XCTUnwrap(a.authorizeURL).absoluteString.contains(a.verifier))
    }

    func testAuthorizeLinkLater() throws {
        let f = try fields(attempt(clientId: "oaiapp_test1", hint: "id-old").authorizeURL)
        XCTAssertEqual(f["client_id"], "oaiapp_test1")
        XCTAssertNil(f["agent_name_hint"])
        XCTAssertEqual(f["id_token_hint"], "id-old")
        XCTAssertEqual(f["ext_agent_host_id"], "urn:uuid:host-1")
        XCTAssertNil(f["prompt"])
        // The plan wasn't allowed last time: OpenAI shows its permission page again.
        XCTAssertEqual(try fields(attempt(clientId: "oaiapp_test1", askAgain: true).authorizeURL)["prompt"], "consent")
    }

    func testPKCEAndRandom() {
        // RFC 7636, appendix B.
        XCTAssertEqual(ChatGPT.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let a = ChatGPTAttempt(clientId: nil, hostId: "h", port: 1)
        let b = ChatGPTAttempt(clientId: nil, hostId: "h", port: 1)
        XCTAssertEqual(Set([a.state, a.nonce, a.verifier, b.state, b.nonce, b.verifier]).count, 6)
        XCTAssertEqual(DeviceKeyMath.fromBase64url(a.verifier)?.count, 32)
    }

    // MARK: The callback

    func testCallbackWithCode() {
        let a = attempt()
        let r = ChatGPTCallback.answer(get("/auth/callback?code=ab%2Bc&scope=openid+email&state=\(a.state)&client_id=oaiapp_new"),
                                       attempt: a)
        XCTAssertEqual(r.outcome, .code("ab+c", clientId: "oaiapp_new"))
        let page = String(decoding: r.http, as: UTF8.self)
        XCTAssertTrue(page.hasPrefix("HTTP/1.1 200 OK\r\n"))
        XCTAssertTrue(page.contains("You're signed in. Go back to Atlas."))
        XCTAssertFalse(page.contains("ab+c"))
    }

    func testCallbackIgnoresWrongStateAndOtherRequests() {
        let a = attempt()
        for target in ["/auth/callback?code=x&state=wrong&client_id=oaiapp_new", "/auth/callback?code=x",
                       "/auth/callback", "/", "/favicon.ico", "/callback?code=x&state=\(a.state)",
                       "/auth/callback?code=x&state=\(a.state)&state=\(a.state)"] {
            let r = ChatGPTCallback.answer(get(target), attempt: a)
            XCTAssertNil(r.outcome, target)
            XCTAssertTrue(String(decoding: r.http, as: UTF8.self).hasPrefix("HTTP/1.1 404"), target)
        }
        let good = "/auth/callback?code=x&state=\(a.state)&client_id=oaiapp_new"
        XCTAssertNil(ChatGPTCallback.answer(Data(("POST " + good + " HTTP/1.1\r\n\r\n").utf8), attempt: a).outcome)
        XCTAssertNil(ChatGPTCallback.answer(get(good), attempt: nil).outcome)
        // The honest one still counts after all of those.
        XCTAssertNotNil(ChatGPTCallback.answer(get(good), attempt: a).outcome)
        XCTAssertFalse(ChatGPTCallback.complete(Data("GET / HTTP/1.1\r\nHost: x\r\n".utf8)))
        XCTAssertTrue(ChatGPTCallback.complete(get("/")))
    }

    func testCallbackErrorsAndClientIds() {
        let first = attempt()
        func out(_ a: ChatGPTAttempt, _ rest: String) -> ChatGPTCallback.Outcome? {
            return ChatGPTCallback.answer(get("/auth/callback?state=\(a.state)&" + rest), attempt: a).outcome
        }
        XCTAssertEqual(out(first, "error=access_denied"), .failed(.declined))
        XCTAssertEqual(out(first, "error=server_error"), .failed(.refused))
        XCTAssertEqual(out(first, "code=x"), .failed(.wrongClient))
        XCTAssertEqual(out(first, "code=x&client_id=dynamic_agent_client"), .failed(.wrongClient))
        let later = attempt(clientId: "oaiapp_test1")
        XCTAssertEqual(out(later, "code=x"), .code("x", clientId: "oaiapp_test1"))
        XCTAssertEqual(out(later, "code=x&client_id=oaiapp_test1"), .code("x", clientId: "oaiapp_test1"))
        XCTAssertEqual(out(later, "code=x&client_id=oaiapp_other"), .failed(.wrongClient))
    }

    // MARK: The ID token

    func identity(clientId: String = "oaiapp_test1", nonce: String = "nonce-1", at: Date = ChatGPTTests.now,
                  token: String = MadeUpKey.token, keys: Data = MadeUpKey.jwks) -> ChatGPTIdentity? {
        return ChatGPTIdToken.identity(token, keys: ChatGPTKey.list(keys), clientId: clientId, nonce: nonce, now: at,
                                       signature: PlainRSA.check)
    }

    func testIdTokenChecks() throws {
        XCTAssertEqual(identity(), ChatGPTIdentity(subject: "user-sam", email: "sam@example.com"))
        XCTAssertNil(identity(nonce: "nonce-2"))
        XCTAssertNil(identity(nonce: ""))
        XCTAssertNil(identity(clientId: "oaiapp_other"))
        XCTAssertNil(identity(at: Date(timeIntervalSince1970: 1_790_003_600 + 61)))
        XCTAssertNotNil(identity(at: Date(timeIntervalSince1970: 1_790_003_600 + 30)))
        XCTAssertNil(identity(keys: Data("{\"keys\":[]}".utf8)))
        XCTAssertNil(identity(token: "a.b"))

        // Changed claims, or "no signature needed", don't pass.
        let parts = MadeUpKey.token.components(separatedBy: ".")
        let claims = try XCTUnwrap(DeviceKeyMath.fromBase64url(parts[1]).map { String(decoding: $0, as: UTF8.self) })
        let forged = DeviceKeyMath.base64url(Data(claims.replacingOccurrences(of: "user-sam", with: "user-max").utf8))
        XCTAssertNil(identity(token: [parts[0], forged, parts[2]].joined(separator: ".")))
        let none = DeviceKeyMath.base64url(Data("{\"alg\":\"none\",\"kid\":\"test-1\"}".utf8))
        XCTAssertNil(identity(token: [none, parts[1], parts[2]].joined(separator: ".")))
    }

    func testIdTokenIssuerAndAudienceList() {
        func made(_ change: [String: Any]) -> ChatGPTIdentity? {
            var c: [String: Any] = ["iss": "https://auth.openai.com", "aud": "oaiapp_test1", "sub": "user-sam",
                                    "nonce": "nonce-1", "exp": 1_790_003_600]
            for (k, v) in change { c[k] = v }
            let head = DeviceKeyMath.base64url(Data("{\"alg\":\"RS256\",\"kid\":\"test-1\"}".utf8))
            let body = DeviceKeyMath.base64url(JSON.encode(c) ?? Data())
            return ChatGPTIdToken.identity(head + "." + body + ".c2ln", keys: ChatGPTKey.list(MadeUpKey.jwks),
                                           clientId: "oaiapp_test1", nonce: "nonce-1", now: ChatGPTTests.now,
                                           signature: { _, _, _ in true })
        }
        XCTAssertNotNil(made([:]))
        XCTAssertNotNil(made(["aud": ["oaiapp_test1"]]))
        XCTAssertNil(made(["iss": "https://example.com"]))
        XCTAssertNil(made(["aud": ["oaiapp_other"]]))
        XCTAssertNil(made(["aud": ["oaiapp_test1", "x"]]))
        XCTAssertNil(made(["sub": ""]))
    }

    func testKeyForApple() throws {
        let key = try XCTUnwrap(ChatGPTKey.list(MadeUpKey.jwks).first)
        XCTAssertEqual(key.kid, "test-1")
        XCTAssertEqual(key.der, Data(base64Encoded: MadeUpKey.derBase64))
        #if canImport(Security)
        XCTAssertNotNil(ChatGPTIdToken.identity(MadeUpKey.token, keys: [key], clientId: "oaiapp_test1", nonce: "nonce-1",
                                                now: ChatGPTTests.now, signature: ChatGPTIdToken.systemCheck))
        #endif
    }

    func testEndpointsOnlyOnOpenAI() {
        XCTAssertNotNil(ChatGPTEndpoints.parse(Data(FakeOpenAI.config.utf8)))
        XCTAssertNil(ChatGPTEndpoints.parse(Data(FakeOpenAI.config.replacingOccurrences(
            of: "https://auth.openai.com/keys", with: "https://openai.com.example.com/keys").utf8)))
        XCTAssertNil(ChatGPTEndpoints.parse(Data(FakeOpenAI.config.replacingOccurrences(
            of: "\"issuer\":\"https://auth.openai.com\"", with: "\"issuer\":\"https://example.com\"").utf8)))
    }

    // MARK: Signing in, start to end

    /// An ID token for this try's own nonce (the signature is not looked at in these tests).
    func signedInToken(nonce: String, sub: String = "user-sam") -> String {
        let head = DeviceKeyMath.base64url(Data("{\"alg\":\"RS256\",\"kid\":\"test-1\"}".utf8))
        let c: [String: Any] = ["iss": "https://auth.openai.com", "aud": "oaiapp_test1", "sub": sub, "nonce": nonce,
                                "email": "sam@example.com", "exp": 1_790_003_600]
        return head + "." + DeviceKeyMath.base64url(JSON.encode(c) ?? Data()) + ".c2ln"
    }

    func testSignInKeepsEverything() async throws {
        let net = FakeOpenAI()
        let kept = KeptBox()
        let s = session(ChatGPTRecord(), net, kept)
        let a = await s.begin(port: 50123)
        XCTAssertTrue(a.firstTime)
        let host = try XCTUnwrap(kept.last?.hostId)
        XCTAssertNotNil(UUID(uuidString: host.replacingOccurrences(of: "urn:uuid:", with: "")))
        net.set("/api/accounts/oauth/token",
                .reply(200, tokens("access-1", refresh: "refresh-1", id: signedInToken(nonce: a.nonce))))
        let allowed = try await s.finish(a, code: "the-code", clientId: "oaiapp_test1")
        XCTAssertTrue(allowed)

        let form = try XCTUnwrap(net.asked("/api/accounts/oauth/token").first).form
        XCTAssertEqual(form, ["grant_type": "authorization_code", "client_id": "oaiapp_test1", "code": "the-code",
                              "code_verifier": a.verifier, "redirect_uri": "http://127.0.0.1:50123/auth/callback",
                              "resource": "https://api.openai.com/v1"])
        let r = try XCTUnwrap(kept.last)
        XCTAssertEqual([r.clientId, r.email, r.accessToken, r.refreshToken],
                       ["oaiapp_test1", "sam@example.com", "access-1", "refresh-1"])
        XCTAssertEqual(r.expiresAt, ChatGPTTests.now.timeIntervalSince1970 + 3600)
        XCTAssertTrue(ChatGPTStanding(r).canAnswer)
        XCTAssertEqual(try XCTUnwrap(ChatGPTRecord.decode(XCTUnwrap(r.encoded()))), r)
        // The next sign-in keeps the ids and gives the hint.
        let again = await s.begin(port: 50124)
        XCTAssertEqual(again.clientId, "oaiapp_test1")
        XCTAssertEqual(again.hostId, host)
        XCTAssertEqual(again.idTokenHint, r.idToken)
        XCTAssertNotEqual(again.state, a.state)
    }

    func testSignInWithoutThePlan() async throws {
        let net = FakeOpenAI()
        let s = session(ChatGPTRecord(), net)
        let a = await s.begin(port: 50123)
        net.set("/api/accounts/oauth/token", .reply(200, tokens("access-1", refresh: "refresh-1",
                                                                id: signedInToken(nonce: a.nonce), scope: "openid email")))
        let allowed = try await s.finish(a, code: "c", clientId: "oaiapp_test1")
        XCTAssertFalse(allowed)
        let st = ChatGPTStanding(await s.record)
        XCTAssertTrue(st.signedIn)
        XCTAssertFalse(st.planAllowed)
        XCTAssertFalse(st.canAnswer)
        let again = await s.begin(port: 50123)
        XCTAssertTrue(again.askAgain)
    }

    func testBadSignInsChangeNothing() async throws {
        let net = FakeOpenAI()
        let kept = KeptBox()
        let s = session(sam(), net, kept)
        func tried(_ answer: FakeOpenAI.Answer, _ a: ChatGPTAttempt) async -> ChatGPTSignInError? {
            net.set("/api/accounts/oauth/token", answer)
            do {
                try await s.finish(a, code: "c", clientId: "oaiapp_test1")
                return nil
            } catch {
                return error as? ChatGPTSignInError
            }
        }
        let a = await s.begin(port: 50123)
        let wrongNonce = await tried(.reply(200, tokens("x", refresh: "y", id: signedInToken(nonce: "other"))), a)
        XCTAssertEqual(wrongNonce, .notVerified)
        let other = await tried(.reply(200, tokens("x", refresh: "y", id: signedInToken(nonce: a.nonce, sub: "user-max"))), a)
        XCTAssertEqual(other, .otherAccount)
        let refused = await tried(.reply(400, "{\"error\":\"invalid_grant\"}"), a)
        XCTAssertEqual(refused, .codeRefused)
        let gone = await tried(.broken, a)
        XCTAssertEqual(gone, .unreachable)
        let after = await s.record
        XCTAssertEqual(after, sam())

        // OpenAI doesn't know the client id any more: the next try is a first one, on the same host id.
        let unknown = session(sam(), net)
        net.set("/api/accounts/oauth/token", .reply(401, "{\"error\":\"invalid_client\"}"))
        let old = await unknown.begin(port: 50123)
        do {
            try await unknown.finish(old, code: "c", clientId: "oaiapp_test1")
            XCTFail("invalid_client is not a sign-in")
        } catch {
            XCTAssertEqual(error as? ChatGPTSignInError, .codeRefused)
        }
        let next = await unknown.begin(port: 50123)
        XCTAssertTrue(next.firstTime)
        XCTAssertNil(next.idTokenHint)
        XCTAssertEqual(next.hostId, "urn:uuid:host-1")

        // Another account on purpose: starts as if for the first time.
        let fresh = await s.begin(port: 50123, another: true)
        XCTAssertTrue(fresh.firstTime)
        let ok = await tried(.reply(200, tokens("x", refresh: "y", id: signedInToken(nonce: fresh.nonce, sub: "user-max"))), fresh)
        XCTAssertNil(ok)
        XCTAssertEqual(kept.last?.subject, "user-max")
    }

    // MARK: Refresh

    func testRefreshRotatesOnceForTwoRequests() async throws {
        let net = FakeOpenAI()
        net.delay = 30_000_000
        net.set("/api/accounts/oauth/token", .reply(200, tokens("access-2", refresh: "refresh-2")),
                .reply(400, "{\"error\":\"refresh_token_reused\"}"))
        let kept = KeptBox()
        let s = session(sam(left: 200), net, kept)
        async let one = s.accessToken()
        async let two = s.accessToken()
        let both = try await [one, two]
        XCTAssertEqual(both, ["access-2", "access-2"])
        let asked = net.asked("/api/accounts/oauth/token")
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].form, ["grant_type": "refresh_token", "client_id": "oaiapp_test1",
                                       "refresh_token": "refresh-1", "resource": "https://api.openai.com/v1"])
        XCTAssertEqual(kept.last?.refreshToken, "refresh-2")
        XCTAssertEqual(kept.last?.accessToken, "access-2")
        XCTAssertEqual(kept.last?.planAllowed, true)
        // Two that were both told 401 for the old token don't refresh again either.
        let newer = try await s.accessToken(rejected: "access-1")
        XCTAssertEqual(newer, "access-2")
        XCTAssertEqual(net.asked("/api/accounts/oauth/token").count, 1)
    }

    func testRefreshOnlyWhenNearTheEnd() async throws {
        XCTAssertFalse(ChatGPTRefresh.due(expiresAt: ChatGPTTests.now.timeIntervalSince1970 + 301, now: ChatGPTTests.now))
        XCTAssertTrue(ChatGPTRefresh.due(expiresAt: ChatGPTTests.now.timeIntervalSince1970 + 299, now: ChatGPTTests.now))
        let net = FakeOpenAI()
        let t = try await session(sam(), net).accessToken()
        XCTAssertEqual(t, "access-1")
        XCTAssertEqual(net.asked("/api/accounts/oauth/token").count, 0)
    }

    func testStoppingAnAnswerDoesNotLoseTheNewToken() async throws {
        let net = FakeOpenAI()
        net.delay = 50_000_000
        net.set("/api/accounts/oauth/token", .reply(200, tokens("access-2", refresh: "refresh-2")))
        let kept = KeptBox()
        let s = session(sam(left: -10), net, kept)
        let t = Task { try await s.accessToken() }
        try await Task.sleep(nanoseconds: 10_000_000)
        t.cancel()
        _ = try? await t.value
        XCTAssertEqual(kept.last?.refreshToken, "refresh-2")
    }

    func testTerminalRefreshErrorSignsOut() async {
        for body in ["{\"error\":\"invalid_grant\"}", "{\"error\":{\"code\":\"refresh_token_reused\"}}"] {
            let net = FakeOpenAI()
            net.set("/api/accounts/oauth/token", .reply(400, body))
            let kept = KeptBox()
            let s = session(sam(left: -10), net, kept)
            let f = await failure(s, net)
            XCTAssertEqual(f, .signInAgain)
            let st = ChatGPTStanding(kept.last ?? sam())
            XCTAssertFalse(st.signedIn)
            XCTAssertTrue(st.signInAgain)
            XCTAssertNil(kept.last?.accessToken)
            XCTAssertNil(kept.last?.refreshToken)
            XCTAssertEqual(kept.last?.clientId, "oaiapp_test1")
            // It doesn't ask again on its own.
            _ = await failure(s, net)
            XCTAssertEqual(net.asked("/api/accounts/oauth/token").count, 1)
        }
    }

    func testNetworkErrorStaysSignedIn() async {
        for a in [FakeOpenAI.Answer.broken, .reply(503, "{}"), .reply(500, "{\"error\":\"invalid_grant\"}")] {
            let net = FakeOpenAI()
            net.set("/api/accounts/oauth/token", a)
            let s = session(sam(left: -10), net)
            let f = await failure(s, net)
            XCTAssertEqual(f, .unreachable)
            let r = await s.record
            XCTAssertEqual(r, sam(left: -10))
            XCTAssertTrue(ChatGPTStanding(r).canAnswer)
        }
        // With minutes left the old token still does.
        let net = FakeOpenAI()
        net.set("/api/accounts/oauth/token", .broken)
        let t = try? await session(sam(left: 120), net).accessToken()
        XCTAssertEqual(t, "access-1")
    }

    func testSignOut() async throws {
        let net = FakeOpenAI()
        let kept = KeptBox()
        var r = sam()
        r.welcomed = true
        let told = await session(r, net, kept).signOut()
        XCTAssertTrue(told)
        XCTAssertEqual(net.asked("/revoke").first?.form,
                       ["token": "refresh-1", "token_type_hint": "refresh_token", "client_id": "oaiapp_test1"])
        let k = try XCTUnwrap(kept.last)
        XCTAssertEqual([k.accessToken, k.refreshToken, k.idToken, k.email], [nil, nil, nil, nil])
        XCTAssertEqual(k.clientId, "oaiapp_test1")
        XCTAssertEqual(k.hostId, "urn:uuid:host-1")
        XCTAssertTrue(k.welcomed)

        // OpenAI can't be told: signed out here all the same.
        let off = FakeOpenAI()
        off.set("/revoke", .broken)
        let s = session(sam(), off)
        let untold = await s.signOut()
        XCTAssertFalse(untold)
        XCTAssertEqual(off.asked("/revoke").count, 2)
        let after = await s.record
        XCTAssertNil(after.refreshToken)
    }

    func testRecordNeverPrintsItsSecrets() {
        let r = sam()
        var dumped = ""
        dump(r, to: &dumped)
        for text in ["\(r)", String(describing: r), String(reflecting: r), dumped, "\(ChatGPTStanding(r).signedIn)"] {
            for secret in ["access-1", "refresh-1", "id-old", "sam@example.com"] {
                XCTAssertFalse(text.contains(secret))
            }
        }
        XCTAssertEqual(ChatGPTRecord.decode(Data("{\"hostId\":\"h\"}".utf8))?.hostId, "h")
    }

    // MARK: Models

    func testModels() async throws {
        let net = FakeOpenAI()
        let s = session(sam(), net)
        try await s.loadModels()
        try await s.loadModels()
        XCTAssertEqual(net.asked("/v1/models").count, 1)
        XCTAssertEqual(net.asked("/v1/models").first?.bearer, "Bearer access-1")
        var st = ChatGPTStanding(await s.record)
        XCTAssertEqual(st.models, [ChatGPTModel(slug: "gpt-a", name: "GPT A"), ChatGPTModel(slug: "gpt-b", name: "GPT B")])
        XCTAssertEqual(st.model?.slug, "gpt-a")
        await s.choose(model: "gpt-b")
        st = ChatGPTStanding(await s.record)
        XCTAssertEqual(st.model?.slug, "gpt-b")
        // A day later the list is asked for again; when that fails the old one stays.
        var old = await s.record
        old.modelsAt -= 25 * 3600
        net.set("/v1/models", .broken)
        let later = session(old, net)
        try await later.loadModels()
        XCTAssertEqual(net.asked("/v1/models").count, 2)
        let kept = await later.record
        XCTAssertEqual(kept.models.count, 2)
    }

    // MARK: Answers

    @MainActor
    func testAnswerRequestAndCompleteStream() async throws {
        let net = FakeOpenAI()
        net.set("/v1/responses", .stream(["event: response.created", "data: {\"type\":\"response.created\"}", "",
                                          delta("Hello"), delta(", Sam."), done, delta("late")], broken: false))
        let text = try await ask(session(sam(), net), net)
        XCTAssertEqual(text, "Hello, Sam.")
        let asked = try XCTUnwrap(net.asked("/v1/responses").first)
        XCTAssertEqual(asked.bearer, "Bearer access-1")
        XCTAssertEqual(Set(asked.json.keys), ["model", "instructions", "input", "store", "stream"])
        XCTAssertEqual(asked.json["model"] as? String, "gpt-a")
        XCTAssertEqual(asked.json["instructions"] as? String, "sys")
        XCTAssertEqual(JSON.bool(asked.json["store"]), false)
        XCTAssertEqual(JSON.bool(asked.json["stream"]), true)
        XCTAssertEqual(JSON.dicts(asked.json["input"]).map { $0["role"] as? String }, ["user", "assistant", "user"])
        XCTAssertEqual(JSON.dicts(asked.json["input"]).map { $0["content"] as? String }, ["hi", "hello", "now?"])
    }

    @MainActor
    func testStreamCutOffAndFailed() async {
        let limit = "data: {\"type\":\"response.failed\",\"response\":{\"error\":{\"code\":\"subscription_sharing_usage_limit_exceeded\"}}}"
        let cases: [([String], Bool, ChatGPTFailure)] = [
            ([delta("Half")], false, .cutOff),
            ([delta("Half")], true, .cutOff),
            ([], false, .unreachable),
            ([], true, .unreachable),
            ([done], false, .unreachable),
            ([limit], false, .limit),
            ([delta("Half"), limit], false, .limit),
            ([delta("Half"), "data: {\"type\":\"response.incomplete\"}"], false, .cutOff),
            (["data: {\"type\":\"error\",\"code\":\"server_error\"}"], false, .unreachable),
            ([delta("Half"), "data: {\"type\":\"error\",\"error\":{\"code\":\"server_error\"}}"], false, .cutOff),
        ]
        for (i, c) in cases.enumerated() {
            let net = FakeOpenAI()
            net.set("/v1/responses", .stream(c.0, broken: c.1))
            let f = await failure(session(sam(), net), net)
            XCTAssertEqual(f, c.2, "case \(i)")
        }
    }

    @MainActor
    func test401RefreshesOnce() async throws {
        let net = FakeOpenAI()
        net.set("/v1/responses", .reply(401, "{\"detail\":\"no\"}"), .stream([delta("Hi"), done], broken: false))
        net.set("/api/accounts/oauth/token", .reply(200, tokens("access-2", refresh: "refresh-2")))
        let s = session(sam(), net)
        let text = try await ask(s, net)
        XCTAssertEqual(text, "Hi")
        XCTAssertEqual(net.asked("/v1/responses").map { $0.bearer }, ["Bearer access-1", "Bearer access-2"])
        XCTAssertEqual(net.asked("/api/accounts/oauth/token").count, 1)

        // Still 401 with the new token: "Sign in again", without a loop.
        net.set("/v1/responses", .reply(401, "{}"))
        net.set("/api/accounts/oauth/token", .reply(200, tokens("access-3", refresh: "refresh-3")))
        let f = await failure(s, net)
        XCTAssertEqual(f, .signInAgain)
        XCTAssertEqual(net.asked("/v1/responses").count, 4)
        let after = await s.record
        XCTAssertTrue(after.signInAgain)
    }

    @MainActor
    func test403And503() async {
        let net = FakeOpenAI()
        net.set("/v1/responses", .reply(403, "{\"error\":{\"code\":\"subscription_sharing_user_not_eligible\"}}"))
        let s = session(sam(), net)
        let f = await failure(s, net)
        XCTAssertEqual(f, .notEligible)
        let again = await failure(s, net)
        XCTAssertEqual(again, .notEligible)
        XCTAssertEqual(net.asked("/v1/responses").count, 1, "it isn't asked again right away")
        XCTAssertEqual(net.asked("/api/accounts/oauth/token").count, 0)

        let busy = FakeOpenAI()
        busy.set("/v1/responses", .reply(503, "{}"))
        let b = await failure(session(sam(), busy), busy)
        XCTAssertEqual(b, .unreachable)
        XCTAssertEqual(busy.asked("/v1/responses").count, 2)
    }

    // MARK: Who answers

    func testOrder() {
        typealias C = OfflineChoice
        XCTAssertEqual(C.order(nil, chatgpt: true, claude: true), [.chatgpt, .claude])
        XCTAssertEqual(C.order(nil, chatgpt: false, claude: true), [.claude])
        XCTAssertEqual(C.order(nil, chatgpt: false, claude: false), [])
        XCTAssertEqual(C.order(.chatgpt, chatgpt: true, claude: true), [.chatgpt, .claude])
        XCTAssertEqual(C.order(.chatgpt, chatgpt: false, claude: true), [.claude])
        XCTAssertEqual(C.order(.claude, chatgpt: true, claude: true), [.claude, .chatgpt])
        XCTAssertEqual(C.order(.claude, chatgpt: true, claude: false), [.chatgpt])
        XCTAssertEqual(C.order(.saved, chatgpt: true, claude: true), [])
        XCTAssertEqual(C.shown(nil, chatgpt: true, claude: true), .chatgpt)
        XCTAssertEqual(C.shown(nil, chatgpt: false, claude: true), .claude)
        XCTAssertEqual(C.shown(nil, chatgpt: false, claude: false), .saved)
        XCTAssertEqual(C.shown(.claude, chatgpt: true, claude: false), .claude)
        XCTAssertEqual(C(rawValue: "saved"), .saved)
    }

    @MainActor
    func testLimitThenClaudeAnswers() async throws {
        let net = FakeOpenAI()
        net.set("/v1/responses", .reply(429, "{\"error\":{\"code\":\"subscription_sharing_usage_limit_exceeded\"}}"))
        let s = session(sam(), net)
        var page: [String] = []
        func question() async throws -> OfflineResult {
            return try await OfflineAsk.run([.chatgpt, .claude], ask: { by, piece in
                switch by {
                case .claude: piece("Claude here.")
                case .chatgpt:
                    do {
                        _ = try await ChatGPTAnswers.ask(session: s, net: net, instructions: "s", history: [],
                                                         question: "q", onText: piece)
                    } catch let f as ChatGPTFailure {
                        throw OfflineTrouble(f)
                    }
                }
            }, onText: { by, piece in page.append(by.rawValue + ": " + piece) })
        }
        let r = try await question()
        XCTAssertEqual(r.by, .claude)
        XCTAssertEqual(page, ["claude: Claude here."])
        XCTAssertTrue(r.manageUsage)
        XCTAssertFalse(r.cutOff)
        XCTAssertEqual(r.note, "Your ChatGPT limit is reached. Claude answered.")
        let other = OfflineResult(by: .chatgpt, troubles: [OfflineTrouble(by: .claude, line: OfflineClaude.capLine)])
        XCTAssertEqual(other.note, "Today's API limit is reached. ChatGPT answered.")
        XCTAssertEqual(OfflineResult(by: .chatgpt).note, "Laptop is off \u{2014} answered with ChatGPT")
        XCTAssertEqual(OfflineResult(by: .claude).note, OfflineClaude.footerLine)
        // The next question doesn't knock on the limit again.
        _ = try await question()
        XCTAssertEqual(net.asked("/v1/responses").count, 1)
        await s.resume()
        _ = try await question()
        XCTAssertEqual(net.asked("/v1/responses").count, 2)
    }

    @MainActor
    func testCutOffAnswerStaysAndNobodyElseIsAsked() async throws {
        var asked: [OfflineBy] = []
        let r = try await OfflineAsk.run([.chatgpt, .claude], ask: { by, piece in
            asked.append(by)
            piece("Half")
            throw OfflineTrouble(.cutOff)
        }, onText: { _, _ in })
        XCTAssertEqual(asked, [.chatgpt])
        XCTAssertEqual(r, OfflineResult(by: .chatgpt, troubles: [OfflineTrouble(.cutOff)], cutOff: true))
        XCTAssertEqual(r.note, "ChatGPT was cut off. " + ChatGPTAnswers.footerLine)

        let none = try await OfflineAsk.run([.claude, .chatgpt], ask: { by, _ in
            throw OfflineTrouble(by: by, line: by == .claude ? "One." : "Two.")
        }, onText: { _, _ in })
        XCTAssertNil(none.by)
        XCTAssertEqual(none.troubleLine, "One. Two.")

        do {
            _ = try await OfflineAsk.run([.chatgpt, .claude], ask: { _, _ in throw CancellationError() }, onText: { _, _ in })
            XCTFail("Stop goes straight through")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    @MainActor
    func testStopWhileAskingIsNotTrouble() async {
        let t = Task { @MainActor () -> Bool in
            do {
                _ = try await OfflineAsk.run([.chatgpt, .claude], ask: { _, _ in
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    throw OfflineTrouble(.unreachable)
                }, onText: { _, _ in })
                return false
            } catch {
                return error is CancellationError
            }
        }
        t.cancel()
        let stopped = await t.value
        XCTAssertTrue(stopped)
    }

    // MARK: The report

    func testReportSaysWhoAnswered() throws {
        var l = OfflineLedger()
        l.add(usd: 0.01, day: "2026-12-22")
        l.add(OfflineChat(at: 10, day: "2026-12-22", user: "a", atlas: "b"))
        l.add(OfflineChat(at: 20, day: "2026-12-22", user: "c", atlas: "d", by: .chatgpt))
        l = try XCTUnwrap(OfflineLedger.decode(XCTUnwrap(l.encoded())))
        let p = OfflineClaude.reportPayload(try XCTUnwrap(l.reports().first))
        XCTAssertEqual(JSON.double(p["usd"]), 0.01)
        let chats = JSON.dicts(p["chats"])
        XCTAssertEqual(chats.map { $0["by"] as? String }, [nil, "chatgpt"])
        XCTAssertEqual(chats.map { $0.count }, [3, 4])
        // Chats kept by the app before ChatGPT have no "by" and still open.
        let old = Data("{\"v\":1,\"spend\":{},\"chats\":[{\"at\":1,\"day\":\"2026-12-20\",\"user\":\"a\",\"atlas\":\"b\"}]}".utf8)
        XCTAssertEqual(OfflineLedger.decode(old)?.chats.first?.by, nil)
        XCTAssertEqual(OfflineLedger.decode(old)?.chats.count, 1)
    }
}
