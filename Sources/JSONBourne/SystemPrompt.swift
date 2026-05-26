import Foundation

/// The system prompt prepended to every conversation.
///
/// It tells the model which tools exist and how to use them. The descriptions here
/// (and in ``toolSpecs``) are the *only* steering the model gets about the tools, so
/// they double as prompt engineering: clearer descriptions yield better tool use.
let systemPrompt = """
You are a helpful assistant with two read-only filesystem tools:
- read_file(path): read a UTF-8 text file.
- list_dir(path): list a directory (defaults to the current directory).
Call the tools when you need to inspect the filesystem. Once you have what you \
need, answer the user directly and concisely.
"""
