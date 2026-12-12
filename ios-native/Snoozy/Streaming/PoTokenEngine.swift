import Foundation
import WebKit

/// Generates YouTube PoTokens (BotGuard integrity tokens) inside a hidden
/// WKWebView on youtube.com. The page supplies the real DOM/canvas
/// environment BotGuard fingerprints for; the challenge, interpreter, VM
/// snapshot, and GenerateIT exchange run in page JavaScript ported from
/// the public BgUtils flow. The minting closure lives in the page, so one
/// engine instance (and its web view) is kept alive for the app's lifetime.
@MainActor
public final class PoTokenEngine {
    public static let shared = PoTokenEngine()

    private var webView: WKWebView?
    private var isReady = false
    private var readyTask: Task<Bool, Never>?

    private init() {}

    /// Mints a PoToken bound to `videoID` and returns the raw token bytes
    /// for the SABR request payload, or nil when generation fails.
    public func mintTokenData(videoID: String) async -> Data? {
        guard await ensureReady() else { return nil }
        guard let webView else { return nil }
        let escaped: String
        if let data = try? JSONSerialization.data(withJSONObject: [videoID]),
           let array = String(data: data, encoding: .utf8),
           array.hasPrefix("[") {
            escaped = String(array.dropFirst().dropLast())
        } else {
            return nil
        }
        let js = "window.__snoozyMint(\(escaped))"
        do {
            let result = try await StreamResolutionTimeout.run(after: .seconds(20)) {
                try await Self.evaluate(webView, js)
            }
            guard let token = result as? String, !token.isEmpty,
                  let bytes = Self.base64URLDecode(token)
            else {
                isReady = false
                return nil
            }
            return bytes
        } catch {
            isReady = false
            return nil
        }
    }

    private func ensureReady() async -> Bool {
        if isReady, webView != nil { return true }
        if let readyTask {
            return await readyTask.value
        }
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            let ok = await self.initialize()
            self.isReady = ok
            self.readyTask = nil
            return ok
        }
        readyTask = task
        return await task.value
    }

    private func initialize() async -> Bool {
        let view = makeWebView()
        do {
            view.load(URLRequest(url: URL(string: "https://www.youtube.com/")!))
            // Poll until the document is usable instead of relying on
            // navigation delegate timing.
            let deadline = Date().addingTimeInterval(30)
            var loaded = false
            while Date() < deadline {
                if let state = try? await Self.evaluate(view, "document.readyState"),
                   (state as? String) == "complete" {
                    loaded = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard loaded else { return false }
            let result = try await StreamResolutionTimeout.run(after: .seconds(90)) {
                try await Self.evaluate(view, Self.initScript)
            }
            return (result as? String) == "ready"
        } catch {
            return false
        }
    }

    private func makeWebView() -> WKWebView {
        if let webView { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        view.isUserInteractionEnabled = false
        webView = view
        return view
    }

    private static func evaluate(_ webView: WKWebView, _ js: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(js) { value, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: value)
                }
            }
        }
    }

    static func base64URLDecode(_ value: String) -> Data? {
        var base64 = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: ".", with: "=")
        while base64.count % 4 != 0 {
            base64 += "="
        }
        return Data(base64Encoded: base64, options: [.ignoreUnknownCharacters])
    }

    /// Page-side BotGuard flow: challenge (homepage scrape, attestation,
    /// then the legacy Create endpoint) -> interpreter -> VM load ->
    /// snapshot -> GenerateIT -> mint closure. Resolves to "ready".
    static let initScript = #"""
    (async () => {
      const REQUEST_KEY = 'O43z0dpjhgX20SCx4KAo';
      const GOOG_API_KEY = 'AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw';
      const CLIENT_VERSION = '2.20260817.01.00';
      const getHeaders = () => ({
        'content-type': 'application/json+protobuf',
        'x-goog-api-key': GOOG_API_KEY,
        'x-user-agent': 'grpc-web-javascript/0.1'
      });
      const b64ToU8 = (s) => {
        const m = s.replace(/[-_.]/g, (c) => ({'-': '+', '_': '/', '.': '='}[c]));
        const bin = atob(m);
        const out = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
        return out;
      };
      const u8ToB64url = (u8) => {
        let bin = '';
        for (let i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
        return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
      };
      const parseLooseJSON = (loose) => {
        let s = loose.replace(/,\s*([\]}])/g, '$1');
        s = s.replace(/'((?:[^'\\]|\\[\s\S])*)'/g, (_m, inner) =>
          JSON.stringify(inner.replace(/\\'/g, "'")));
        s = s.replace(/([{,]\s*)([a-zA-Z0-9_$]+)\s*:/g, '$1"$2":');
        return JSON.parse(s);
      };
      const normalizeChallenge = (chal) => {
        if (!chal || typeof chal !== 'object') return null;
        const urlWrap = chal.interpreterUrl;
        const jsWrap = chal.interpreterJavascript;
        return {
          program: chal.program,
          globalName: chal.globalName,
          interpreterHash: chal.interpreterHash,
          clientExperimentsStateBlob: chal.clientExperimentsStateBlob,
          interpreterUrl: typeof urlWrap === 'string' ? urlWrap
            : (urlWrap?.privateDoNotAccessOrElseTrustedResourceUrlWrappedValue
               || urlWrap?.privateDoNotAccessOrElseSafeScriptWrappedValue),
          interpreterJs: typeof jsWrap === 'string' ? jsWrap
            : jsWrap?.privateDoNotAccessOrElseSafeScriptWrappedValue
        };
      };
      const challengeFromCreate = async () => {
        const resp = await fetch('https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/Create', {
          method: 'POST', headers: getHeaders(), body: JSON.stringify([REQUEST_KEY])
        });
        if (!resp.ok) throw new Error('Create ' + resp.status);
        const raw = await resp.json();
        let arr = [];
        if (Array.isArray(raw) && raw.length > 1 && typeof raw[1] === 'string') {
          const bytes = b64ToU8(raw[1]).map((b) => b + 97);
          arr = JSON.parse(new TextDecoder().decode(bytes));
        } else if (Array.isArray(raw) && raw.length && typeof raw[0] === 'object') {
          arr = raw[0];
        }
        const [, wrappedScript, wrappedUrl, interpreterHash, program, globalName, , blob] = arr;
        const findStr = (v) => Array.isArray(v) ? v.find((x) => x && typeof x === 'string') : undefined;
        return {
          program, globalName, interpreterHash, clientExperimentsStateBlob: blob,
          interpreterJs: findStr(wrappedScript), interpreterUrl: findStr(wrappedUrl)
        };
      };
      const getChallenge = async () => {
        try {
          const html = await (await fetch('https://www.youtube.com/')).text();
          const m = html.match(/ytAtN\((\{[\s\S]*?\})\);/);
          if (m) {
            const data = parseLooseJSON(m[1]);
            const chal = normalizeChallenge(data?.R?.bgChallenge || data?.bgChallenge);
            if (chal?.program) return chal;
          }
        } catch (e) {}
        try {
          const resp = await fetch('https://www.youtube.com/youtubei/v1/att/get?prettyPrint=false', {
            method: 'POST',
            headers: {'Content-Type': 'application/json'},
            body: JSON.stringify({
              context: {client: {clientName: 'WEB', clientVersion: CLIENT_VERSION}},
              engagementType: 'ENGAGEMENT_TYPE_UNBOUND'
            })
          });
          const j = await resp.json();
          const chal = normalizeChallenge(j?.bgChallenge);
          if (chal?.program) return chal;
        } catch (e) {}
        return challengeFromCreate();
      };
      const chal = await getChallenge();
      if (!chal?.program || !chal.globalName) throw new Error('no challenge');
      let js = chal.interpreterJs;
      if (!js && chal.interpreterUrl) {
        js = await (await fetch(chal.interpreterUrl)).text();
      }
      if (!js) throw new Error('no interpreter');
      try {
        new Function(js)();
      } catch (e) {
        await new Promise((resolve, reject) => {
          const s = document.createElement('script');
          s.onload = resolve;
          s.onerror = reject;
          s.textContent = js;
          document.head.appendChild(s);
        });
      }
      const vm = window[chal.globalName] || globalThis[chal.globalName];
      if (!vm?.a) throw new Error('ELIU: no vm');
      let asyncSnapshot = null;
      const setup = (fn) => { asyncSnapshot = fn; };
      const noop = () => {};
      const logger = [noop, noop, noop, noop, noop];
      const out = await vm.a(chal.program, setup, true, undefined, noop,
        [[], []], undefined, false, logger);
      if (!asyncSnapshot) throw new Error('no snapshot fn');
      const signal = [];
      const response = await Promise.race([
        new Promise((resolve) => { asyncSnapshot(resolve, [undefined, undefined, signal, undefined]); }),
        new Promise((_resolve, reject) => setTimeout(() => reject(new Error('snapshot timeout')), 15000))
      ]);
      const genResp = await fetch('https://www.youtube.com/api/jnn/v1/GenerateIT', {
        method: 'POST', headers: getHeaders(), body: JSON.stringify([REQUEST_KEY, response])
      });
      if (!genResp.ok) throw new Error('GenerateIT ' + genResp.status);
      const arr = await genResp.json();
      const integrityToken = arr[0];
      const getMinter = signal[0];
      if (!integrityToken || typeof getMinter !== 'function') throw new Error('PMD: no minter');
      const mintCallback = await getMinter(b64ToU8(integrityToken));
      if (typeof mintCallback !== 'function') throw new Error('APF: mint');
      window.__snoozyMintCb = mintCallback;
      window.__snoozyMint = async (videoId) => {
        const result = await window.__snoozyMintCb(new TextEncoder().encode(videoId));
        if (!(result instanceof Uint8Array)) throw new Error('ODM: mint result');
        return u8ToB64url(result);
      };
      return 'ready';
    })()
    """#
}
