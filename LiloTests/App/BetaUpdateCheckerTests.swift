import XCTest
@testable import Lilo

final class BetaUpdateCheckerTests: XCTestCase {
    let feed = Data("""
    [
      {"tag_name": "beta-9", "html_url": "https://github.com/example/fork/releases/tag/beta-9", "prerelease": true},
      {"tag_name": "beta-12", "html_url": "https://github.com/example/fork/releases/tag/beta-12", "prerelease": true},
      {"tag_name": "v1.2.3", "html_url": "https://github.com/example/fork/releases/tag/v1.2.3"},
      {"tag_name": "beta-10", "prerelease": true}
    ]
    """.utf8)

    func testPicksTheLargestBetaTagWhateverTheOrderAndSkipsVersions() throws {
        XCTAssertEqual(BetaUpdateChecker.newestTag(in: feed), "beta-12")
        XCTAssertNil(BetaUpdateChecker.newestTag(in: Data("[]".utf8)))
        XCTAssertNil(BetaUpdateChecker.newestTag(in: Data("not json".utf8)))
    }

    func testFindsTheReleasePageOfTheNewestTagOnly() {
        XCTAssertEqual(BetaUpdateChecker.releaseURL(in: feed, tag: "beta-12"), "https://github.com/example/fork/releases/tag/beta-12")
        XCTAssertEqual(BetaUpdateChecker.releaseURL(in: feed, tag: "beta-10"), "")
        XCTAssertEqual(BetaUpdateChecker.releaseURL(in: feed, tag: "beta-99"), "")
    }

    func testComparesBetaTagsByNumberNotStringOrder() {
        XCTAssertTrue(BetaUpdateChecker.isNewer("beta-12", than: "beta-9"))
        XCTAssertTrue(BetaUpdateChecker.isNewer("beta-100", than: "beta-99"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("beta-9", than: "beta-9"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("beta-9", than: "beta-10"))
        // Tags outside the beta-N scheme never count as newer.
        XCTAssertFalse(BetaUpdateChecker.isNewer("v2.0.0", than: "beta-9"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("beta-x", than: "beta-9"))
    }

    func testComparesDatedForkReleaseTagsByDateThenIteration() {
        XCTAssertTrue(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02-1", than: "v0.21.0-2026.12.02-0"))
        XCTAssertTrue(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02-0", than: "v0.21.0-2026.11.30-3"))
        XCTAssertTrue(BetaUpdateChecker.isNewer("v0.22.0-2026.01.01-0", than: "v0.21.0-2026.12.02-9"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02-1", than: "v0.21.0-2026.12.02-1"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02-0", than: "v0.21.0-2026.12.02-1"))
        // A dated release never compares against a beta, and malformed tags never count.
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02-1", than: "beta-9"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("beta-9", than: "v0.21.0-2026.12.02-1"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02", than: "v0.21.0-2026.12.02-1"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-20261202-1", than: "v0.21.0-2026.12.02-1"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-2026.13.40-1", than: "v0.21.0-2026.12.02-1"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02-100", than: "v0.21.0-2026.12.02-1"))
        XCTAssertFalse(BetaUpdateChecker.isNewer("v0.21.0-2026.12.02-x", than: "v0.21.0-2026.12.02-1"))
    }

    func testTheNewestTagStaysInTheInstalledBuildsScheme() {
        let mixed = Data("""
        [
          {"tag_name": "beta-164", "html_url": "https://github.com/example/fork/releases/tag/beta-164", "prerelease": true},
          {"tag_name": "v0.21.0-2026.12.02-1", "html_url": "https://github.com/example/fork/releases/tag/v0.21.0-2026.12.02-1"},
          {"tag_name": "v0.21.0-2026.12.02-0", "html_url": "https://github.com/example/fork/releases/tag/v0.21.0-2026.12.02-0"},
          {"tag_name": "v0.21.0-2026.11.30-3", "html_url": "https://github.com/example/fork/releases/tag/v0.21.0-2026.11.30-3"}
        ]
        """.utf8)
        // A beta install tracks beta tags; a dated install tracks dated tags, newest date and iteration first.
        XCTAssertEqual(BetaUpdateChecker.newestTag(in: mixed, like: "beta-9"), "beta-164")
        XCTAssertEqual(BetaUpdateChecker.newestTag(in: mixed, like: "v0.21.0-2026.11.30-3"), "v0.21.0-2026.12.02-1")
        // An unstamped build defaults to the beta scheme, as every existing install is one.
        XCTAssertEqual(BetaUpdateChecker.newestTag(in: mixed), "beta-164")
    }

    @MainActor func testAnUnusableFeedURLLeavesTheCheckerUnconfigured() {
        XCTAssertFalse(BetaUpdateChecker(feedURL: nil).isConfigured)
        XCTAssertFalse(BetaUpdateChecker(feedURL: "not a url").isConfigured)
        XCTAssertTrue(BetaUpdateChecker(feedURL: "https://updates.example.com/betas.json").isConfigured)
    }

    @MainActor func testAFeedURLOverrideWinsOverTheCompiledOneAndClearingRestoresIt() {
        UserDefaults.standard.removeObject(forKey: BetaUpdateChecker.feedURLOverrideKey)
        defer { UserDefaults.standard.removeObject(forKey: BetaUpdateChecker.feedURLOverrideKey) }
        let checker = BetaUpdateChecker(feedURL: "https://updates.example.com/betas.json")
        checker.setFeedURLOverride("https://fork.example.com/releases.json")
        XCTAssertEqual(checker.feedURL?.absoluteString, "https://fork.example.com/releases.json")
        checker.setFeedURLOverride("")
        XCTAssertEqual(checker.feedURL?.absoluteString, "https://updates.example.com/betas.json")
    }

    @MainActor func testTheStableChannelSkipsTheCheck() async {
        UserDefaults.standard.removeObject(forKey: BetaUpdateChecker.feedURLOverrideKey)
        defer { UserDefaults.standard.removeObject(forKey: BetaUpdateChecker.feedURLOverrideKey) }
        let checker = BetaUpdateChecker(feedURL: "https://updates.example.com/betas.json")
        checker.updateChannel = "stable"
        await checker.check()
        XCTAssertNil(checker.lastCheck)
    }

    @MainActor func testTheInstalledTagIsRememberedAcrossChecks() {
        UserDefaults.standard.removeObject(forKey: BetaUpdateChecker.installedTagKey)
        defer { UserDefaults.standard.removeObject(forKey: BetaUpdateChecker.installedTagKey) }
        let checker = BetaUpdateChecker(feedURL: "https://updates.example.com/betas.json")
        XCTAssertTrue(checker.installedTag.isEmpty)
        checker.installedTag = "beta-7"
        XCTAssertEqual(UserDefaults.standard.string(forKey: BetaUpdateChecker.installedTagKey), "beta-7")
    }
}
