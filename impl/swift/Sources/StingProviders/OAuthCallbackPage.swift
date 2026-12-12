import Foundation

enum OAuthCallbackPage {
    enum Status { case received, declined, invalid }

    static func html(status: Status, nonce: String, logoPNG: Data? = nil) -> String {
        let title: String, detail: String
        switch status {
        case .received:
            title = "You're nearly there."
            detail =
                "Your browser sign-in is complete. Return to Sting to finish verifying and saving your connection."
        case .declined:
            title = "Sign-in wasn't completed."
            detail = "Return to Sting and try again when you're ready."
        case .invalid:
            title = "This sign-in link is no longer valid."
            detail = "Return to Sting and start a new sign-in."
        }
        let mark =
            logoPNG.map {
                "<img class=mark src=\"data:image/png;base64,\($0.base64EncodedString())\" alt=\"\">"
            } ?? "<span class=mark aria-hidden=true>S</span>"
        return """
            <!doctype html><html lang="en"><head>
            <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
            <meta name="referrer" content="no-referrer"><title>Return to Sting</title>
            <style>
            :root {color-scheme:dark;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
            * {box-sizing:border-box} body {margin:0;min-height:100svh;display:grid;place-items:center;padding:24px;background:radial-gradient(ellipse at 50% 10%,#223951 0,transparent 60%),#15191f;color:#eef3fa}
            main {width:min(100%,480px);padding:44px;border:1px solid #ffffff16;border-radius:28px;background:#20262ee8;box-shadow:0 24px 80px #0004}
            .brand {display:flex;align-items:center;gap:14px;margin-bottom:36px;font-size:14px;letter-spacing:.22em;font-weight:650;color:#8dcfff}
            .mark {width:44px;height:44px;object-fit:contain;filter:drop-shadow(0 0 10px #4bb5ff80);font-size:34px}
            h1 {font-size:30px;line-height:1.18;letter-spacing:-.035em;font-weight:600;margin:0 0 16px}
            p {font-size:16px;line-height:1.6;color:#aab6c7;margin:0 0 28px}
            a {display:inline-flex;justify-content:center;padding:13px 22px;border-radius:12px;background:#83caff;color:#101c29;text-decoration:none;font-weight:600;transition:background .15s}
            a:hover {background:#b3dfff} a:focus-visible {outline:3px solid #fff;outline-offset:4px}
            .hint {display:block;margin-top:24px;color:#8491a3;font-size:13px}
            @media(max-width:450px) {main {padding:30px} h1 {font-size:27px}}
            </style></head><body><main>
            <div class="brand">\(mark)<span>STING</span></div>
            <h1>\(title)</h1><p>\(detail)</p>
            <a href="sting://open">Return to Sting <span aria-hidden="true">&nbsp;↗</span></a>
            <small class="hint">You can close this tab.</small>
            </main><script nonce="\(nonce)">history.replaceState(null, "", "/auth/callback");</script></body></html>
            """
    }
}
