import Foundation
import Testing
@testable import Bax

struct UpdatesTests {
    private func answer(_ tag: String, page: String = Release.home + "tag/new", file: String = Release.home + "download/new/Bax.dmg") -> Data {
        Data(#"{"tag_name":"\#(tag)","html_url":"\#(page)","assets":[{"name":"notes.txt","browser_download_url":"x"},{"name":"Bax.dmg","browser_download_url":"\#(file)"}]}"#.utf8)
    }

    private func fresh(_ name: String = UUID().uuidString) throws -> (Updates, UserDefaults, String) {
        let saved = try #require(UserDefaults(suiteName: name))
        let updates = Updates(saved: saved)
        updates.current = "0.1.9"
        return (updates, saved, name)
    }

    @Test func readsOnlyItsOwnReleases() throws {
        let release = try #require(Release(answer: answer("v0.1.10")))
        #expect(release.version == "0.1.10")
        #expect(release.file?.lastPathComponent == "Bax.dmg")
        #expect(release.newer(than: "0.1.9"))
        #expect(!release.newer(than: "0.1.10"))
        #expect(!release.newer(than: "0.2.0"))
        #expect(!release.newer(than: ""))
        #expect(Release(answer: answer("v0.1.10", page: "https://example.com/bax")) == nil)
        #expect(Release(answer: answer("v0.1.10", file: "https://example.com/Bax.dmg"))?.file == nil)
        #expect(Release(answer: answer("nightly")) == nil)
        #expect(Release(answer: Data("{}".utf8)) == nil)
    }

    @Test func tellsOnceAndRemembers() async throws {
        let (updates, saved, name) = try fresh()
        defer { saved.removePersistentDomain(forName: name) }
        #expect(updates.on)
        #expect(updates.wait == 0)
        updates.ask = { self.answer("v0.2.0") }
        await updates.check()
        #expect(updates.notice?.version == "0.2.0")
        #expect(updates.wait > Updates.day - 60)

        let again = try fresh(name).0
        #expect(again.notice?.version == "0.2.0")
        again.skip()
        #expect(again.notice == nil)
        #expect(again.ready?.version == "0.2.0")
        #expect(try fresh(name).0.notice == nil)
        again.ask = { self.answer("v0.3.0") }
        await again.check()
        #expect(again.notice?.version == "0.3.0")
        again.current = "0.3.0"
        #expect(again.ready == nil)
    }

    @Test func staysQuietWhenOffOrOffline() async throws {
        let (updates, saved, name) = try fresh()
        defer { saved.removePersistentDomain(forName: name) }
        var asked = 0
        updates.ask = { asked += 1; throw URLError(.notConnectedToInternet) }
        updates.on = false
        updates.watch()
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked == 0)
        updates.on = true
        try await Task.sleep(for: .milliseconds(200))
        #expect(asked == 1)
        #expect(updates.failed)
        #expect(updates.notice == nil)
        #expect(updates.wait > 3000 && updates.wait <= 3600)
        updates.ask = { asked += 1; return self.answer("v0.2.0") }
        await updates.check()
        #expect(updates.notice != nil)
        updates.on = false
        #expect(updates.notice == nil)
        #expect(try !fresh(name).0.on)
    }
}
