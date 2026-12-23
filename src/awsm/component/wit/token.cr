# WebAssembly Interface Types (WIT) token definitions.
module Awsm::Component::WIT
  # Token types for the WIT (WebAssembly Interface Types) lexer.
  #
  # WIT is a textual format for defining component interfaces. This enum
  # defines all possible token types that can appear in WIT source code.
  #
  # ## Token Categories
  #
  # - **Keywords**: `interface`, `world`, `record`, `variant`, etc.
  # - **Built-in types**: `bool`, `u32`, `string`, `list`, etc.
  # - **Symbols**: `:`, `;`, `{`, `}`, `->`, etc.
  # - **Literals**: Identifiers (kebab-case), numbers, doc comments
  #
  # ## WIT Syntax Example
  #
  # ```wit
  # interface example {
  #   /// Documentation comment
  #   record person {
  #     name: string,
  #     age: u32,
  #   }
  #
  #   greet: func(p: person) -> string;
  # }
  # ```
  #
  # ## Crystal Example
  #
  # ```
  # token_type = Awsm::Component::WIT::TokenType::Interface
  # token_type.interface? # => true
  # ```
  enum TokenType
    # Keywords
    Interface
    World
    Type
    Record
    Variant
    Enum
    Flags
    Resource
    Func
    Use
    Import
    Export
    Package
    Include
    Async
    Own
    Borrow
    Stream
    Future
    ErrorContext

    # Built-in types
    Bool
    U8
    U16
    U32
    U64
    S8
    S16
    S32
    S64
    F32
    F64
    Char
    String
    List
    Option
    Result
    Tuple

    # Symbols
    Colon     # :
    Semicolon # ;
    Comma     # ,
    Equals    # =
    Arrow     # ->
    LBrace    # {
    RBrace    # }
    LParen    # (
    RParen    # )
    LAngle    # <
    RAngle    # >
    Percent   # %
    At        # @
    Slash     # /
    Dot       # .

    # Literals and identifiers
    Identifier # kebab-case identifiers
    Number     # numeric literals (for versions, etc.)
    DocComment # /// comments

    # Special
    Newline
    EOF
  end

  # Token representing a lexical unit in WIT source code.
  #
  # Each token includes:
  # - The token type (keyword, identifier, symbol, etc.)
  # - The token value (the actual text)
  # - Position information (line and column) for error reporting
  #
  # ## Example
  #
  # ```
  # token = Awsm::Component::WIT::Token.new(
  #   Awsm::Component::WIT::TokenType::Identifier,
  #   "my-function",
  #   line: 10,
  #   column: 5
  # )
  # puts token # => Identifier("my-function") at 10:5
  # ```
  struct Token
    getter type : TokenType
    getter value : String
    getter line : Int32
    getter column : Int32

    # Creates a new `Token` with its lexical type, raw text value, and 1-based
    # source location.
    #
    # - `type`: The `TokenType` classifying this token.
    # - `value`: The lexeme text extracted from the WIT source.
    # - `line`: The 1-based line number where the token begins.
    # - `column`: The 1-based column number where the token begins.
    def initialize(@type : TokenType, @value : String, @line : Int32, @column : Int32)
    end

    # Writes a human-readable representation of this token (including type,
    # value, line, and column) to `io`.
    #
    # - `io`: The destination `IO` stream.
    #
    # Returns `nil`.
    def to_s(io : IO) : Nil
      io << @type.to_s << "(\"" << @value << "\") at " << @line << ":" << @column
    end
  end
end
