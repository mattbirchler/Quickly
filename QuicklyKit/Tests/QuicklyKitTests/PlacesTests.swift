import Foundation
import Testing
@testable import QuicklyKit

struct PlacesTests {
    @Test func addressesAreRecognized() {
        let cases = [("birchtree.me", "https://birchtree.me"), ("Birchtree.me/blog/", "https://Birchtree.me/blog/"),
                     ("https://example.com/a?b=c#d", "https://example.com/a?b=c#d"), ("http://intranet.corp/wiki", "http://intranet.corp/wiki"),
                     ("localhost:3000", "http://localhost:3000"), ("192.168.1.1/admin", "http://192.168.1.1/admin"),
                     ("news.ycombinator.com", "https://news.ycombinator.com"), ("github.com/apple/swift", "https://github.com/apple/swift")]
        for (typed, url) in cases { #expect(WebAddress(typed)?.url.absoluteString == url, "\(typed)") }
        #expect(WebAddress("birchtree.me/blog/")?.display == "birchtree.me/blog")
        #expect(WebAddress("https://example.com")?.display == "example.com")
    }

    @Test func otherThingsAreNot() {
        for typed in ["safari", "1.5", "3.14 * 2", "notes.md", "build.zip", "readme.txt", "a.b", "localhost", "192.168.1.1", "10:30",
                      "birchtree.me is great", "..com", "foo..com", "v1.2.3", "e.g.", "https://", "file.swift", "example.com:port"] {
            #expect(WebAddress(typed) == nil, "\(typed)")
        }
    }

    @Test func onlyFoldersThatExistAreOffered() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let found = CommonFolders.scan(home: home.path)
        #expect(found.contains { $0.id == "folder:~/Downloads" && $0.url.path.hasSuffix("/Downloads") && $0.kind == .folder })
        #expect(found.contains { $0.id == "folder:~" && $0.title == "Home Folder" })
        #expect(!found.contains { $0.id == "folder:~/Documents" })
    }
}
