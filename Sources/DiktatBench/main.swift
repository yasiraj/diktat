import Foundation
import DiktatCore

// Engines by name. An engine joins the benchmark with one line here, e.g. "embedded": { EmbeddedEngine(threads: $0) }.
let engines: [String: (Int) -> any SpeechEngine] = [
    "cli": { WhisperCLIEngine(threads: $0) },
]

exit(await Benchmark.main(arguments: Array(CommandLine.arguments.dropFirst()), engines: engines))
