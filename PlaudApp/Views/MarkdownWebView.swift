import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// WebView qui rend du HTML/Markdown avec un style Apple natif.
/// Remplit son conteneur et gère son propre scroll.
///
/// `WKWebView` est identique sur macOS et iOS ; seule la conformité au
/// protocole de représentation diffère (`NSViewRepresentable` vs
/// `UIViewRepresentable`). Le moteur Markdown→HTML (`convert`/`wrapped`) est
/// partagé entre les deux plateformes.
struct MarkdownWebView {
    let html: String
    /// Clic sur un horodatage `plaud-source:<ms>` (renvoi vers la transcription).
    var onSourceTap: ((Int) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Intercepte les clics : horodatages → `onSourceTap`, liens web → navigateur par défaut
    /// (au lieu de naviguer dans la vue de note).
    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: MarkdownWebView
        init(_ parent: MarkdownWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url else {
                decisionHandler(.allow); return
            }
            if let ms = PlaudNoteLinks.sourceMs(from: url) {
                parent.onSourceTap?(ms)
            } else if url.scheme != nil, url.scheme != "about" {
                #if os(macOS)
                NSWorkspace.shared.open(url)
                #else
                UIApplication.shared.open(url)
                #endif
            }
            decisionHandler(.cancel)
        }
    }

    // MARK: - Markdown → HTML

    static func convert(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        var out = ""
        var i = 0
        var listStack: [(tag: String, indent: Int)] = []

        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
        }

        func inline(_ s: String) -> String {
            var r = escape(s)

            // On extrait images, liens et URLs derrière des jetons AVANT
            // d'appliquer l'emphase : sinon les `_`/`*` des URLs seraient
            // interprétés comme de l'italique et casseraient le lien.
            var placeholders: [(token: String, html: String)] = []
            func protectMatches(_ pattern: String, _ build: (NSString, NSTextCheckingResult) -> String) {
                guard let rx = try? NSRegularExpression(pattern: pattern) else { return }
                let ns = r as NSString
                let matches = rx.matches(in: r, range: NSRange(location: 0, length: ns.length))
                for m in matches.reversed() {
                    let token = "\u{0001}P\(placeholders.count)\u{0001}"
                    placeholders.append((token, build(ns, m)))
                    r = (r as NSString).replacingCharacters(in: m.range, with: token)
                }
            }
            // Images
            protectMatches(#"!\[([^\]]*)\]\(([^)]+)\)"#) { ns, m in
                "<img alt=\"\(ns.substring(with: m.range(at: 1)))\" src=\"\(ns.substring(with: m.range(at: 2)))\" loading=\"lazy\">"
            }
            // Liens `[texte](url)`
            protectMatches(#"\[([^\]]+)\]\(([^)]+)\)"#) { ns, m in
                "<a href=\"\(ns.substring(with: m.range(at: 2)))\">\(ns.substring(with: m.range(at: 1)))</a>"
            }
            // URLs nues
            protectMatches(#"https?://[^\s<>\x{0001}]+"#) { ns, m in
                let url = ns.substring(with: m.range)
                return "<a href=\"\(url)\">\(url)</a>"
            }

            func re(_ pattern: String, _ repl: String) {
                r = r.replacingOccurrences(of: pattern, with: repl, options: [.regularExpression])
            }
            re(#"~~(.+?)~~"#,         "<del>$1</del>")
            re(#"\*\*\*(.+?)\*\*\*"#, "<strong><em>$1</em></strong>")
            re(#"\*\*(.+?)\*\*"#,    "<strong>$1</strong>")
            re(#"__(.+?)__"#,        "<strong>$1</strong>")
            re(#"\*(.+?)\*"#,        "<em>$1</em>")
            re(#"_([^_\s][^_]*)_"#, "<em>$1</em>")
            re(#"`([^`]+)`"#,        "<code>$1</code>")
            // Réinjecte les éléments protégés.
            for ph in placeholders {
                r = r.replacingOccurrences(of: ph.token, with: ph.html)
            }
            return r
        }

        func indent(of line: String) -> Int {
            line.prefix(while: { $0 == " " }).count
        }

        func closeLists(downTo level: Int) {
            while let top = listStack.last, top.indent >= level {
                out += "</\(top.tag)>\n"
                listStack.removeLast()
            }
        }

        func openList(tag: String, ind: Int) {
            // Ferme uniquement les listes plus profondes (indentation supérieure).
            while let top = listStack.last, top.indent > ind {
                out += "</\(top.tag)>\n"
                listStack.removeLast()
            }
            // Même niveau mais type différent (ul↔ol) : on referme avant de rouvrir.
            if let top = listStack.last, top.indent == ind, top.tag != tag {
                out += "</\(top.tag)>\n"
                listStack.removeLast()
            }
            // N'ouvre une nouvelle liste que si aucune n'est déjà ouverte à ce niveau.
            if listStack.last?.indent != ind {
                out += "<\(tag)>\n"
                listStack.append((tag, ind))
            }
        }

        func isTableSep(_ s: String) -> Bool {
            // Séparateur GFM : doit contenir un `|` (évite de confondre avec un HR
            // `---` placé après une ligne de texte qui contiendrait un `|`).
            s.range(of: #"^\s*\|?[\s:|-]*-{1,}[\s:|-]*\|?\s*$"#, options: .regularExpression) != nil
                && s.contains("-") && s.contains("|")
        }
        func tableCells(_ s: String) -> [String] {
            var line = s.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") { line.removeFirst() }
            if line.hasSuffix("|") { line.removeLast() }
            return line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }

        while i < lines.count {
            let raw = lines[i]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let ind = indent(of: raw)

            // Bloc de code ``` … ```
            if trimmed.hasPrefix("```") {
                closeLists(downTo: 0)
                i += 1
                var code = ""
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code += escape(lines[i]) + "\n"
                    i += 1
                }
                out += "<pre><code>\(code)</code></pre>\n"
                i += 1   // saute le ``` fermant
                continue
            }

            // Tableau GFM : ligne d'en-tête `| … |` suivie d'un séparateur `|---|`
            if trimmed.contains("|"), i + 1 < lines.count, isTableSep(lines[i + 1]) {
                closeLists(downTo: 0)
                let header = tableCells(trimmed)
                out += "<table><thead><tr>"
                out += header.map { "<th>\(inline($0))</th>" }.joined()
                out += "</tr></thead><tbody>\n"
                i += 2
                while i < lines.count {
                    let row = lines[i].trimmingCharacters(in: .whitespaces)
                    guard row.contains("|"), !row.isEmpty else { break }
                    let cells = tableCells(row)
                    out += "<tr>" + cells.map { "<td>\(inline($0))</td>" }.joined() + "</tr>\n"
                    i += 1
                }
                out += "</tbody></table>\n"
                continue
            }

            // Headings (1 à 6)
            if let h = trimmed.range(of: #"^#{1,6} "#, options: .regularExpression) {
                closeLists(downTo: 0)
                let level = trimmed.distance(from: trimmed.startIndex, to: h.upperBound) - 1
                let body = String(trimmed[h.upperBound...])
                out += "<h\(level)>\(inline(body))</h\(level)>\n"

            // Cases à cocher `- [ ]` / `- [x]`
            } else if let cb = trimmed.range(of: #"^[-*] \[[ xX]\] "#, options: .regularExpression) {
                openList(tag: "ul", ind: ind)
                let checked = trimmed.lowercased().hasPrefix("- [x]") || trimmed.lowercased().hasPrefix("* [x]")
                let body = String(trimmed[cb.upperBound...])
                let box = checked ? "☑" : "☐"
                let cls = checked ? "task done" : "task"
                out += "<li class=\"\(cls)\"><span class=\"cb\">\(box)</span> \(inline(body))</li>\n"

            // Unordered list
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                openList(tag: "ul", ind: ind)
                out += "<li>\(inline(String(trimmed.dropFirst(2))))</li>\n"

            // Ordered list
            } else if let m = trimmed.range(of: #"^\d+\. "#, options: .regularExpression) {
                openList(tag: "ol", ind: ind)
                let body = String(trimmed[m.upperBound...])
                out += "<li>\(inline(body))</li>\n"

            // Blockquote
            } else if trimmed.hasPrefix("> ") {
                closeLists(downTo: 0)
                out += "<blockquote>\(inline(String(trimmed.dropFirst(2))))</blockquote>\n"

            // HR : une ligne composée uniquement de tirets/étoiles/underscores (3+)
            } else if trimmed.range(of: #"^([-*_])\1{2,}$"#, options: .regularExpression) != nil {
                closeLists(downTo: 0)
                out += "<hr>\n"

            // Double-dash detail line (Plaud-specific) : `--` suivi de contenu
            } else if trimmed.hasPrefix("--") {
                closeLists(downTo: 0)
                out += "<p class=\"detail\">\(inline(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)))</p>\n"

            // Empty line
            } else if trimmed.isEmpty {
                closeLists(downTo: 0)
                out += "<div class=\"gap\"></div>\n"

            // Paragraph
            } else {
                closeLists(downTo: 0)
                out += "<p>\(inline(trimmed))</p>\n"
            }
            i += 1
        }
        closeLists(downTo: 0)
        return out
    }

    // MARK: - HTML wrapper

    /// Couleur d'accent de l'utilisateur (macOS : Réglages Système → Apparence ; iOS : teinte système),
    /// résolue en clair et en sombre pour la feuille de style.
    struct AccentCSS: Equatable {
        var light = "#0071e3"
        var dark = "#0a84ff"
        /// Variantes « contraste renforcé », comme celles que SwiftUI applique à `Color.accentColor`.
        var lightHC = "#0040dd"
        var darkHC = "#409cff"

        static var current: AccentCSS {
            #if os(macOS)
            func hex(_ name: NSAppearance.Name) -> String? {
                var out: String?
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    out = NSColor.controlAccentColor.usingColorSpace(.sRGB).map(Self.hex)
                }
                return out
            }
            let d = AccentCSS()
            return AccentCSS(light: hex(.aqua) ?? d.light, dark: hex(.darkAqua) ?? d.dark,
                             lightHC: hex(.accessibilityHighContrastAqua) ?? d.lightHC,
                             darkHC: hex(.accessibilityHighContrastDarkAqua) ?? d.darkHC)
            #else
            func hex(_ style: UIUserInterfaceStyle, _ contrast: UIAccessibilityContrast = .normal) -> String {
                let traits = UITraitCollection(traitsFrom: [
                    UITraitCollection(userInterfaceStyle: style),
                    UITraitCollection(accessibilityContrast: contrast),
                ])
                let c = UIColor.tintColor.resolvedColor(with: traits)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                c.getRed(&r, green: &g, blue: &b, alpha: &a)
                return Self.hex(r, g, b)
            }
            return AccentCSS(light: hex(.light), dark: hex(.dark),
                             lightHC: hex(.light, .high), darkHC: hex(.dark, .high))
            #endif
        }

        #if os(macOS)
        private static func hex(_ c: NSColor) -> String { hex(c.redComponent, c.greenComponent, c.blueComponent) }
        #endif
        private static func hex(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> String {
            func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
            return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
        }
    }

    /// Taille du texte : sur iOS, le style `-apple-system-body` suit la taille de texte choisie
    /// dans Réglages (Dynamic Type) ; macOS n'a pas de Dynamic Type, on garde la taille système 13 px.
    #if os(macOS)
    private static let bodyFontCSS = "font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px;"
    #else
    private static let bodyFontCSS = "font: -apple-system-body;"
    #endif

    private func wrapped(_ body: String) -> String {
        let accent = AccentCSS.current
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root {
            color-scheme: light dark;
            --accent: \(accent.light);
            --text: #1d1d1f; --text-2: #6e6e73; --text-3: #8e8e93; --text-h4: #3a3a3c;
            --rule: rgba(128,128,128,0.2);
        }
        @media (prefers-color-scheme: dark) {
            :root { --accent: \(accent.dark); --text: #f5f5f7; --text-2: #98989d; --text-3: #8e8e93; --text-h4: #d1d1d6; }
        }
        /* Contraste renforcé (Accessibilité → Affichage) : textes secondaires plus foncés, filets plus nets. */
        @media (prefers-contrast: more) {
            :root { --accent: \(accent.lightHC); --text: #000; --text-2: #3a3a3c; --text-3: #48484a; --text-h4: #1d1d1f; --rule: rgba(128,128,128,0.55); }
        }
        @media (prefers-contrast: more) and (prefers-color-scheme: dark) {
            :root { --accent: \(accent.darkHC); --text: #fff; --text-2: #d1d1d6; --text-3: #c7c7cc; --text-h4: #f2f2f7; }
        }
        *, *::before, *::after { box-sizing: border-box; }
        html, body {
            margin: 0; padding: 0;
            \(Self.bodyFontCSS)
            line-height: 1.65;
            background: transparent;
            color: var(--text);
            -webkit-font-smoothing: antialiased;
            -webkit-text-size-adjust: 100%;
        }
        .content { padding: 16px 20px; }
        h1 { font-size: 1.35em; font-weight: 700; margin: 1em 0 0.35em; padding-bottom: 0.2em; border-bottom: 1px solid var(--rule); }
        h2 { font-size: 1.15em; font-weight: 600; margin: 1em 0 0.25em; color: var(--accent); }
        h3 { font-size: 1em; font-weight: 600; margin: 0.8em 0 0.2em; }
        h4 { font-size: 0.95em; font-weight: 600; margin: 0.7em 0 0.15em; color: var(--text-h4); }
        h5, h6 { font-size: 0.9em; font-weight: 600; margin: 0.6em 0 0.15em; color: var(--text-2); }
        a { color: var(--accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        del { color: var(--text-3); }
        p { margin: 0.3em 0; }
        p.detail {
            margin: 0.15em 0 0.15em 1.2em;
            color: var(--text-2);
            font-size: 0.93em;
        }
        ul, ol { margin: 0.25em 0; padding-left: 1.6em; }
        li { margin: 0.12em 0; }
        li > ul, li > ol { margin: 0.1em 0; }
        blockquote {
            border-left: 3px solid var(--accent);
            margin: 0.5em 0;
            padding: 0.25em 0.75em;
            color: var(--text-2);
            font-style: italic;
        }
        code {
            font-family: "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.88em;
            background: rgba(128,128,128,0.12);
            padding: 0.1em 0.35em;
            border-radius: 4px;
        }
        hr { border: none; border-top: 1px solid var(--rule); margin: 1em 0; }
        img {
            max-width: 100%;
            height: auto;
            border-radius: 8px;
            margin: 0.5em 0;
            display: block;
            box-shadow: 0 1px 4px rgba(0,0,0,0.12);
        }
        .gap { height: 6px; }
        a.plaud-source {
            display: inline-block;
            font-size: 0.78em;
            font-variant-numeric: tabular-nums;
            padding: 0 0.45em;
            margin-left: 0.2em;
            border-radius: 0.7em;
            background: color-mix(in srgb, var(--accent) 12%, transparent);
            color: var(--accent);
            text-decoration: none;
            vertical-align: 0.1em;
        }
        a.plaud-source:hover { background: color-mix(in srgb, var(--accent) 22%, transparent); }
        .plaud-card {
            display: flex; align-items: center; gap: 0.6em;
            margin: 0.4em 0 0.9em;
            padding: 0.6em 0.8em;
            border-radius: 8px;
            border: 1px dashed rgba(128,128,128,0.45);
            color: var(--text-3);
            font-size: 0.9em;
        }
        li.task { list-style: none; margin-left: -1.2em; }
        li.task .cb { color: var(--accent); font-weight: 600; margin-right: 0.3em; }
        li.task.done { color: var(--text-3); }
        li.task.done .cb { color: #34c759; }
        pre {
            background: rgba(128,128,128,0.12);
            border-radius: 6px;
            padding: 0.7em 0.9em;
            overflow-x: auto;
            margin: 0.6em 0;
        }
        pre code {
            background: none;
            padding: 0;
            font-size: 0.85em;
            line-height: 1.5;
            white-space: pre;
        }
        table {
            border-collapse: collapse;
            margin: 0.6em 0;
            font-size: 0.95em;
            width: 100%;
        }
        th, td {
            border: 1px solid rgba(128,128,128,0.3);
            padding: 0.35em 0.6em;
            text-align: left;
            vertical-align: top;
        }
        th { background: rgba(128,128,128,0.1); font-weight: 600; }
        strong { font-weight: 600; }
        em { font-style: italic; }
        .section-title {
            font-size: 1.15em;
            font-weight: 600;
            color: var(--accent);
            margin: 0 0 0.5em;
            padding-bottom: 0.2em;
            border-bottom: 1px solid color-mix(in srgb, var(--accent) 22%, transparent);
        }
        .section { margin-bottom: 1.5em; }
        </style>
        </head>
        <body>
        <div class="content">
        \(body)
        </div>
        </body>
        </html>
        """
    }
}

// MARK: - Conformité au protocole de représentation (par plateforme)
//
// `WKWebView` est identique des deux côtés ; seule la conformité diffère
// (`NSViewRepresentable` sur macOS, `UIViewRepresentable` sur iOS). On la place
// dans des extensions conditionnelles plutôt que dans la déclaration de la
// struct, car `#if` ne peut pas scinder une déclaration de type ouverte.

#if os(macOS)
extension MarkdownWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.setValue(false, forKey: "drawsBackground")
        wv.allowsMagnification = false
        return wv
    }

    func updateNSView(_ wv: WKWebView, context: Context) {
        context.coordinator.parent = self
        wv.loadHTMLString(wrapped(html), baseURL: nil)
    }
}
#else
extension MarkdownWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        // Fond transparent pour épouser l'arrière-plan SwiftUI.
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        return wv
    }

    func updateUIView(_ wv: WKWebView, context: Context) {
        context.coordinator.parent = self
        wv.loadHTMLString(wrapped(html), baseURL: nil)
    }
}
#endif
