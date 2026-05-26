import Foundation

/// A model the agent can target, identified by its Ollama tag (`family:variant`).
///
/// Concrete models live as static members on per-family namespaces, so they're
/// referenced type-safely in code as `LLM.Gemma4._31b_mlx`. ``all`` lists every known
/// model so the command line can validate input and enumerate choices in `--help`.
///
/// To add a variant, add a `static let` to the family namespace and include it in
/// ``all``. To add a family, add a nested namespace with its variants.
///
/// Whichever model is chosen must support tool calling for the agent loop to be useful;
/// if it does not, the server never emits tool calls and the loop just returns plain text.
struct LLM {
    /// The Ollama model tag sent in requests (e.g. `gemma4:31b-mlx`).
    let tag: String

    /// Variants of the `gemma4` family.
    struct Gemma4 {
        static let _31b_mlx = LLM(tag: "gemma4:31b-mlx")
    }

    /// Every known model, used for command-line parsing/validation and `--help`.
    static let all: [LLM] = [Gemma4._31b_mlx]
}
