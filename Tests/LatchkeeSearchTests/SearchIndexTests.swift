import Foundation
import LatchkeeCore
import Testing
@testable import LatchkeeModel
@testable import LatchkeeSearch

func ref(_ title: String, user: String = "", url: String = "", tags: [String] = [], id: UUID = UUID()) -> EntryReference {
    EntryReference(id: id, title: title, userName: user, url: url, tags: tags, groupPath: ["Root"])
}

func doc(_ title: String, user: String = "", url: String = "", tags: [String] = [], notes: String = "") -> SearchDocument {
    SearchDocument(reference: ref(title, user: user, url: url, tags: tags), notes: notes)
}

@Suite("Search index")
struct SearchIndexTests {
    static func titles(_ index: SearchIndex, _ query: String) async -> [String] {
        await index.search(query).map(\.reference.title)
    }

    @Test func emptyQueryReturnsEverythingByTitle() async {
        let index = SearchIndex(documents: [doc("zeta"), doc("Alpha"), doc("éclair")])
        #expect(await Self.titles(index, "  ") == ["Alpha", "éclair", "zeta"])
    }

    @Test func titleOutranksOtherFields() async {
        let index = SearchIndex(documents: [
            doc("Notes mention", notes: "uses github daily"),
            doc("Tagged", tags: ["github"]),
            doc("Login", user: "github-bot"),
            doc("Code host", url: "https://www.github.com/me"),
            doc("GitHub"),
        ])
        #expect(await Self.titles(index, "github") == ["GitHub", "Code host", "Login", "Tagged", "Notes mention"])
    }

    @Test func matchStrengthOrdersWithinAField() async {
        let index = SearchIndex(documents: [
            doc("my bank"),       // word prefix
            doc("Bank of Earth"), // field prefix
            doc("Databank"),      // substring
            doc("Big Arena Nook"), // b-a-n-k in order across words: subsequence
        ])
        #expect(await Self.titles(index, "bank") == ["Bank of Earth", "my bank", "Databank", "Big Arena Nook"])
    }

    @Test func subsequenceMatchesTitleAndHostOnly() async {
        let index = SearchIndex(documents: [
            doc("GitHub"),
            doc("Other", notes: "github"),
            doc("Mail", url: "gmail.com"),
        ])
        #expect(await Self.titles(index, "gthb") == ["GitHub"])
        #expect(await Self.titles(index, "gml") == ["Mail"])
    }

    @Test func everyTermMustMatch() async {
        let index = SearchIndex(documents: [
            doc("Work mail", user: "alice"),
            doc("Home mail", user: "bob"),
        ])
        #expect(await Self.titles(index, "mail alice") == ["Work mail"])
        #expect(await Self.titles(index, "mail carol").isEmpty)
    }

    @Test func foldsCaseDiacriticsAndWidth() async {
        let index = SearchIndex(documents: [doc("Café Crème"), doc("ＡＢＣ Bank")])
        #expect(await Self.titles(index, "cafe creme") == ["Café Crème"])
        #expect(await Self.titles(index, "CAFÉ") == ["Café Crème"])
        #expect(await Self.titles(index, "abc") == ["ＡＢＣ Bank"])
    }

    @Test(arguments: [
        ("https://www.example.com/login", "example.com"),
        ("example.org/path", "example.org"),
        ("http://sub.example.net:8080", "sub.example.net"),
        ("", ""),
        ("not a url at all", "not a url at all"),
    ])
    func hostExtraction(url: String, host: String) {
        #expect(SearchIndex.host(of: url) == host)
    }

    @Test func pathAndSchemeDoNotMatch() async {
        let index = SearchIndex(documents: [doc("Site", url: "https://example.com/secret-login")])
        #expect(await Self.titles(index, "secret").isEmpty)
        #expect(await Self.titles(index, "https").isEmpty)
    }

    @Test func limitAndClear() async {
        let index = SearchIndex(documents: (0..<10).map { doc("item \($0)") })
        #expect(await index.search("item", limit: 3).count == 3)
        await index.clear()
        #expect(await index.count == 0)
        #expect(await index.search("item").isEmpty)
    }

    @Test func notesAreSearchedButRankLowest() async {
        let index = SearchIndex(documents: [doc("Router", notes: "admin panel at 192.168.1.1"), doc("Admin tools")])
        #expect(await Self.titles(index, "admin") == ["Admin tools", "Router"])
    }

    @Test func buildsFromRealVault() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LatchkeeCoreTests/Fixtures/kxc-argon2d-aes.kdbx")
        let document = try await KDBX4Reader.open(data: Data(contentsOf: url), key: CompositeKey(password: "test"))
        let index = SearchIndex(vault: Vault(document: document))
        #expect(await index.count == 1)
        #expect(await Self.titles(index, "goog") == ["google.com"])
        #expect(await Self.titles(index, "ramprasad") == ["google.com"])
        #expect(await Self.titles(index, "nothing-like-this").isEmpty)
    }

    /// 5,000 entries under 5 ms (Goal 3 / NFR). Timing is only asserted in release
    /// builds: `LATCHKEE_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter SearchIndex`.
    @Test func fiveThousandEntries() async {
        let words = ["mail", "bank", "github", "work", "home", "cloud", "shop", "travel", "music", "phone"]
        let docs = (0..<5_000).map { i in
            doc("\(words[i % 10].capitalized) account \(i)", user: "user\(i)@example.com",
                url: "https://\(words[(i / 10) % 10])\(i).example.com", tags: [words[(i / 7) % 10]],
                notes: "Account number \(i * 7919) created for \(words[(i / 3) % 10]) purposes")
        }
        let index = SearchIndex(documents: docs)
        let clock = ContinuousClock()
        var hits = 0
        let elapsed = await clock.measure {
            hits = await index.search("bank acc").count
        }
        #expect(hits > 0)
        print("Search over 5,000 entries: \(elapsed)")
        if ProcessInfo.processInfo.environment["LATCHKEE_BENCH"] == "1" {
            #expect(elapsed < .milliseconds(5))
        }
    }
}
