import WebKit
import XCTest
@testable import Lilo

/// `make script-bench`: what the scripts Lilo injects cost a page, from the filter tables the app last built (the directory in
/// LILO_SCRIPT_BENCH_TABLES), written to the path in LILO_SCRIPT_BENCH. Skipped otherwise.
@MainActor
final class InjectedScriptsBenchmarkTests: XCTestCase {
    private let runs = 12

    func testReportWhatTheInjectedScriptsCostAPage() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["LILO_SCRIPT_BENCH"], let tables = env["LILO_SCRIPT_BENCH_TABLES"] else {
            throw XCTSkip("Run by make script-bench")
        }
        func table(_ name: String) throws -> String {
            try String(contentsOf: URL(fileURLWithPath: tables).appendingPathComponent("filter-\(name).json"), encoding: .utf8)
        }
        let cosmetic = try table("generic-cosmetics"), sites = try table("site-cosmetics"), procedural = try table("procedural")
        let scripts = WKEngineFactory.makeFilterScripts(cosmetic: cosmetic, sites: sites, scriptlets: try table("scriptlets"),
                                                        procedural: procedural)
        // A host with `:has-text()` rules, so the feed also pays for procedural cosmetics, and generic ones on (no `@@`).
        let proceduralHosts = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(procedural.utf8)) as? [String: Any])
        let siteHosts = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sites.utf8)) as? [String: [String]])
        let host = try XCTUnwrap(proceduralHosts.keys.sorted().first {
            !$0.hasSuffix(".*") && String(describing: proceduralHosts[$0]!).contains(":has-text(") && siteHosts[$0]?.contains("@@") != true
        })
        let classes = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(cosmetic.utf8)) as? [String: Any])?["classes"] as? String)
        let adClasses = Array(classes.split(separator: " ").prefix(64).map(String.init))

        // WebContent processes started for this run measure its memory; anything already running belongs to the browser.
        let webContentPidsAtStart = webContentPids()
        let plain = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        // Tabs and factories stay alive for the whole run: the web views go with them.
        let bridgesFactory = WKEngineFactory(), bridgesTab = bridgesFactory.createTab(configuration: .init())
        let factory = WKEngineFactory(), liloTab = factory.createTab(configuration: .init())
        var rulesTag: String?, rules: String?
        if env["LILO_SCRIPT_BENCH_RULES"] == "1" {
            rulesTag = try String(contentsOf: URL(fileURLWithPath: tables).appendingPathComponent("filter-rules.tag"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            rules = try String(contentsOf: URL(fileURLWithPath: tables).appendingPathComponent("filter-rules.json"), encoding: .utf8)
        }
        factory.setFilterTables(rulesTag: rulesTag, rules: rules, scripts: scripts)
        if rules != nil { await factory.rebuildBlocker(allowlist: BlockerAllowlist()) }
        let bridges = bridgesTab.wkWebView, lilo = liloTab.wkWebView
        defer { withExtendedLifetime((bridgesFactory, bridgesTab, factory, liloTab)) {} }

        // Optional `name=path` extension columns, separated by `|`: manifest content scripts included, so the
        // frame cost of a password manager or a userscript extension can be compared with the scriptless columns.
        var extensionColumns: [(label: String, webView: WKWebView, controller: WKWebExtensionController, context: WKWebExtensionContext)] = []
        for spec in (env["LILO_SCRIPT_BENCH_EXTENSIONS"] ?? "").split(separator: "|") {
            let parts = spec.split(separator: "=", maxSplits: 1).map(String.init)
            let path = try XCTUnwrap(parts.last)
            let label = parts.count == 2 ? parts[0] : URL(fileURLWithPath: path).lastPathComponent
            let webExtension = try await WKWebExtension(resourceBaseURL: URL(fileURLWithPath: path, isDirectory: true))
            let controller = WKWebExtensionController(configuration: WKWebExtensionController.Configuration(identifier: UUID()))
            let context = WKWebExtensionContext(for: webExtension)
            let identifier = UUID().uuidString.lowercased()
            // WebKit derives the base URL from the unique identifier; setting baseURL trips its assertion.
            context.uniqueIdentifier = identifier
            webExtension.requestedPermissions.forEach { context.setPermissionStatus(.grantedExplicitly, for: $0) }
            webExtension.allRequestedMatchPatterns.forEach { context.setPermissionStatus(.grantedExplicitly, for: $0) }
            try controller.load(context)
            let configuration = WKWebViewConfiguration()
            configuration.webExtensionController = controller
            extensionColumns.append((label, WKWebView(frame: .zero, configuration: configuration), controller, context))
        }
        defer { withExtendedLifetime(extensionColumns) {} }

        // Optional split of the filter columns: blank frames separate the all-frames scriptlet path from
        // cosmetics and procedural filtering, which are main-frame-only.
        var filterSplitColumns: [(label: String, webView: WKWebView, factory: WKEngineFactory, tab: WKWebViewTab)] = []
        if env["LILO_SCRIPT_BENCH_FILTER_SPLIT"] == "1" {
            func filterColumn(_ label: String, scripts: WKEngineFactory.FilterScripts) -> (String, WKWebView, WKEngineFactory, WKWebViewTab) {
                let splitFactory = WKEngineFactory(), tab = splitFactory.createTab(configuration: .init())
                splitFactory.setFilterTables(rulesTag: nil, rules: nil, scripts: scripts)
                return (label, tab.wkWebView, splitFactory, tab)
            }
            filterSplitColumns = [
                filterColumn("noscript", scripts: .init(genericCosmetics: scripts.genericCosmetics, procedural: scripts.procedural, scriptlets: nil)),
                filterColumn("script", scripts: .init(genericCosmetics: nil, procedural: nil, scriptlets: scripts.scriptlets))
            ]
        }
        defer { withExtendedLifetime(filterSplitColumns) {} }

        // Optional controlled user-script columns: fixed cost per script, the cost of a named world, and the
        // difference between scanning bytes and executing them. These isolate what the production columns bundle together.
        var userScriptColumns: [(label: String, webView: WKWebView)] = []
        if env["LILO_SCRIPT_BENCH_USER_SCRIPTS"] == "1" {
            func userScriptColumn(_ label: String, sources: [String], world: WKContentWorld) -> (String, WKWebView) {
                let configuration = WKWebViewConfiguration()
                for source in sources {
                    configuration.userContentController.addUserScript(
                        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
                    )
                }
                return (label, WKWebView(frame: .zero, configuration: configuration))
            }
            /// One script per world: the retained cost of worlds and of scripts, apart.
            func multiWorldColumn(_ label: String, worlds: [WKContentWorld]) -> (String, WKWebView) {
                let configuration = WKWebViewConfiguration()
                for world in worlds {
                    configuration.userContentController.addUserScript(
                        WKUserScript(source: "(function(){})();", injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
                    )
                }
                return (label, WKWebView(frame: .zero, configuration: configuration))
            }
            let empty = "(function(){})();"
            let namedWorld = WKContentWorld.world(name: "bench-bridge")
            let comment72 = "/*" + String(repeating: "c", count: 72_000) + "*/"
            let executable72 = "var benchSink=0;" + String(repeating: "benchSink+=1;", count: 4_600)
            let uncalled72 = "(function(){var benchSink=0;" + String(repeating: "benchSink+=1;", count: 4_600) + "});"
            let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let scriptletsURL = Bundle.appResourceURL("Scriptlets", extension: "js")
                ?? repository.appendingPathComponent("Lilo/ContentBlocker/Scriptlets.js")
            let scriptletsSource = try String(contentsOf: scriptletsURL, encoding: .utf8)
            userScriptColumns = [
                userScriptColumn("u1", sources: [empty], world: .page),
                userScriptColumn("u4", sources: Array(repeating: empty, count: 4), world: .page),
                userScriptColumn("w1", sources: [empty], world: namedWorld),
                userScriptColumn("w4", sources: Array(repeating: empty, count: 4), world: namedWorld),
                userScriptColumn("c72", sources: [comment72], world: .page),
                userScriptColumn("l72", sources: [uncalled72], world: .page),
                userScriptColumn("x72", sources: [executable72], world: .page),
                userScriptColumn("sjs", sources: [scriptletsSource], world: .page),
                // Retention attribution: does a kept frame hold a world realm, a script's objects, or the script source itself?
                userScriptColumn("p0", sources: [], world: .page),
                userScriptColumn("p1", sources: [empty], world: .page),
                userScriptColumn("p2", sources: [empty, empty], world: .page),
                userScriptColumn("p4", sources: Array(repeating: empty, count: 4), world: .page),
                userScriptColumn("p8", sources: Array(repeating: empty, count: 8), world: .page),
                userScriptColumn("pw2", sources: [empty], world: WKContentWorld.world(name: "bench-pw2")),
                userScriptColumn("pw3", sources: [empty], world: WKContentWorld.world(name: "bench-pw3")),
                // One script in each of three distinct worlds: worlds or scripts, which one scales the retained cost?
                userScriptColumn("w3", sources: [empty], world: WKContentWorld.world(name: "bench-w3a")),
                userScriptColumn("w3b", sources: [empty], world: WKContentWorld.world(name: "bench-w3b")),
                userScriptColumn("w3c", sources: [empty], world: WKContentWorld.world(name: "bench-w3c")),
                multiWorldColumn("mw1", worlds: [WKContentWorld.world(name: "bench-mw1")]),
                multiWorldColumn("mw2", worlds: [WKContentWorld.world(name: "bench-mw1"), WKContentWorld.world(name: "bench-mw2")]),
                multiWorldColumn("mw3", worlds: [WKContentWorld.world(name: "bench-mw1"), WKContentWorld.world(name: "bench-mw2"), WKContentWorld.world(name: "bench-mw3")]),
                userScriptColumn("src1k", sources: ["/*" + String(repeating: "s", count: 1_000) + "*/"], world: .page),
                userScriptColumn("src72k", sources: [comment72], world: .page),
                userScriptColumn("src720k", sources: ["/*" + String(repeating: "s", count: 720_000) + "*/"], world: .page)
            ]
        }
        defer { withExtendedLifetime(userScriptColumns) {} }

        // Optional PageWorld split: the toolkit alone against halves of the module list, so the bridges column's
        // cost can be attributed before anything is optimized.
        var pageWorldColumns: [(label: String, webView: WKWebView)] = []
        if env["LILO_SCRIPT_BENCH_PAGEWORLD"] == "1" {
            let modules = [
                ("geo", GeolocationBridge.pageModule), ("notif", NotificationBridge.pageModule), ("serial", SerialBridge.pageModule),
                ("eyedropper", EyeDropperBridge.pageModule), ("tabshare", TabShareBridge.pageModule), ("media", WKWebViewTab.mediaControlModule),
                ("freezer", CooperativeFreezer.pageModule), ("webstore", WebstoreInstallHandler.pageModule), ("pip", DocumentPiPBridge.pageModule),
                ("capture", AgentCapture.consoleModule), ("rate", WKWebViewTab.liveRateModule), ("meet", DocumentPiPBridge.meetModule)
            ]
            func pageWorldColumn(_ label: String, modules: [String]) -> (String, WKWebView) {
                let configuration = WKWebViewConfiguration()
                PageWorld.install(modules, on: configuration.userContentController)
                return (label, WKWebView(frame: .zero, configuration: configuration))
            }
            if env["LILO_SCRIPT_BENCH_PAGEWORLD_PER_MODULE"] == "1" {
                // One column per module over the pw0 toolkit: each module's blank-frame price tag in ms and MB.
                pageWorldColumns = [pageWorldColumn("pw0", modules: [])]
                    + modules.map { pageWorldColumn("pw:\($0.0)", modules: [$0.1]) }
            } else {
                pageWorldColumns = [
                    pageWorldColumn("pw0", modules: []),
                    pageWorldColumn("pwh1", modules: modules.prefix(6).map(\.1)),
                    pageWorldColumn("pwh2", modules: modules.suffix(6).map(\.1))
                ]
            }
        }
        defer { withExtendedLifetime(pageWorldColumns) {} }

        // Optional buffer probes: does `webkit.buffers` conversion cost per frame, and does calling it once instead
        // of once per slice save anything? Decides whether the filter tables' reader expressions are worth hoisting.
        var bufferColumns: [(label: String, webView: WKWebView)] = []
        if env["LILO_SCRIPT_BENCH_BUFFER"] == "1", #available(macOS 27.0, *) {
            func bufferColumn(_ label: String, conversions: Int) throws -> (String, WKWebView) {
                let configuration = WKWebViewConfiguration()
                let world = WKContentWorld.world(name: "bench-buffer")
                let table = Data((0..<865_000).map { UInt8($0 % 200 + 32) })
                configuration.userContentController.addBuffer(table.bytes, name: "benchTable", to: world)
                let reads = (0..<4).map { i in
                    let reader = conversions == 1 ? "t" : "webkit.buffers.benchTable.asLatin1String()"
                    return "var v\(i) = \(reader).substr(\(i * 1000), 5000);"
                }.joined(separator: "\n")
                let source = conversions == 1 ? "var t = webkit.buffers.benchTable.asLatin1String();\n\(reads)" : reads
                configuration.userContentController.addUserScript(
                    WKUserScript(source: "(function(){\(source)})();", injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
                )
                return (label, WKWebView(frame: .zero, configuration: configuration))
            }
            bufferColumns = [try bufferColumn("buf4", conversions: 4), try bufferColumn("buf1", conversions: 1)]
        }
        defer { withExtendedLifetime(bufferColumns) {} }

        let base = try XCTUnwrap(URL(string: "https://\(host)/"))
        let nodeCount = Int(env["LILO_SCRIPT_BENCH_DOM_NODES"] ?? "") ?? 3000
        let paragraphs = String(repeating: "<p>Some article text that the page shows, long enough to read.</p>", count: nodeCount)
        let pages = [
            ("page load, no frame", "<p>bench</p>"),
            ("page load, 30 frames", String(repeating: #"<iframe srcdoc="<p>ad</p>"></iframe>"#, count: 30)),
            ("page load, large DOM", paragraphs)
        ]
        // YouTube's own scriptlets wrap methods it calls constantly and rewrite its inline scripts.
        let youtube = try XCTUnwrap(URL(string: "https://www.youtube.com/"))
        let inlineScripts = String(repeating: "<script>var data = '\(String(repeating: "x", count: 100_000))';</script>", count: 30)
        let framesOnly = env["LILO_SCRIPT_BENCH_FRAMES_ONLY"] == "1"
        // Memory attribution needs one column per run: every web view of a run shares WebContent processes, so a
        // multi-column RSS delta measures who held the shared process last, not who allocated it. ONLY=<label> keeps
        // just that column (plain/bridges/lilo or a diagnostic label); the report still carries every label, with
        // empty values for the skipped ones.
        let only = env["LILO_SCRIPT_BENCH_ONLY"]
        var rows: [(String, [Double])] = framesOnly ? [] : pages.map { ($0.0, []) } + [("feed, busy ms", []), ("feed, ad posts hidden", []),
                                                                    ("youtube, 30 inline scripts", []), ("youtube, appendChild x20k", []),
                                                                    ("youtube, stringify x20k", [])]
        let frameRows = rows.count
        rows += [("div x30, total", []), ("blank frame x30, total", []), ("blank frame, first", []),
                 ("blank frame, median", []), ("blank frame remove x30", []), ("srcdoc frame x30, total", []),
                 ("srcdoc frame, first", []), ("srcdoc frame, median", [])]
        let frameMeasurementCount = 8
        let labels = ["plain", "bridges", "lilo"] + filterSplitColumns.map(\.label) + userScriptColumns.map(\.label) + pageWorldColumns.map(\.label) + bufferColumns.map(\.label) + extensionColumns.map(\.label)
        let allWebViews = [plain, bridges, lilo] + filterSplitColumns.map(\.webView) + userScriptColumns.map(\.webView) + pageWorldColumns.map(\.webView) + bufferColumns.map(\.webView) + extensionColumns.map(\.webView)
        let selected = only.map { name in allWebViews.indices.filter { labels[$0] == name } } ?? Array(allWebViews.indices)
        if let only, selected.isEmpty { throw XCTSkip("LILO_SCRIPT_BENCH_ONLY=\(only) matches no column") }
        if framesOnly {
            // Round-robin the frame measurement and reverse the order every other round: thermal or system drift
            // then lands on every column instead of being read as the cost of the columns measured last.
            let windows = selected.map { allWebViews[$0] }.map { webView in
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: .borderless,
                                      backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = webView
                window.orderFrontRegardless()
                return window
            }
            var samples = allWebViews.map { _ in [[Double]]() }
            for column in selected {
                _ = try await loadTime(of: paragraphs, at: base, in: allWebViews[column])
                samples[column].append(try await frameInsertionCycle(in: allWebViews[column]))
            }
            for round in 0..<(runs - 1) {
                let order = round % 2 == 0 ? selected : selected.reversed()
                for column in order { samples[column].append(try await frameInsertionCycle(in: allWebViews[column])) }
            }
            for column in selected {
                for offset in 0..<frameMeasurementCount {
                    let values = samples[column].map { $0[offset] }.sorted().dropFirst().dropLast()
                    rows[frameRows + offset].1.append(values.reduce(0, +) / Double(values.count))
                }
            }
            if env["LILO_SCRIPT_BENCH_MEMORY"] == "1" {
                // Per-live-frame memory: blank frames a page keeps (as reCAPTCHA's working frames) each hold a realm with
                // everything injection put in it. The delta over 200 held frames is the cost times 200; the after-removal
                // delta is what teardown failed to hand back. Web processes for this run are the ones started after it did.
                let frameCount = Int(env["LILO_SCRIPT_BENCH_MEMORY_FRAMES"] ?? "") ?? 200
                rows += [("mem \(frameCount) live frames, MB", []), ("mem after remove, MB", [])]
                let memoryRows = rows.count - 2
                for webView in selected.map({ allWebViews[$0] }) {
                    let baseline = webContentMemory(excluding: webContentPidsAtStart)
                    // Allocation churn forces the GC before each measurement: without it the RSS holds whatever garbage the
                    // insertion run produced. It stays synchronous: a timer yield can be throttled in the background for minutes.
                    let forceGC = """
                        for (let i = 0; i < 15; i++) { const junk = []; for (let j = 0; j < 100000; j++) junk.push({ a: j }); }
                        """
                    _ = try await webView.callAsyncJavaScript("""
                        window.benchFrames = [];
                        for (let i = 0; i < \(frameCount); i++) { const f = document.createElement('iframe'); document.body.appendChild(f); benchFrames.push(f); }
                        \(forceGC)
                        return benchFrames.length;
                        """, contentWorld: .page)
                    try await Task.sleep(for: .seconds(1))
                    rows[memoryRows].1.append(webContentMemory(excluding: webContentPidsAtStart) - baseline)
                    _ = try await webView.callAsyncJavaScript("""
                        benchFrames.forEach(f => f.remove()); benchFrames = [];
                        \(forceGC)
                        return 0;
                        """, contentWorld: .page)
                    try await Task.sleep(for: .seconds(1))
                    rows[memoryRows + 1].1.append(webContentMemory(excluding: webContentPidsAtStart) - baseline)
                }
            }
            withExtendedLifetime(windows) {}
        } else {
        for column in selected {
            let webView = allWebViews[column]
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = webView
            window.orderFrontRegardless()
            if !framesOnly {
            for (row, page) in pages.enumerated() {
                rows[row].1.append(try await trimmedMean { try await self.loadTime(of: page.1, at: base, in: webView) })
            }
            rows[pages.count].1.append(try await trimmedMean {
                _ = try await self.loadTime(of: paragraphs, at: base, in: webView)
                return try await self.feedBusyTime(in: webView, classes: adClasses)
            })
            let hidden = try await webView.evaluateJavaScript(
                "[...document.querySelectorAll('section > div')].filter(post => getComputedStyle(post).display === 'none').length"
            )
            rows[pages.count + 1].1.append(try XCTUnwrap(hidden as? Double))
            rows[pages.count + 2].1.append(try await trimmedMean { try await self.loadTime(of: inlineScripts, at: youtube, in: webView) })
            var hot: [[Double]] = []
            for _ in 0..<runs {
                let times = try await webView.callAsyncJavaScript("""
                    const box = document.createElement('div'), state = { context: { client: { clientName: 'WEB', userAgent: 'Mozilla/5.0' } }, ids: [1, 2, 3] };
                    let start = performance.now();
                    for (let i = 0; i < 20000; i++) box.appendChild(document.createElement('span'));
                    const append = performance.now() - start;
                    start = performance.now();
                    for (let i = 0; i < 20000; i++) JSON.stringify(state);
                    return [append, performance.now() - start];
                    """, contentWorld: .page) as? [Double]
                hot.append(try XCTUnwrap(times))
            }
            for (offset, column) in [0, 1].enumerated() {
                let values = hot.map { $0[column] }.sorted().dropFirst().dropLast()
                rows[pages.count + 3 + offset].1.append(values.reduce(0, +) / Double(values.count))
            }
            }
            for (offset, value) in try await frameInsertionTimes(of: paragraphs, at: base, in: webView).enumerated() {
                rows[frameRows + offset].1.append(value)
            }
            window.close()
        }
        }

        let sizes = [scripts.scriptlets, scripts.genericCosmetics, scripts.procedural].map { "\(($0?.utf16.count ?? 0) / 1000)K" }
        var report = "Injected scripts on \(host), trimmed mean of \(runs) runs, ms\n"
        report += "scriptlets \(sizes[0]), generic cosmetics \(sizes[1]), procedural \(sizes[2]) chars\n"
        report += "".padding(toLength: 30, withPad: " ", startingAt: 0) + labels.map { String(($0 + "        ").prefix(8)) }.joined() + "\n"
        for (name, values) in rows {
            report += name.padding(toLength: 30, withPad: " ", startingAt: 0)
                + values.map { String(format: "%8.1f", $0) }.joined() + "\n"
        }
        try report.write(toFile: out, atomically: true, encoding: .utf8)
    }

    /// The mean without the extremes: WebKit rounds `performance.now()` to the millisecond, so a median would too.
    private func trimmedMean(_ measure: () async throws -> Double) async throws -> Double {
        _ = try await measure()
        var values: [Double] = []
        for _ in 0..<runs { values.append(try await measure()) }
        return values.sorted().dropFirst().dropLast().reduce(0, +) / Double(runs - 2)
    }

    /// Navigation start to the load event, which waits for every frame.
    private func loadTime(of body: String, at base: URL, in webView: WKWebView) async throws -> Double {
        // The run's own key: until the new document commits, the old one still answers.
        let run = UUID().uuidString
        webView.loadHTMLString("""
            <!doctype html><html><head><script>addEventListener('load', () => { window['\(run)'] = performance.now() })</script></head>
            <body>\(body)</body></html>
            """, baseURL: base)
        var time: Double?
        let loaded = await pollUntil(timeout: 20) {
            time = (try? await webView.evaluateJavaScript("window['\(run)']")) as? Double
            return time != nil
        }
        XCTAssertTrue(loaded)
        return try XCTUnwrap(time)
    }

    /// Synchronous frame insertion cost in a document large enough to make style and frame tree work visible. The first and
    /// median insertions are kept apart because the first frame pays one-time frame infrastructure costs the average hides.
    private func frameInsertionTimes(of body: String, at base: URL, in webView: WKWebView) async throws -> [Double] {
        func measure() async throws -> [Double] {
            try await frameInsertionSample(of: body, at: base, in: webView)
        }
        _ = try await measure()
        var samples: [[Double]] = []
        for _ in 0..<runs { samples.append(try await measure()) }
        return samples[0].indices.map { column in
            let values = samples.map { $0[column] }.sorted().dropFirst().dropLast()
            return values.reduce(0, +) / Double(values.count)
        }
    }

    private func frameInsertionSample(of body: String, at base: URL, in webView: WKWebView) async throws -> [Double] {
        _ = try await loadTime(of: body, at: base, in: webView)
        return try await frameInsertionCycle(in: webView)
    }

    /// One insert/remove round in the already loaded document. A short task after removal lets frame teardown finish
    /// before the next round, as it would between two scripts inserting frames on a real page.
    private func frameInsertionCycle(in webView: WKWebView) async throws -> [Double] {
        let heapObjects = Int(ProcessInfo.processInfo.environment["LILO_SCRIPT_BENCH_HEAP_OBJECTS"] ?? "") ?? 0
        let times = try await webView.callAsyncJavaScript("""
            if (!window.benchRetain) window.benchRetain = Array.from({ length: \(heapObjects) }, (_, i) => ({ i, text: 'retained benchmark object ' + i }));
            const insertion = (makeFrame, count = 30) => {
              const times = [], frames = [];
              const totalStart = performance.now();
              for (let i = 0; i < count; i++) {
                const frame = makeFrame();
                frames.push(frame);
                const start = performance.now();
                document.body.appendChild(frame);
                times.push(performance.now() - start);
              }
              const sorted = [...times].sort((a, b) => a - b);
              return { total: performance.now() - totalStart, first: times[0], median: sorted[(sorted.length / 2) | 0], frames };
            };
            const controlStart = performance.now();
            for (let i = 0; i < 30; i++) document.body.appendChild(document.createElement('div'));
            const control = performance.now() - controlStart;
            const removeFrames = frames => { for (const frame of frames) frame.remove(); };
            const blank = insertion(() => document.createElement('iframe'));
            const removeStart = performance.now();
            removeFrames(blank.frames);
            const remove = performance.now() - removeStart;
            const srcdoc = insertion(() => {
              const frame = document.createElement('iframe');
              frame.srcdoc = '<p>bench</p>';
              return frame;
            });
            removeFrames(srcdoc.frames);
            await new Promise(resolve => setTimeout(resolve, 30));
            return [control, blank.total, blank.first, blank.median, remove,
                    srcdoc.total, srcdoc.first, srcdoc.median];
            """, contentWorld: .page) as? [Double]
        return try XCTUnwrap(times)
    }

    /// Pids of every WebContent process, through `ps`: libproc's process listing needs no entitlement but is more code.
    private func webContentPids() -> Set<Int32> {
        webContentPS().compactMap { Int32($0.0) }.reduce(into: Set<Int32>()) { $0.insert($1) }
    }

    /// Total RSS in MB of WebContent processes not in `excluding`.
    private func webContentMemory(excluding pids: Set<Int32>) -> Double {
        webContentPS().filter { !pids.contains(Int32($0.0) ?? -1) }.map(\.1).reduce(0, +) / 1024
    }

    private func webContentPS() -> [(String, Double)] {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-eo", "pid,rss,comm"]
        task.standardOutput = pipe
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 3, parts[2].hasSuffix("WebContent") else { return nil }
                return (String(parts[0]), Double(parts[1]) ?? 0)
            }
        } catch { return [] }
    }

    /// An infinite feed: 100 batches of 40 posts, some with ad classes, 16 ms apart. The time the page's timers come back late
    /// is the time the page's thread spent on everything else: observers, cosmetic flushes, procedural passes, style and layout.
    private func feedBusyTime(in webView: WKWebView, classes: [String]) async throws -> Double {
        let result = try await webView.callAsyncJavaScript("""
            const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
            let busy = 0;
            for (let batch = 0; batch < 100; batch++) {
              const start = performance.now();
              const section = document.createElement('section');
              for (let i = 0; i < 40; i++) {
                const post = document.createElement('div');
                post.className = i % 4 ? 'post' : classes[(batch * 10 + i) % classes.length];
                post.innerHTML = '<div><div><span>Post ' + batch + '-' + i + ', Sponsored</span></div></div>';
                section.append(post);
              }
              document.body.append(section);
              await pause(16);
              busy += performance.now() - start - 16;
            }
            return busy;
            """, arguments: ["classes": classes], contentWorld: .page)
        return try XCTUnwrap(result as? Double)
    }
}
