import Foundation
import ArgumentParser

extension LLM: ExpressibleByArgument {
    /// Resolves a tag string (e.g. `gemma4:31b-mlx`) against the known ``LLM/all``.
    init?(argument: String) {
        guard let match = LLM.all.first(where: { $0.tag == argument }) else { return nil }
        self = match
    }

    /// Every selectable model tag, listed in `--help`.
    static var allValueStrings: [String] { LLM.all.map(\.tag) }

    /// Shows the tag (e.g. `gemma4:31b-mlx`) as the default in help.
    var defaultValueDescription: String { tag }
}
