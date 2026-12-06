import Foundation
let file = try! JSONDecoder().decode(ReplayFile.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var failed = 0
for c in file.cases { let r = ReplayHarness.run(c); print(r.message); if !r.passed { failed += 1 } }
exit(failed == 0 ? 0 : 1)
