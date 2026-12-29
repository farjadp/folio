import FolioCore
@testable import FolioSync
import XCTest

/// The same cases the TypeScript tests read. If one side changes, the other fails.
func shared(_ name: String, v version: Int = 1) throws -> Json {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 5 { root.deleteLastPathComponent() }
    return try Json(parsing: Data(contentsOf: root.appendingPathComponent("packages/core/fixtures/\(name)-v\(version).json")))
}
private func parsed(_ json: Json) throws -> SyncRecord { try parseSyncRecord(json.canonical) }

final class SyncContractTests: XCTestCase {
    func testClocks() throws {
        let cases = try XCTUnwrap(shared("sync")["order"]?.list)
        XCTAssertEqual(cases.count, 5)
        for c in cases {
            let a = c["a"]!.fields!.mapValues { Int($0.number!) }, b = c["b"]!.fields!.mapValues { Int($0.number!) }
            XCTAssertEqual(compareClocks(a, b).rawValue, c["expect"]?.string)
        }
    }

    func testMerging() throws {
        let cases = try XCTUnwrap(shared("sync")["merge"]?.list)
        XCTAssertEqual(cases.count, 48)
        for c in cases {
            let name = c["name"]!.string!, a = try parsed(c["a"]!), b = try parsed(c["b"]!), base = c["base"]
            let expected = c["expect"]!["record"]!.canonical, copies = c["expect"]!["copies"]!.list!.map { $0.canonical }
            for (x, y) in [(a, b), (b, a)] {
                let got = try mergeRecords(x, y, base: base)
                XCTAssertEqual(got.record.canonical, expected, name)
                XCTAssertEqual(got.copies.map(\.canonical), copies, name)
            }
            // The result is final: hearing either side again changes nothing.
            let result = try parsed(c["expect"]!["record"]!)
            if compareClocks(a.clock, b.clock) != .same {
                for again in [a, b, result] { XCTAssertEqual(try mergeRecords(result, again).record.canonical, expected, name) }
            }
        }
    }

    func testMovingToAnotherCopyOfTheBook() throws {
        let cases = try XCTUnwrap(shared("sync")["move"]?.list)
        XCTAssertEqual(cases.count, 6)
        for c in cases {
            let got = moveToEdition(SyncType(rawValue: c["type"]!.string!)!, c["data"]!, c["to"]!.string!)
            XCTAssertEqual(got.id, c["expect"]!["id"]!.string, c["name"]!.string!)
            XCTAssertEqual(got.data.canonical, c["expect"]!["data"]!.canonical, c["name"]!.string!)
        }
    }

    func testReading() throws {
        let cases = try XCTUnwrap(shared("sync")["parse"]?.list)
        XCTAssertEqual(cases.count, 22)
        for c in cases {
            let name = c["name"]!.string!, json = c["json"]!.string!
            do {
                let got = try parseSyncRecord(json)
                XCTAssertNil(c["problem"]?.string, name)
                XCTAssertEqual(got.canonical, try Json(parsing: json).canonical, name)
            } catch { XCTAssertEqual((error as? SyncProblem)?.rawValue, c["problem"]?.string, name) }
        }
    }

    func testPackedRecords() throws {
        let v = try shared("seal", v: 2), keys = LibraryKeys(keyId: v["keyId"]!.string!, raw: unhex(v["libraryKeyHex"]!.string!)), name = v["key"]!.string!, json = v["json"]!.string!
        XCTAssertEqual(keys.name(ofRecord: v["type"]!.string!, v["id"]!.string!), name)
        XCTAssertEqual(v["opens"]!.list!.count, 2)
        for c in v["opens"]!.list! { XCTAssertEqual(try keys.open(c["body"]!.string!, as: name), json, c["by"]!.string!) }
        XCTAssertEqual(v["refused"]!.list!.count, 4)
        for c in v["refused"]!.list! { XCTAssertThrowsError(try keys.open(c["body"]!.string!, as: name), c["why"]!.string!) { XCTAssertTrue($0 is SealError) } }
        let body = v["opens"]!.list![0]["body"]!.string!
        XCTAssertThrowsError(try keys.open("1" + body.dropFirst(), as: name)) { XCTAssertTrue($0 is SealError) }
        XCTAssertThrowsError(try keys.open("3" + body.dropFirst(), as: name)) { XCTAssertTrue($0 is NewerSealError) }
        for bad in ["x.y.z", "03.\(keys.keyId).AAAA", "3.other.AAAA", ""] { XCTAssertThrowsError(try keys.open(bad, as: name)) { XCTAssertTrue($0 is SealError) } }
        XCTAssertTrue(try keys.sealSmall(json, as: name).hasPrefix("1."))

        let mine = try keys.seal(json, as: name)
        XCTAssertTrue(mine.hasPrefix("2."))
        XCTAssertLessThan(mine.utf8.count, (json.utf8.count + 28) * 4 / 3)
        for text in ["", "{}", "é", json, String(repeating: "x", count: recordMax)] { XCTAssertEqual(try keys.open(try keys.seal(text, as: name), as: name), text) }
        // Too large to send. It must not look small enough to go, because nobody would open it.
        let large = try keys.seal(String(repeating: "x", count: recordMax + 1), as: name)
        XCTAssertTrue(large.hasPrefix("1."))
        XCTAssertGreaterThan(large.utf8.count, 1_500_000)
    }
    func testNumbersAndTextAsJavaScriptWritesThem() throws {
        // From JSON.stringify in Node.
        let cases = [
            "0.1", "-0.5", "1e21", "123456789012345680000", "1e-7", "0.000001", "1.5e-10", "5e-324", "1.7976931348623157e+308", "100", "-3", "0.30000000000000004", "9007199254740991",
            "1234567890123456.8", "1.2345e+25",
        ]
        for c in cases { XCTAssertEqual(try Json(parsing: c).canonical, c == "1e21" ? "1e+21" : c) }
        XCTAssertEqual(try Json(parsing: "[1.0,1E2,-0,0.10]").canonical, "[1,100,0,0.1]")
        XCTAssertEqual(try Json(parsing: #"{"b":"\u0001\n\u007f\/é\ud83d\ude00\ud83d","a":[true,null,{}]}"#).canonical, "{\"a\":[true,null,{}],\"b\":\"\\u0001\\n\u{7f}/é😀\u{FFFD}\"}")
        for bad in ["", "{", "[1,]", "01", "1.", "\"\n\"", "nul", "{\"a\" 1}", "1 2", String(repeating: "[", count: 5000)] { XCTAssertThrowsError(try Json(parsing: bad), bad) }
        // Two spellings of one letter are different texts, on every device.
        XCTAssertFalse(isSame("é", "e\u{301}"))
        XCTAssertTrue(comesBefore("\u{1F600}", "\u{FF5E}"), "by UTF-16, not by code point")
    }
}

final class SealTests: XCTestCase {
    private func vectors() throws -> (v: Json, keys: LibraryKeys, raw: Data) {
        let v = try shared("seal"), raw = unhex(v["libraryKeyHex"]!.string!)
        return (v, LibraryKeys(keyId: v["keyId"]!.string!, raw: raw), raw)
    }

    func testSharedVectors() throws {
        let (v, keys, raw) = try vectors()
        let code = v["recoveryCode"]!.string!, r = v["record"]!, f = v["file"]!
        func text(_ j: Json, _ k: String) -> String { j[k]!.string! }
        XCTAssertEqual(try wrapLibraryKey(raw, code: code, keyId: keys.keyId, iv: unhex(text(v["wrapped"]!, "ivHex"))), text(v["wrapped"]!, "base64"))
        XCTAssertEqual(try unwrapLibraryKey(text(v["wrapped"]!, "base64"), code: code, keyId: keys.keyId), raw)
        XCTAssertEqual(keys.name(ofRecord: text(r, "type"), text(r, "id")), text(r, "key"))
        XCTAssertEqual(try keys.seal(text(r, "json"), as: text(r, "key"), iv: unhex(text(r, "ivHex"))), text(r, "body"))
        XCTAssertEqual(try keys.open(text(r, "body"), as: text(r, "key")), text(r, "json"))
        XCTAssertEqual(keys.name(ofFile: text(f, "sha256")), text(f, "key"))
        let index = Int(f["index"]!.number!), parts = Int(f["parts"]!.number!), plain = unhex(text(f, "plainHex"))
        let box = try keys.sealPart(plain, of: text(f, "key"), index, parts, iv: unhex(text(f, "ivHex")))
        XCTAssertEqual(box.base64EncodedString(), text(f, "sealedBase64"))
        XCTAssertEqual(try keys.openPart(box, of: text(f, "key"), index, parts), plain)
        for c in v["typedCodes"]!.list! { XCTAssertEqual(readCode(text(c, "typed")), c["expect"]?.string) }
        for c in v["partCounts"]!.list! { XCTAssertEqual(partCount(Int(c["sizeBytes"]!.number!)), Int(c["parts"]!.number!)) }
    }

    func testNothingOpensWithAnotherKeyNameOrByte() throws {
        let (v, keys, _) = try vectors()
        let name = v["record"]!["key"]!.string!, body = v["record"]!["body"]!.string!, file = v["file"]!, box = Data(base64Encoded: file["sealedBase64"]!.string!)!
        XCTAssertThrowsError(try unwrapLibraryKey(v["wrapped"]!["base64"]!.string!, code: newCode(), keyId: keys.keyId))
        XCTAssertThrowsError(try unwrapLibraryKey(v["wrapped"]!["base64"]!.string!, code: "too short", keyId: keys.keyId))
        XCTAssertThrowsError(try LibraryKeys(keyId: keys.keyId, raw: Data(count: 32)).open(body, as: name))
        XCTAssertThrowsError(try keys.open(body, as: String(repeating: "0", count: 64)))
        XCTAssertThrowsError(try keys.open(body.dropLast(8) + "AAAAAAA=", as: name))
        XCTAssertThrowsError(try keys.open("2" + body.dropFirst(), as: name))
        XCTAssertThrowsError(try keys.openPart(box, of: file["key"]!.string!, 2, 3))
        XCTAssertThrowsError(try keys.openPart(box, of: file["key"]!.string!, 1, 2))
        XCTAssertNotEqual(try keys.seal("{}", as: name), try keys.seal("{}", as: name))
        XCTAssertNotNil(newCode().wholeMatch(of: #/([0-9A-HJKMNP-TV-Z]{5}-){4}[0-9A-HJKMNP-TV-Z]{5}/#))
        var shown = ""
        dump(keys, to: &shown)
        XCTAssertFalse(shown.contains("SymmetricKey") || "\(keys)".contains(keys.keyId), "a log can never show a key")
    }
}

final class ConnectTests: XCTestCase {
    func testSharedCases() throws {
        let v = try shared("connect"), code = v["code"]!.string!
        XCTAssertEqual(try joinProof(code), v["joinProof"]!.string)
        XCTAssertEqual(try setupValue(code.lowercased().replacingOccurrences(of: "-", with: " ")), v["setupValue"]!.string)
        XCTAssertEqual(sha256Hex(v["token"]!.string!), v["tokenHash"]!.string)
        XCTAssertThrowsError(try joinProof("too short"))
        for c in v["connections"]!.list! {
            let typed = c["typed"]!.string!, e = c["expect"]!, found = Connection(typed)
            switch e["kind"]?.string {
            case "library": XCTAssertEqual(found, .library(url: e["url"]!.string!, code: e["code"]!.string!), typed)
            case "add": XCTAssertEqual(found, .add(url: e["url"]!.string!, device: e["device"]!.string!, token: e["token"]!.string!, key: e["key"]!.string!), typed)
            default: XCTAssertNil(found, typed)
            }
            if let found { XCTAssertEqual(Connection(found.text), found) }
        }
        for c in v["addresses"]!.list! { XCTAssertEqual(serverAddress(c["typed"]!.string!), c["expect"]?.string, c["typed"]!.string!) }
        for c in v["sources"]!.list! { XCTAssertEqual(cleanSource(c["address"]!.string!), c["expect"]?.string, c["address"]!.string!) }
        for c in v["arrivals"]!.list! {
            guard case .bool(let good)? = c["good"] else { return XCTFail() }
            XCTAssertEqual(Arrival(json: c["json"]!.string!) != nil, good, c["name"]!.string!)
        }
        XCTAssertEqual([v["connections"]!, v["addresses"]!, v["sources"]!, v["arrivals"]!].map { $0.list!.count }, [9, 7, 4, 8])
    }
}
