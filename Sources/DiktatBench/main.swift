import Foundation
import DiktatCore

// Engines by name; an engine joins the benchmark with one line here. "embedded" is what the app uses.
let engines: [String: (Int) -> any SpeechEngine] = [
    "cli": { WhisperCLIEngine(threads: $0) },
    "embedded": { WhisperEmbeddedEngine(threads: $0) },
]

exit(await Benchmark.main(arguments: Array(CommandLine.arguments.dropFirst()), engines: engines))
