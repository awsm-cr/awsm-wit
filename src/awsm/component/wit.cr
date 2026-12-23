require "./wit/token"
require "./wit/lexer"
require "./wit/ast"
require "./wit/parser"
require "./wit/printer"

# WebAssembly Interface Types (WIT) lexer, parser, AST, and pretty-printer.
#
# Provides end-to-end support for working with WIT source files:
# - `Lexer` tokenizes WIT text into `Token` values.
# - `Parser` parses a token stream into an `AST::Document`.
# - `AST` models packages, interfaces, worlds, types, resources, and functions.
# - `Printer` formats an `AST::Document` back into canonical WIT text.
#
# ## Example
#
# ```
# source = <<-WIT
#   package example:greeter@0.1.0;
#
#   interface greet {
#     hello: func(name: string) -> string;
#   }
# WIT
#
# tokens = Awsm::Component::WIT::Lexer.new(source).tokenize
# document = Awsm::Component::WIT::Parser.new(tokens).parse
# formatted = Awsm::Component::WIT::Printer.new.print(document)
# ```
module Awsm::Component::WIT
end
