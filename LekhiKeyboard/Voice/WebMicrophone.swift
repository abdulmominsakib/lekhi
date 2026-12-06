//
//  WebMicrophone.swift
//  LekhiKeyboard
//
//  Records the microphone from inside the keyboard.
//
//  iOS will not let a keyboard extension record audio itself ("it is an
//  extension and doesn't have entitlements to record audio"), but a web view
//  can: getUserMedia runs in WebKit's own media process, under the Lekhi
//  app's microphone permission. So a tiny, invisible web view records, and
//  hands 16 kHz 16-bit mono samples back over a script message. The approach
//  follows Hex's keyboard (github.com/anomalyco/hex, MIT).
//
//  The page makes no network requests: it is a local string, and its only
//  output is the message handler.
//

import UIKit
import WebKit

@MainActor
final class WebMicrophone: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    enum Event {
        /// Audio is flowing at this sample rate.
        case started(sampleRate: Double)
        /// One chunk of 16-bit mono samples and its peak level (0…1).
        case samples(Data, peak: Float)
        /// The page let the microphone go; every chunk has been delivered.
        case stopped
        /// getUserMedia failed. `denied` when the permission was refused.
        case failed(message: String, denied: Bool)
    }

    var onEvent: ((Event) -> Void)?

    private let webView: WKWebView
    private var isLoaded = false
    private var startWhenLoaded = false
    private(set) var sampleRate: Double = 16_000

    init(host: UIView) {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakScriptHandler(self), name: "lekhi")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isUserInteractionEnabled = false
        webView.isAccessibilityElement = false
        // Fully transparent views can be skipped by WebKit's media stack.
        webView.alpha = 0.02
        host.addSubview(webView)
        // An https origin makes the page a secure context, which getUserMedia
        // requires. Nothing is fetched from it.
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://keyboard.lekhi.local/"))
    }

    func start() {
        guard isLoaded else {
            startWhenLoaded = true
            return
        }
        webView.evaluateJavaScript("lekhiStart()")
    }

    func stop() {
        startWhenLoaded = false
        webView.evaluateJavaScript("lekhiStop()")
    }

    func tearDown() {
        onEvent = nil
        startWhenLoaded = false
        webView.evaluateJavaScript("lekhiStop()")
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "lekhi")
        webView.removeFromSuperview()
    }

    // MARK: WebKit

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        if startWhenLoaded {
            startWhenLoaded = false
            start()
        }
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoaded = false
        onEvent?(.failed(message: "The recorder stopped unexpectedly.", denied: false))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "started":
            sampleRate = (body["rate"] as? Double) ?? 16_000
            onEvent?(.started(sampleRate: sampleRate))
        case "pcm":
            guard let encoded = body["data"] as? String, let data = Data(base64Encoded: encoded) else { return }
            onEvent?(.samples(data, peak: Float((body["peak"] as? Double) ?? 0)))
        case "stopped":
            onEvent?(.stopped)
        case "error":
            let name = (body["name"] as? String) ?? ""
            onEvent?(.failed(message: (body["message"] as? String) ?? name, denied: name == "NotAllowedError"))
        default:
            break
        }
    }

    // MARK: Page

    private static let page = """
    <!doctype html><meta charset="utf-8"><script>
    let ctx = null, stream = null, source = null, node = null, running = false, flushed = null, generation = 0;
    const post = (m) => webkit.messageHandlers.lekhi.postMessage(m);
    function release() {
      try { node && node.disconnect(); source && source.disconnect(); } catch (e) {}
      if (stream) stream.getTracks().forEach((t) => t.stop());
      if (ctx) ctx.close().catch(() => {});
      ctx = stream = source = node = null;
    }
    async function lekhiStart() {
      if (running) return;
      running = true;
      const start = ++generation;
      try {
        const s = await navigator.mediaDevices.getUserMedia({ audio: {
          channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
        if (start !== generation) { s.getTracks().forEach((t) => t.stop()); return; }
        let c;
        try { c = new AudioContext({ sampleRate: 16000 }); } catch (e) { c = new AudioContext(); }
        await c.resume();
        if (start !== generation) { s.getTracks().forEach((t) => t.stop()); c.close(); return; }
        stream = s; ctx = c;
        source = ctx.createMediaStreamSource(stream);
        const frames = ctx.sampleRate <= 24000 ? 1024 : 4096;
        node = ctx.createScriptProcessor(frames, 1, 1);
        node.onaudioprocess = (event) => {
          if (!running && !flushed) return;
          const input = event.inputBuffer.getChannelData(0);
          const pcm = new Int16Array(input.length);
          let peak = 0;
          for (let i = 0; i < input.length; i++) {
            const v = Math.max(-1, Math.min(1, input[i]));
            peak = Math.max(peak, Math.abs(v));
            pcm[i] = v < 0 ? v * 0x8000 : v * 0x7fff;
          }
          const bytes = new Uint8Array(pcm.buffer);
          let binary = "";
          for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
          post({ type: "pcm", data: btoa(binary), peak });
          if (flushed) flushed();
        };
        source.connect(node);
        node.connect(ctx.destination);
        post({ type: "started", rate: ctx.sampleRate });
      } catch (error) {
        running = false;
        release();
        post({ type: "error", name: (error && error.name) || "", message: (error && error.message) || String(error) });
      }
    }
    // The processor still holds the end of what was said when Done is
    // tapped: wait for that last buffer (at most 250 ms) before letting go.
    async function lekhiStop() {
      generation++;
      const wasRunning = running;
      running = false;
      if (wasRunning && node && ctx && ctx.state === "running") {
        await new Promise((resolve) => {
          const timer = setTimeout(() => flushed && flushed(), 250);
          flushed = () => { clearTimeout(timer); flushed = null; resolve(); };
        });
      }
      release();
      if (wasRunning) post({ type: "stopped" });
    }
    </script>
    """
}

/// The content controller retains its handlers; this keeps it from retaining
/// the microphone (and through it the keyboard).
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
