// The Mac's side of the cross-test: the Mac app's own GroveCore sources, steered over stdin.
// Compiled together with ../../mac/Sources/GroveCore by run.sh. Fields are separated by tabs.
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let store = try MainActor.assumeIsolated { try Store(folder: folder) }
@MainActor var server: SyncServer?

@MainActor func id(_ title: String) -> String {
    guard let i = store.items.first(where: { $0.title == title && $0.done == nil }) ?? store.items.first(where: { $0.title == title }) else { fatalError("no task \(title)") }
    return i.id
}
func json(_ s: String) -> JSON { try! JSON.parse(Data(s.utf8)) }

@MainActor func run(_ line: String) {
    let a = line.components(separatedBy: "\t")
    switch a[0] {
    case "meta": store.setMeta(a[1], a[2])
    case "add":
        var d = Draft(title: a[1])
        if a.count > 2, !a[2].isEmpty { d.start = Stamp(a[2]) }
        if a.count > 3, !a[3].isEmpty { d.rule = Repeat(json(a[3])) }
        if a.count > 4 { d.list = a[4] }
        _ = store.add([d])
    case "step": _ = store.addStep(id(a[1]), a[2])
    case "set": store.change(id(a[1]), json(a[2]).object!)
    case "done": _ = store.complete(id(a[1]))
    case "delete": _ = store.delete(id(a[1]))
    case "deleteThenUndo": store.write(store.delete(id(a[1])))
    case "serve":
        let s = SyncServer(store: store)
        s.onNetwork = false
        s.onStatus = { if case .listening(let p) = s.reach { print("port\t\(p)") } }
        store.onNews = { s.news() }
        server = s
        s.start(try! Data(contentsOf: folder.appendingPathComponent("test-key")))
        return
    case "dump":
        // What is stored, and what a person sees.
        let open = store.items.filter { $0.done == nil }.map { JSON.string($0.id) }
        let notes = store.conflicts.flatMap { r in r.value.map { JSON.string("\(r.key) \($0.field) \($0.v.text)") } }
        let list = Deadlines.list(store.items, now: Stamp("2026-01-01T00:00")!).map { JSON.string($0.id) }
        let all = JSON.object(["list": .array(list), "records": .array(store.records.values.map(\.json)), "open": .array(open), "notes": .array(notes)])
        print("dump\t" + String(decoding: all.data(), as: UTF8.self))
        return
    case "quit": exit(0)
    default: fatalError("unknown command \(a[0])")
    }
    print(store.problem.map { "problem\t\($0)" } ?? "ok")
}

Thread.detachNewThread {
    while let line = readLine() { DispatchQueue.main.async { MainActor.assumeIsolated { run(line) } } }
    exit(0)
}
RunLoop.main.run()
