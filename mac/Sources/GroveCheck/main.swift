import Foundation
import GroveCore

// Usage: GroveCheck <path to core/fixtures>
setvbuf(stdout, nil, _IOLBF, 0)
var passed = 0, failures = 0
@MainActor func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    if ok { passed += 1 } else { failures += 1; print("FAIL", what()) }
}
@MainActor func equal(_ got: JSON, _ want: JSON, _ what: @autoclosure () -> String) {
    check(got == want, "\(what())\n   got  \(got.text)\n   want \(want.text)")
}
let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "../core/fixtures")
@MainActor func fixture(_ name: String) -> JSON {
    do { return try JSON.parse(Data(contentsOf: folder.appendingPathComponent(name + ".json"))) } catch { check(false, "cannot read \(name).json"); return .null }
}
@MainActor func section(_ name: String, _ body: () async throws -> Void) async {
    let (p, f) = (passed, failures)
    do { try await body() } catch { check(false, "\(name): \(error)") }
    print(name.padding(toLength: 12, withPad: " ", startingAt: 0), "\(passed - p) passed" + (failures > f ? ", \(failures - f) FAILED" : ""))
}

await section("logic") { logicChecks() }
await section("deadlines") { try deadlineChecks() }
await section("store") { try storeChecks() }
await section("safety") { try safetyChecks() }
await section("size") { try sizeChecks() }
await section("crypto") { cryptoChecks() }
await section("sync rules") { try syncScripts() }
await section("sync network") { try await networkChecks() }
print(failures == 0 ? "All \(passed) checks passed" : "\(failures) of \(passed + failures) checks failed")
exit(failures == 0 ? 0 : 1)
