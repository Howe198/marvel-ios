import Foundation

@main
struct SharedTVBoxFixture {
    static var passed = 0
    static func check(_ label: String, _ condition: @autoclosure () -> Bool) {
        guard condition() else { fatalError("FAIL: " + label) }
        passed += 1
        print("PASS: " + label)
    }
    static func data(_ value: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: value)
    }
    static func row(_ name: String, _ url: String, _ type: String = "tvbox_config") -> [String: Any] {
        ["name": name, "url": url, "type": type]
    }
    static func root(_ rows: [Any]) -> [String: Any] {
        ["schema": 1, "kind": "official_web_catalog", "items": [], "sources": [],
         "tvbox_subscriptions": rows]
    }
    static func site(_ name: String, _ api: String, _ type: Any = 1) -> [String: Any] {
        ["name": name, "api": api, "type": type]
    }
    static func main() {
        let good = (1...4).map { row("Config \($0)", "https://index.example.test/\($0).json") }
        let index = VodTVBox.sharedIndex(data(root(good)))
        check("empty direct sources, four independent subscriptions", index?.subscriptions.count == 4)
        check("not a direct API", index?.subscriptions.first?.url.path == "/1.json")
        check("all old formats work with no new subsection",
              VodTVBox.sharedIndex(data(["schema": 1, "kind": "official_web_catalog", "items": [], "sources": []]))?.subscriptions.isEmpty == true)
        check("empty TVBox array valid", VodTVBox.sharedIndex(data(root([])))?.subscriptions.isEmpty == true)
        check("cap ten, fail atomically", VodTVBox.sharedIndex(data(root((1...11).map { row("a", "https://index.example.test/\($0).json") }))) == nil)
        check("invalid kind rejected", VodTVBox.sharedIndex(data(["schema": 1, "kind": "tvbox", "sites": good])) == nil)
        check("bool schema rejected", VodTVBox.sharedIndex(data(["schema": true, "kind": "official_web_catalog", "items": [], "sources": []])) == nil)
        check("malformed array rejected", VodTVBox.sharedIndex(data(["schema": 1, "kind": "official_web_catalog", "items": [], "sources": [], "tvbox_subscriptions": ["url": "x"]])) == nil)
        let invalidRows: [[String: Any]] = [
            row("duplicate", "https://INDEX.example.test:443/1.json"),
            row("http", "http://index.example.test/a.json"),
            row("file", "file:///a.json"),
            row("credentials", "https://u:p@index.example.test/a.json"),
            row("fragment", "https://index.example.test/a.json#k"),
            row("query", "https://index.example.test/a.json?secret=k"),
            row("private", "https://127.0.0.1/a.json"),
            row("script", "https://index.example.test/a.js"),
            row("wrong type", "https://index.example.test/b.json", "api")
        ]
        let badIndex = VodTVBox.sharedIndex(data(root([good[0]] + invalidRows)))
        check("duplicate/type/protocol/credential/fragment/query/private/script rejected",
              badIndex?.subscriptions.count == 1 && badIndex?.rejected == 9)
        check("nested warehouse not followed", VodTVBox.previewSharedConfiguration(data(["urls": good])) == nil)
        let api = "https://api.example.test/api.php/provide/vod/"
        let configSites: [[String: Any]] = [
            site("A", api),
            site("duplicate", "https://API.example.test:443/api.php/provide/vod", "1"),
            site("wrong", "https://api.example.test/x.json"),
            site("js", "https://api.example.test/api.php/provide/vod", 3),
            site("insecure", "http://api.example.test/api.php/provide/vod"),
            site("private", "https://127.0.0.1/api.php/provide/vod"),
            site("bool", "https://api.example.test/api.php/provide/vod", true),
            site("credentials", "https://u:p@api.example.test/api.php/provide/vod"),
            site("query", "https://api.example.test/api.php/provide/vod?token=abc"),
            ["type": 1, "api": api, "name": "with-ext", "ext": "https://script.example.test/a.js"],
            ["type": 1, "api": api, "name": "with-jar", "jar": "https://script.example.test/a.jar"]
        ]
        let preview = VodTVBox.previewSharedConfiguration(data(["sites": configSites, "lives": ["not read"], "parses": ["not read"]]))
        check("strict type1, no credential/http/private/script and dedup", preview?.entries.count == 1 && preview?.entries.first?.base == api)
        check("skipped count, no nested lives/parses", preview?.skipped == 12)
        check("empty preview no clear", VodTVBox.previewSharedConfiguration(data(["sites": []]))?.entries.isEmpty == true)
        check("invalid JSON", VodTVBox.previewSharedConfiguration(Data("broken".utf8)) == nil)
        check("site upper bound", VodTVBox.previewSharedConfiguration(data(["sites": Array(repeating: site("x", api), count: 501)])) == nil)
        check("type=3 alone never imported",
              VodTVBox.previewSharedConfiguration(data(["sites": [site("script", api, 3)]]))?.entries.isEmpty == true)
        // Synthetic old sources never appear in preview; the caller's UI gate and store
        // rollback are asserted separately by tools/check-shared-tvbox.mjs.
        print("Native Swift parser: \(passed) fixtures passed (no network).")
    }
}
