import AppKit
import ApplicationServices
import SwiftUI
import WebKit

struct SelectedTextContext {
    let text: String
    let anchorRect: CGRect
}

enum SelectedTextLookupError: LocalizedError {
    case accessibilityPermissionRequired
    case frontmostApplicationUnavailable
    case focusedElementUnavailable
    case emptySelection
    case invalidSearchURL
    case googleAISessionSetupRequired
    case summaryUnavailable

    var errorDescription: String? {
        switch self {
        case .accessibilityPermissionRequired:
            return "Accessibility permission is required to inspect the selected text."
        case .frontmostApplicationUnavailable:
            return "The frontmost application could not be determined."
        case .focusedElementUnavailable:
            return "The focused element does not expose selected text."
        case .emptySelection:
            return "No text is currently selected."
        case .invalidSearchURL:
            return "The Google search URL could not be built."
        case .googleAISessionSetupRequired:
            return "A signed-in Google AI Mode session is required."
        case .summaryUnavailable:
            return "A meaning summary could not be extracted from the search results."
        }
    }
}

@MainActor
struct SelectedTextReader {
    func readCurrentSelection(promptForAccessibility: Bool = true) throws -> SelectedTextContext {
        guard isAccessibilityTrusted(prompt: promptForAccessibility) else {
            throw SelectedTextLookupError.accessibilityPermissionRequired
        }

        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication else {
            throw SelectedTextLookupError.frontmostApplicationUnavailable
        }

        let applicationElement = AXUIElementCreateApplication(frontmostApplication.processIdentifier)
        let focusedElement = try focusedElement(from: applicationElement)
        let text = try selectedText(from: focusedElement)
        let anchorRect = selectionAnchorRect(from: focusedElement)

        return SelectedTextContext(text: text, anchorRect: anchorRect)
    }

    private func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func focusedElement(from applicationElement: AXUIElement) throws -> AXUIElement {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            applicationElement,
            kAXFocusedUIElementAttribute as CFString,
            &rawValue
        )

        guard error == .success, let rawValue else {
            throw SelectedTextLookupError.focusedElementUnavailable
        }

        guard CFGetTypeID(rawValue) == AXUIElementGetTypeID() else {
            throw SelectedTextLookupError.focusedElementUnavailable
        }

        return unsafeDowncast(rawValue, to: AXUIElement.self)
    }

    private func selectedText(from element: AXUIElement) throws -> String {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &rawValue
        )

        guard error == .success, let text = rawValue as? String else {
            throw SelectedTextLookupError.focusedElementUnavailable
        }

        let normalized = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw SelectedTextLookupError.emptySelection
        }

        return normalized
    }

    private func selectionAnchorRect(from element: AXUIElement) -> CGRect {
        guard let rangeValue = selectedRange(from: element),
              let accessibilityRect = bounds(for: rangeValue, in: element) else {
            return mouseAnchorRect()
        }

        let anchorRect = preferredAnchorRect(
            for: rangeValue,
            fullAccessibilityRect: accessibilityRect,
            in: element
        ) ?? accessibilityRect

        let converted = convertAccessibilityRectToAppKit(anchorRect)
        if screenUnion().intersects(converted) {
            return converted
        }
        if screenUnion().intersects(anchorRect) {
            return anchorRect
        }
        return mouseAnchorRect()
    }

    private func selectedRange(from element: AXUIElement) -> AXValue? {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rawValue
        )

        guard error == .success,
              let rawValue,
              CFGetTypeID(rawValue) == AXValueGetTypeID() else {
            return nil
        }

        let rangeValue = unsafeDowncast(rawValue, to: AXValue.self)
        guard AXValueGetType(rangeValue) == .cfRange else {
            return nil
        }

        return rangeValue
    }

    private func bounds(for rangeValue: AXValue, in element: AXUIElement) -> CGRect? {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &rawValue
        )

        guard error == .success,
              let rawValue,
              CFGetTypeID(rawValue) == AXValueGetTypeID() else {
            return nil
        }

        let rectValue = unsafeDowncast(rawValue, to: AXValue.self)
        guard AXValueGetType(rectValue) == .cgRect else {
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(rectValue, .cgRect, &rect) else {
            return nil
        }
        return rect
    }

    private func preferredAnchorRect(
        for rangeValue: AXValue,
        fullAccessibilityRect: CGRect,
        in element: AXUIElement
    ) -> CGRect? {
        guard let selectedRange = cfRange(from: rangeValue), selectedRange.length > 0 else {
            return nil
        }

        let isLargeSelection = fullAccessibilityRect.width > 420 || fullAccessibilityRect.height > 56
        guard isLargeSelection else { return fullAccessibilityRect }

        let endLocation = max(selectedRange.location, selectedRange.location + selectedRange.length - 1)
        let endRange = CFRange(location: endLocation, length: 1)
        guard let endRangeValue = axValue(for: endRange),
              let endRect = bounds(for: endRangeValue, in: element) else {
            return fullAccessibilityRect
        }

        let anchorWidth = max(6, min(endRect.width, 32))
        let anchorHeight = max(endRect.height, 20)
        let anchorX = endRect.maxX - anchorWidth
        return CGRect(x: anchorX, y: endRect.minY, width: anchorWidth, height: anchorHeight)
    }

    private func cfRange(from rangeValue: AXValue) -> CFRange? {
        guard AXValueGetType(rangeValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &range) else {
            return nil
        }
        return range
    }

    private func axValue(for range: CFRange) -> AXValue? {
        var mutableRange = range
        return AXValueCreate(.cfRange, &mutableRange)
    }

    private func convertAccessibilityRectToAppKit(_ rect: CGRect) -> CGRect {
        let union = screenUnion()
        guard !union.isNull else { return rect }

        return CGRect(
            x: rect.origin.x,
            y: union.maxY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    private func screenUnion() -> CGRect {
        NSScreen.screens.reduce(into: CGRect.null) { partial, screen in
            partial = partial.union(screen.frame)
        }
    }

    private func mouseAnchorRect() -> CGRect {
        let location = NSEvent.mouseLocation
        return CGRect(x: location.x - 1, y: location.y - 1, width: 2, height: 2)
    }
}

private enum SelectionLookupSummaryState {
    case idle
    case loading
    case loaded(MeaningLookupSummary)
    case failed(MeaningLookupFailure)
}

private enum MeaningSummarySource: String {
    case ai = "AI"
    case translate = "TRANSLATE"
    case snippet = "SNIPPET"

    init(rawValue: String) {
        switch rawValue.uppercased() {
        case Self.translate.rawValue:
            self = .translate
        case Self.snippet.rawValue:
            self = .snippet
        default:
            self = .ai
        }
    }

    var footerLabel: String {
        switch self {
        case .ai:
            return "Google AI overview"
        case .translate:
            return "Google translation"
        case .snippet:
            return "Google meaning snippet"
        }
    }
}

private struct MeaningLookupSummary {
    let text: String
    let source: MeaningSummarySource
}

private struct MeaningLookupFailure {
    let message: String
    let showsGoogleSetupAction: Bool
}

@MainActor
private final class GoogleAISessionStore {
    static let shared = GoogleAISessionStore()

    private let processPool = WKProcessPool()
    private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    private init() {}

    func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.processPool = processPool
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        return configuration
    }

    func configure(_ webView: WKWebView) {
        webView.customUserAgent = userAgent
    }

    func makeAIModeURL() -> URL? {
        var components = URLComponents(string: "https://www.google.com/ai")
        components?.queryItems = [
            URLQueryItem(name: "hl", value: "ja")
        ]
        return components?.url
    }
}

@MainActor
private final class GoogleMeaningSummaryExtractor: NSObject, WKNavigationDelegate {
    private let sessionStore = GoogleAISessionStore.shared
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<MeaningLookupSummary, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var currentQuery: String?
    private var hasSubmittedPrompt = false

    static func makeSearchURL(for text: String) -> URL? {
        let queryText = String(text.prefix(180)).trimmingCharacters(in: .whitespacesAndNewlines)
        if shouldUseTranslation(for: queryText) {
            return makeTranslationURL(for: queryText)
        }

        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: "\(queryText)"),
            URLQueryItem(name: "hl", value: "ja")
        ]
        return components?.url
    }

    private static func makeTranslationURL(for text: String) -> URL? {
        var components = URLComponents(string: "https://translate.google.com/")
        components?.queryItems = [
            URLQueryItem(name: "sl", value: "en"),
            URLQueryItem(name: "tl", value: "ja"),
            URLQueryItem(name: "text", value: text),
            URLQueryItem(name: "op", value: "translate")
        ]
        return components?.url
    }

    private static func shouldUseTranslation(for text: String) -> Bool {
        guard !containsJapaneseText(text) else { return false }
        return englishWordTokens(from: text).count >= 2
    }

    private static func englishWordTokens(from text: String) -> [String] {
        text
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { token in
                token.count >= 2 && token.unicodeScalars.allSatisfy { scalar in
                    CharacterSet.letters.contains(scalar) && scalar.isASCII
                }
            }
    }

    func fetchSummary(for text: String) async throws -> MeaningLookupSummary {
        guard let url = sessionStore.makeAIModeURL() else {
            throw SelectedTextLookupError.invalidSearchURL
        }

        cancelPending(with: CancellationError())
        currentQuery = text
        hasSubmittedPrompt = false

        let webView = WKWebView(frame: .zero, configuration: sessionStore.makeConfiguration())
        webView.navigationDelegate = self
        sessionStore.configure(webView)
        self.webView = webView

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("ja-JP,ja;q=0.9,en-US;q=0.8,en;q=0.7", forHTTPHeaderField: "Accept-Language")

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                webView.load(request)
                self.timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(25))
                    await MainActor.run {
                        self?.failIfPending(SelectedTextLookupError.summaryUnavailable)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelPending(with: CancellationError())
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if hasSubmittedPrompt {
            attemptExtraction(retryCount: 0)
        } else {
            attemptPromptSubmission(retryCount: 0)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failIfPending(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failIfPending(error)
    }

    private func attemptPromptSubmission(retryCount: Int) {
        guard continuation != nil, let webView, let currentQuery else { return }

        webView.evaluateJavaScript(Self.makePromptSubmissionScript(for: currentQuery)) { [weak self] result, _ in
            guard let self else { return }

            let outcome = (result as? String) ?? ""
            switch outcome {
            case "SUBMITTED":
                self.hasSubmittedPrompt = true
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(900))
                    self?.attemptExtraction(retryCount: 0)
                }
            case "SETUP_REQUIRED", "LOGIN_REQUIRED":
                self.failIfPending(SelectedTextLookupError.googleAISessionSetupRequired)
            default:
                guard retryCount < 12 else {
                    self.failIfPending(SelectedTextLookupError.googleAISessionSetupRequired)
                    return
                }

                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(450))
                    self?.attemptPromptSubmission(retryCount: retryCount + 1)
                }
            }
        }
    }

    private func attemptExtraction(retryCount: Int) {
        guard continuation != nil, let webView else { return }

        webView.evaluateJavaScript(Self.summaryExtractionScript) { [weak self] result, _ in
            guard let self else { return }

            if let summary = result as? String,
               let sanitizedSummary = Self.sanitizeExtractedSummary(summary, query: self.currentQuery) {
                self.finish(with: sanitizedSummary)
                return
            }

            webView.evaluateJavaScript("document.body ? document.body.innerText : ''") { [weak self] result, _ in
                guard let self else { return }

                if let plainText = result as? String,
                   let summary = Self.extractSummary(from: plainText, query: self.currentQuery) {
                    self.finish(with: summary)
                    return
                }

                guard retryCount < 24 else {
                    self.failIfPending(SelectedTextLookupError.summaryUnavailable)
                    return
                }

                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    self?.attemptExtraction(retryCount: retryCount + 1)
                }
            }
        }
    }

    private static func makePromptSubmissionScript(for query: String) -> String {
        let queryLiteral = javaScriptStringLiteral(query)
        return #"""
        (() => {
          const query = __QUERY__;
          const normalize = (value) => (value || '')
            .replace(/\u00a0/g, ' ')
            .replace(/\s+/g, ' ')
            .trim();

          const isVisible = (element) => {
            if (!(element instanceof HTMLElement)) return false;
            const style = window.getComputedStyle(element);
            return style.display !== 'none' && style.visibility !== 'hidden';
          };

          const bodyText = normalize(document.body?.innerText || '').toLowerCase();
          if (
            bodyText.includes('search labs') ||
            bodyText.includes('sign in') ||
            bodyText.includes('ログイン') ||
            bodyText.includes('ai mode is not available') ||
            bodyText.includes('ai モードはご利用いただけません')
          ) {
            return 'SETUP_REQUIRED';
          }

          const inputs = Array.from(document.querySelectorAll('textarea, input[type="text"], div[contenteditable="true"]'))
            .filter((element) => isVisible(element));
          const input = inputs.find((element) => {
            const hint = normalize(
              element.getAttribute('aria-label') ||
              element.getAttribute('placeholder') ||
              element.getAttribute('title') ||
              element.innerText
            ).toLowerCase();
            return (
              hint.includes('ask') ||
              hint.includes('search') ||
              hint.includes('質問') ||
              hint.includes('聞') ||
              hint.includes('入力')
            );
          }) || inputs[0];

          if (!input) {
            return 'INPUT_NOT_FOUND';
          }

          input.focus();
          if (input instanceof HTMLTextAreaElement || input instanceof HTMLInputElement) {
            input.value = query;
            input.dispatchEvent(new Event('input', { bubbles: true }));
            input.dispatchEvent(new Event('change', { bubbles: true }));
          } else {
            input.textContent = query;
            input.dispatchEvent(new InputEvent('input', { bubbles: true, data: query, inputType: 'insertText' }));
          }

          const buttons = Array.from(document.querySelectorAll('button,[role="button"]'))
            .filter((element) => isVisible(element));
          const submitButton = buttons.find((element) => {
            const label = normalize(
              element.getAttribute('aria-label') ||
              element.getAttribute('title') ||
              element.innerText
            ).toLowerCase();
            return (
              label.includes('submit') ||
              label.includes('send') ||
              label.includes('ask') ||
              label.includes('検索') ||
              label.includes('送信')
            );
          });

          if (submitButton) {
            submitButton.click();
            return 'SUBMITTED';
          }

          input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', which: 13, keyCode: 13, bubbles: true }));
          input.dispatchEvent(new KeyboardEvent('keypress', { key: 'Enter', code: 'Enter', which: 13, keyCode: 13, bubbles: true }));
          input.dispatchEvent(new KeyboardEvent('keyup', { key: 'Enter', code: 'Enter', which: 13, keyCode: 13, bubbles: true }));
          return 'SUBMITTED';
        })();
        """#
        .replacingOccurrences(of: "__QUERY__", with: queryLiteral)
    }

    private static let summaryExtractionScript = #"""
    (() => {
      const normalize = (value) => (value || '')
        .replace(/\u00a0/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();

      const isVisible = (element) => {
        if (!(element instanceof HTMLElement)) return false;
        const style = window.getComputedStyle(element);
        return style.display !== 'none' && style.visibility !== 'hidden';
      };

      const includesBadFragment = (text) => {
        const normalized = normalize(text).toLowerCase();
        if (!normalized) return true;
        return [
          'ページの操作',
          'フッター',
          'footer',
          'フィルタとトピック',
          'filters and topics',
          'ユーザー補助',
          'アクセシビリティ',
          'メイン コンテンツに移動',
          'ログイン',
          '検索設定',
          'プライバシー',
          '利用規約',
          '広告'
        ].some((fragment) => normalized.includes(fragment.toLowerCase()));
      };

      const markers = new Set(['AI による概要', 'AI Overview']);
      const headings = Array.from(document.querySelectorAll('h1,h2,h3,h4,h5,div,span'))
        .filter((element) => markers.has(normalize(element.innerText)));

      const collectFromContainer = (heading, container) => {
        const candidates = [];
        const elements = Array.from(container.querySelectorAll('div,span,p,li'));

        for (const element of elements) {
          if (!(element instanceof HTMLElement) || !isVisible(element)) continue;
          if (element === heading || heading.contains(element)) continue;
          if (element.closest('a,button,nav,footer,header,[role="button"]')) continue;

          const relation = heading.compareDocumentPosition(element);
          if (relation & Node.DOCUMENT_POSITION_PRECEDING) continue;

          const text = normalize(element.innerText);
          if (text.length < 40 || includesBadFragment(text)) continue;

          candidates.push(text);
          const joined = normalize(candidates.join(' '));
          if (joined.length >= 320 || candidates.length >= 3) {
            return joined;
          }
        }

        return normalize(candidates.join(' '));
      };

      const dedupe = (items) => items.filter((value, index, array) => value && array.indexOf(value) === index);

      const queryTokens = normalize(document.title)
        .toLowerCase()
        .split(/[^\\p{L}\\p{N}]+/u)
        .filter((token) => token.length >= 2);

      const looksLikeQueryOnly = (text) => {
        const lowered = normalize(text).toLowerCase();
        return queryTokens.length > 0 && (
          lowered === queryTokens.join(' ') ||
          lowered.endsWith(' 意味') ||
          lowered.endsWith(' meaning')
        );
      };

      const collectAIModeContent = (container) => {
        if (!(container instanceof HTMLElement) || !isVisible(container)) return '';

        const blocks = [];
        const elements = Array.from(container.querySelectorAll('h1,h2,h3,h4,p,li,tr,dt,dd'));

        for (const element of elements) {
          if (!(element instanceof HTMLElement) || !isVisible(element)) continue;
          if (element.closest('nav,footer,header,button,[role="button"],form,aside')) continue;

          const text = normalize(element.innerText);
          if (text.length < 16 || includesBadFragment(text) || looksLikeQueryOnly(text)) continue;
          if (blocks.some((existing) => existing === text || existing.includes(text) || text.includes(existing))) continue;

          blocks.push(text);
          const joined = normalize(blocks.join('\n'));
          if (joined.length >= 1400 || blocks.length >= 14) {
            return joined;
          }
        }

        return normalize(blocks.join('\n'));
      };

      const aiModeSelectors = [
        'main',
        'article',
        '[role="main"]',
        '[data-attrid="title"]'
      ];
      for (const selector of aiModeSelectors) {
        const containers = selector === '[data-attrid="title"]'
          ? Array.from(document.querySelectorAll(selector)).map((node) => node.closest('main,article,[role="main"],section,div')).filter(Boolean)
          : Array.from(document.querySelectorAll(selector));

        for (const container of dedupe(containers)) {
          const summary = collectAIModeContent(container);
          const loweredSummary = summary.toLowerCase();
          const hasQueryToken = queryTokens.length === 0 || queryTokens.some((token) => loweredSummary.includes(token));
          const looksStructured = /\\d+[\\.．]/.test(summary) || summary.includes('とは') || summary.includes('分類');
          if (summary.length >= 120 && hasQueryToken && looksStructured) {
            return `AI::${summary}`;
          }
        }
      }

      for (const heading of headings) {
        let container = heading.parentElement;
        for (let depth = 0; depth < 6 && container; depth += 1, container = container.parentElement) {
          if (!isVisible(container)) continue;
          const summary = collectFromContainer(heading, container);
          if (summary.length >= 40 && !includesBadFragment(summary)) {
            return `AI::${summary}`;
          }
        }
      }

      const translationTarget = normalize(document.querySelector('#tw-target-text')?.innerText);
      if (translationTarget && translationTarget !== '翻訳') {
        const bilingual = Array.from(document.querySelectorAll('.tw-bilingual-entry'))
          .map((element) => normalize(element.innerText))
          .filter((text) => text && text !== translationTarget && text.length <= 80)
          .slice(0, 3);

        const combined = [translationTarget, ...bilingual].filter((value, index, array) => array.indexOf(value) === index);
        if (combined.length > 0) {
          return `TRANSLATE::${combined.join(' / ')}`;
        }
      }

      const snippetSelectorGroups = [
        {
          selectors: [
            '[data-dobid="dfn"]',
            '[data-attrid="wa:/description"]',
            '[data-dic] [jsname="pcRaIe"]'
          ],
          minimumLength: 8
        },
        {
          selectors: ['.VwiC3b', '.yXK7lf', '.aCOpRe'],
          minimumLength: 20
        }
      ];
      for (const group of snippetSelectorGroups) {
        const candidate = group.selectors
          .flatMap((selector) => Array.from(document.querySelectorAll(selector)))
          .map((element) => normalize(element.innerText))
          .find((text) => text.length >= group.minimumLength && !includesBadFragment(text));
        if (candidate) {
          return `SNIPPET::${candidate}`;
        }
      }

      return '';
    })();
    """#

    private func finish(with summary: MeaningLookupSummary) {
        let continuation = continuation
        cleanup()
        continuation?.resume(returning: summary)
    }

    private func failIfPending(_ error: Error) {
        guard continuation != nil else { return }
        let continuation = continuation
        cleanup()
        continuation?.resume(throwing: error)
    }

    private func cancelPending(with error: Error) {
        guard continuation != nil else {
            cleanup()
            return
        }
        let continuation = continuation
        cleanup()
        continuation?.resume(throwing: error)
    }

    private func cleanup() {
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        currentQuery = nil
        hasSubmittedPrompt = false
        continuation = nil
    }

    private static func sanitizeExtractedSummary(_ summary: String, query: String?) -> MeaningLookupSummary? {
        let parts = summary.split(separator: "::", maxSplits: 1).map(String.init)
        let source = MeaningSummarySource(rawValue: parts.count == 2 ? parts[0] : "AI")
        let payload = parts.count == 2 ? parts[1] : summary
        let normalized = normalizeLine(payload)

        guard isLikelySummary(normalized, query: query, source: source) else {
            return nil
        }
        return MeaningLookupSummary(text: normalized, source: source)
    }

    private static func extractSummary(from plainText: String, query: String?) -> MeaningLookupSummary? {
        let lines = plainText
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: .newlines)
            .map(Self.normalizeLine(_:))
            .filter { !$0.isEmpty }

        if let markerIndex = lines.firstIndex(where: isSummaryMarker(_:)) {
            var collected: [String] = []
            for line in lines.dropFirst(markerIndex + 1) {
                if isStopLine(line) {
                    if !collected.isEmpty {
                        break
                    }
                    continue
                }

                collected.append(line)
                let joined = collected.joined(separator: " ")
                if joined.count >= 280 || collected.count >= 4 {
                    break
                }
            }

            let summary = collected.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard isLikelySummary(summary, query: query, source: .ai) else {
                return nil
            }

            return MeaningLookupSummary(text: summary, source: .ai)
        }

        return extractFallbackMeaning(from: lines, query: query)
    }

    private static func isLikelySummary(_ summary: String, query: String?, source: MeaningSummarySource) -> Bool {
        let normalized = normalizeLine(summary)
        switch source {
        case .translate:
            guard normalized.count >= 2 else { return false }
        case .snippet:
            guard normalized.count >= 8 else { return false }
        case .ai:
            guard normalized.count >= 40 else { return false }
        }

        let lowered = normalized.lowercased()
        let bannedFragments = [
            "ページの操作",
            "フッターのリンク",
            "footer links",
            "フィルタとトピック",
            "filters and topics",
            "ユーザー補助",
            "アクセシビリティ",
            "メイン コンテンツに移動",
            "ログイン",
            "検索設定",
            "プライバシー",
            "利用規約"
        ]
        if bannedFragments.contains(where: { lowered.contains($0.lowercased()) }) {
            return false
        }

        if source == .ai, let query {
            let queryTokens = query
                .lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
                .filter { $0.count >= 4 }

            if !queryTokens.isEmpty, !queryTokens.contains(where: lowered.contains) {
                return false
            }
        }

        return true
    }

    private static func normalizeLine(_ line: String) -> String {
        line
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func javaScriptStringLiteral(_ value: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [value], options: [])
        guard let data,
              let arrayLiteral = String(data: data, encoding: .utf8),
              arrayLiteral.count >= 2 else {
            return "\"\""
        }
        return String(arrayLiteral.dropFirst().dropLast())
    }

    private static func extractFallbackMeaning(from lines: [String], query: String?) -> MeaningLookupSummary? {
        let anchorIndices: [Int]
        if let query, !query.isEmpty {
            let loweredQuery = query.lowercased()
            anchorIndices = lines.enumerated()
                .filter { $0.element.lowercased().contains(loweredQuery) }
                .map(\.offset)
        } else {
            anchorIndices = []
        }

        let searchStarts = anchorIndices.isEmpty ? [0] : Array(anchorIndices.prefix(3))
        for start in searchStarts {
            let upperBound = min(lines.count, start + 12)
            for line in lines[start..<upperBound] {
                guard let candidate = classifyFallbackLine(line, query: query) else {
                    continue
                }
                return candidate
            }
        }

        return lines.compactMap { classifyFallbackLine($0, query: query) }.first
    }

    private static func classifyFallbackLine(_ line: String, query: String?) -> MeaningLookupSummary? {
        let normalized = normalizeLine(line)
        guard !normalized.isEmpty,
              !isStopLine(normalized),
              !looksLikeChrome(normalized),
              !looksLikeQueryLine(normalized, query: query) else {
            return nil
        }

        let containsJapanese = normalized.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value) ||
            (0x4E00...0x9FFF).contains(scalar.value)
        }

        let lowered = normalized.lowercased()
        let queryTokens = queryTokenCandidates(from: query)
        let containsQueryToken = !queryTokens.isEmpty && queryTokens.contains(where: lowered.contains)
        let hasDefinitionMarker =
            normalized.contains("、") ||
            normalized.contains("。") ||
            normalized.contains("/") ||
            normalized.contains("とは") ||
            normalized.contains("を意味") ||
            normalized.contains("のこと") ||
            normalized.contains("の一種") ||
            normalized.contains("を指")
        let queryContainsJapanese = containsJapaneseText(query)
        let looksLikeShortTranslation =
            normalized.count <= 24 &&
            !queryContainsJapanese &&
            containsJapanese &&
            !normalized.contains(" ")

        let looksLikeMeaning = containsJapanese && (
            hasDefinitionMarker ||
            containsQueryToken ||
            looksLikeShortTranslation
        )
        guard looksLikeMeaning else {
            return nil
        }

        guard isLikelySummary(normalized, query: query, source: .snippet) else {
            return nil
        }
        return MeaningLookupSummary(text: normalized, source: .snippet)
    }

    private static func looksLikeChrome(_ line: String) -> Bool {
        let lowered = line.lowercased()
        let badFragments = [
            "ページの操作",
            "フッターのリンク",
            "footer links",
            "フィルタとトピック",
            "filters and topics",
            "ユーザー補助",
            "アクセシビリティ",
            "メイン コンテンツに移動",
            "ログイン",
            "検索設定",
            "プライバシー",
            "利用規約",
            "http://",
            "https://",
            ".com",
            ".jp"
        ]
        return badFragments.contains(where: { lowered.contains($0) })
    }

    private static func looksLikeQueryLine(_ line: String, query: String?) -> Bool {
        guard let query, !query.isEmpty else {
            return line == "意味"
        }

        let loweredLine = line.lowercased()
        let loweredQuery = query.lowercased()
        return loweredLine == loweredQuery || loweredLine == "\(loweredQuery)"
    }

    private static func isSummaryMarker(_ line: String) -> Bool {
        let lowered = line.lowercased()
        return lowered == "ai による概要" || lowered == "ai overview"
    }

    private static func isStopLine(_ line: String) -> Bool {
        let exactStops: Set<String> = [
            "さらに表示",
            "さらに見る",
            "もっと見る",
            "関連する質問",
            "ページの操作",
            "フッターのリンク",
            "フィルタとトピック",
            "ユーザー補助のリンク",
            "メイン コンテンツに移動",
            "すべて",
            "画像",
            "動画",
            "地図",
            "ニュース",
            "書籍",
            "ショッピング"
        ]
        if exactStops.contains(line) {
            return true
        }

        let prefixStops = [
            "提供",
            "ソース",
            "参照",
            "フィードバック",
            "広告"
        ]
        return prefixStops.contains { line.hasPrefix($0) }
    }

    private static func queryTokenCandidates(from query: String?) -> [String] {
        guard let query else { return [] }
        return query
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count >= 2 }
    }

    private static func containsJapaneseText(_ value: String?) -> Bool {
        guard let value else { return false }
        return value.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value) ||
            (0x4E00...0x9FFF).contains(scalar.value)
        }
    }
}

@MainActor
private final class SelectionLookupViewModel: ObservableObject {
    @Published var selectedText: String = ""
    @Published var searchURL: URL?

    func present(context: SelectedTextContext) {
        selectedText = context.text
        searchURL = GoogleMeaningSummaryExtractor.makeSearchURL(for: context.text)
    }

    func openInBrowser() {
        guard let searchURL else { return }
        NSWorkspace.shared.open(searchURL)
    }

    func reset() {
        searchURL = nil
    }
}

private struct SelectionLookupWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        guard webView.url != url else { return }
        webView.load(URLRequest(url: url))
    }
}

private struct SelectionLookupView: View {
    @ObservedObject var viewModel: SelectionLookupViewModel
    let onCloseRequested: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {

                    Text(viewModel.selectedText)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Button {
                    viewModel.openInBrowser()
                } label: {
                    Image(systemName: "safari")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.76))
                .help("Open in Browser")

                Button {
                    onCloseRequested()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.76))
                .help("Close")
            }

            if let searchURL = viewModel.searchURL {
                SelectionLookupWebView(url: searchURL)
                    .frame(minHeight: 520)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.9))
                    Text("Google を開いています...")
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, minHeight: 520, alignment: .center)
            }

        }
        .padding(16)
        .frame(width: 860)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.97),
                            Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.98)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 18, y: 10)
        .preferredColorScheme(.dark)
    }
}

@MainActor
private final class GoogleAISessionSetupWindowController: NSWindowController, NSWindowDelegate {
    private let webView: WKWebView
    var onDismiss: (() -> Void)?

    init() {
        let sessionStore = GoogleAISessionStore.shared
        let webView = WKWebView(frame: .zero, configuration: sessionStore.makeConfiguration())
        sessionStore.configure(webView)
        self.webView = webView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Google AI Mode Setup"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = webView

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        if let url = GoogleAISessionStore.shared.makeAIModeURL() {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            request.setValue("ja-JP,ja;q=0.9,en-US;q=0.8,en;q=0.7", forHTTPHeaderField: "Accept-Language")
            webView.load(request)
        }

        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        onDismiss?()
    }
}

private final class SelectionLookupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SelectionLookupWindowController: NSWindowController, NSWindowDelegate {
    private let viewModel = SelectionLookupViewModel()
    private weak var previouslyActiveApplication: NSRunningApplication?
    private var isHiding = false

    init() {
        let host = NSHostingController(
            rootView: SelectionLookupView(
                viewModel: viewModel,
                onCloseRequested: {}
            )
        )

        let panel = SelectionLookupPanel(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.contentViewController = host

        super.init(window: panel)

        host.rootView = SelectionLookupView(
            viewModel: viewModel,
            onCloseRequested: { [weak self] in
                self?.hide()
            }
        )

        panel.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(for context: SelectedTextContext) {
        guard let window else { return }

        capturePreviouslyActiveApplication()
        viewModel.present(context: context)
        positionWindow(anchoredTo: context.anchorRect)

        isHiding = false
        window.alphaValue = 0.0
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0.12
            window.animator().alphaValue = 1.0
        }
    }

    func hide() {
        guard let window, window.isVisible, !isHiding else { return }
        isHiding = true

        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0.14
            window.animator().alphaValue = 0.0
        } completionHandler: {
            Task { @MainActor in
                window.orderOut(nil)
                self.viewModel.reset()
                self.isHiding = false
                self.restorePreviouslyActiveApplicationIfNeeded()
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func positionWindow(anchoredTo anchorRect: CGRect) {
        guard let window else { return }

        let size = window.frame.size
        let anchorPoint = CGPoint(x: anchorRect.midX, y: anchorRect.midY)
        let screen = screenContaining(point: anchorPoint) ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSScreen.screens.reduce(into: CGRect.null) { partial, screen in
            partial = partial.union(screen.visibleFrame)
        }

        let horizontalPadding: CGFloat = 12
        let verticalPadding: CGFloat = 12
        let gap: CGFloat = 14
        let boundedFrame = visibleFrame.insetBy(dx: horizontalPadding, dy: verticalPadding)
        let exclusionRect = anchorRect.insetBy(dx: -gap, dy: -gap)

        func clamp(_ value: CGFloat, min minimum: CGFloat, max maximum: CGFloat) -> CGFloat {
            min(max(value, minimum), maximum)
        }

        func clampedOrigin(x: CGFloat, y: CGFloat) -> CGPoint {
            let minimumX = boundedFrame.minX
            let maximumX = max(minimumX, boundedFrame.maxX - size.width)
            let minimumY = boundedFrame.minY
            let maximumY = max(minimumY, boundedFrame.maxY - size.height)
            return CGPoint(
                x: clamp(x, min: minimumX, max: maximumX),
                y: clamp(y, min: minimumY, max: maximumY)
            )
        }

        func overlapArea(with rect: CGRect) -> CGFloat {
            guard rect.intersects(exclusionRect) else { return 0 }
            return rect.intersection(exclusionRect).width * rect.intersection(exclusionRect).height
        }

        let spaceAbove = boundedFrame.maxY - anchorRect.maxY
        let spaceBelow = anchorRect.minY - boundedFrame.minY
        let spaceRight = boundedFrame.maxX - anchorRect.maxX
        let spaceLeft = anchorRect.minX - boundedFrame.minX

        let verticalCandidates: [(String, CGPoint)] = spaceAbove >= spaceBelow
            ? [
                ("above", CGPoint(x: anchorPoint.x - (size.width / 2), y: anchorRect.maxY + gap)),
                ("below", CGPoint(x: anchorPoint.x - (size.width / 2), y: anchorRect.minY - size.height - gap))
            ]
            : [
                ("below", CGPoint(x: anchorPoint.x - (size.width / 2), y: anchorRect.minY - size.height - gap)),
                ("above", CGPoint(x: anchorPoint.x - (size.width / 2), y: anchorRect.maxY + gap))
            ]

        let horizontalCandidates: [(String, CGPoint)] = spaceRight >= spaceLeft
            ? [
                ("right", CGPoint(x: anchorRect.maxX + gap, y: anchorPoint.y - (size.height / 2))),
                ("left", CGPoint(x: anchorRect.minX - size.width - gap, y: anchorPoint.y - (size.height / 2)))
            ]
            : [
                ("left", CGPoint(x: anchorRect.minX - size.width - gap, y: anchorPoint.y - (size.height / 2))),
                ("right", CGPoint(x: anchorRect.maxX + gap, y: anchorPoint.y - (size.height / 2)))
            ]

        let orderedCandidates = verticalCandidates + horizontalCandidates
        var bestFrame: CGRect?
        var bestOverlap = CGFloat.greatestFiniteMagnitude

        for (_, preferredOrigin) in orderedCandidates {
            let origin = clampedOrigin(x: preferredOrigin.x, y: preferredOrigin.y)
            let frame = CGRect(origin: origin, size: size)
            let overlap = overlapArea(with: frame)

            if overlap == 0 {
                window.setFrameOrigin(origin)
                return
            }

            if overlap < bestOverlap {
                bestOverlap = overlap
                bestFrame = frame
            }
        }

        window.setFrameOrigin(bestFrame?.origin ?? clampedOrigin(
            x: anchorPoint.x - (size.width / 2),
            y: anchorRect.maxY + gap
        ))
    }

    private func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.visibleFrame.contains(point) || $0.frame.contains(point) }
    }

    private func capturePreviouslyActiveApplication() {
        let currentApp = NSRunningApplication.current
        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication,
              frontmostApplication != currentApp else {
            previouslyActiveApplication = nil
            return
        }
        previouslyActiveApplication = frontmostApplication
    }

    private func restorePreviouslyActiveApplicationIfNeeded() {
        guard let previouslyActiveApplication,
              !previouslyActiveApplication.isTerminated else {
            return
        }
        previouslyActiveApplication.activate(options: [])
    }
}
