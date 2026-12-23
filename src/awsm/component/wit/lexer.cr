require "./token"

# WebAssembly Interface Types (WIT) lexer implementation.
module Awsm::Component::WIT
  # Lexer for WIT (WebAssembly Interface Types) text format.
  #
  # The lexer converts WIT source code into a stream of tokens that can be
  # consumed by the parser. It handles:
  # - Kebab-case identifiers (e.g., `my-function`, `person-name`)
  # - Keywords and built-in types
  # - Symbols and operators
  # - Comments (both `//` and `/* */` style)
  # - Documentation comments (`///`)
  #
  # ## WIT Identifier Rules
  #
  # WIT uses kebab-case for identifiers:
  # - Words are separated by single hyphens
  # - Each word starts with a letter
  # - Words contain only letters and digits
  # - Words are all lowercase or all UPPERCASE (but not mixed)
  #
  # Valid: `my-function`, `HTTP-Response`, `u32`
  # Invalid: `myFunction`, `my--func`, `-func`, `func-`
  #
  # ## Usage
  #
  # ```
  # source = "interface example { greet: func(name: string) -> string; }"
  # lexer = Awsm::Component::WIT::Lexer.new(source)
  # tokens = lexer.tokenize
  # ```
  class Lexer
    @input : String
    @bytes : Bytes
    @ascii : Bool
    @len : Int32
    @pos : Int32
    @line : Int32
    @column : Int32
    @current_char : Char?

    # Keywords mapping
    KEYWORDS = {
      "interface"     => TokenType::Interface,
      "world"         => TokenType::World,
      "type"          => TokenType::Type,
      "record"        => TokenType::Record,
      "variant"       => TokenType::Variant,
      "enum"          => TokenType::Enum,
      "flags"         => TokenType::Flags,
      "resource"      => TokenType::Resource,
      "func"          => TokenType::Func,
      "use"           => TokenType::Use,
      "import"        => TokenType::Import,
      "export"        => TokenType::Export,
      "package"       => TokenType::Package,
      "include"       => TokenType::Include,
      "async"         => TokenType::Async,
      "own"           => TokenType::Own,
      "borrow"        => TokenType::Borrow,
      "stream"        => TokenType::Stream,
      "future"        => TokenType::Future,
      "error-context" => TokenType::ErrorContext,
      # Built-in types
      "bool"   => TokenType::Bool,
      "u8"     => TokenType::U8,
      "u16"    => TokenType::U16,
      "u32"    => TokenType::U32,
      "u64"    => TokenType::U64,
      "s8"     => TokenType::S8,
      "s16"    => TokenType::S16,
      "s32"    => TokenType::S32,
      "s64"    => TokenType::S64,
      "f32"    => TokenType::F32,
      "f64"    => TokenType::F64,
      "char"   => TokenType::Char,
      "string" => TokenType::String,
      "list"   => TokenType::List,
      "option" => TokenType::Option,
      "result" => TokenType::Result,
      "tuple"  => TokenType::Tuple,
    }

    # Initializes a new `Lexer` positioned at the start of `input`.
    #
    # - `input`: The WIT source text to tokenize.
    def initialize(@input : String)
      @bytes = @input.to_slice
      @ascii = @input.ascii_only?
      @len = @ascii ? @bytes.size : @input.size
      @pos = 0
      @line = 1
      @column = 1
      @current_char = @len > 0 ? (@ascii ? @bytes.unsafe_fetch(0).unsafe_chr : @input[0]) : nil
    end

    # Advance to the next character (O(1) byte load for ASCII)
    @[AlwaysInline]
    private def advance : Nil
      return unless @current_char

      if @current_char == '\n'
        @line += 1
        @column = 1
      else
        @column += 1
      end

      @pos += 1
      @current_char = if @pos < @len
                        @ascii ? @bytes.unsafe_fetch(@pos).unsafe_chr : @input[@pos]
                      else
                        nil
                      end
    end

    # Peek at the next character without advancing (O(1) byte load for ASCII)
    @[AlwaysInline]
    private def peek(offset : Int32 = 1) : Char?
      peek_pos = @pos + offset
      if peek_pos < @len
        @ascii ? @bytes.unsafe_fetch(peek_pos).unsafe_chr : @input[peek_pos]
      else
        nil
      end
    end

    # Skip whitespace (but not newlines, they can be significant in WIT)
    private def skip_whitespace : Nil
      while @current_char && @current_char.in?(' ', '\t', '\r')
        advance
      end
    end

    # Read an identifier or keyword (zero-builder substring slicing + fast ASCII byte loop)
    private def read_identifier : String
      if @ascii
        start_pos = @pos
        skip_word_ascii
        while @pos < @len && @bytes.unsafe_fetch(@pos) == 0x2D_u8 && @pos + 1 < @len && ascii_letter?(@bytes.unsafe_fetch(@pos + 1))
          @pos += 1
          @column += 1
          skip_word_ascii
        end
        @current_char = @pos < @len ? @bytes.unsafe_fetch(@pos).unsafe_chr : nil
        return @input.byte_slice(start_pos, @pos - start_pos)
      end

      start_pos = @pos
      skip_word
      while @current_char == '-' && (nxt = peek) && nxt.ascii_letter?
        advance # skip '-'
        skip_word
      end
      @input[start_pos...@pos]
    end

    @[AlwaysInline]
    private def ascii_letter?(b : UInt8) : Bool
      (b >= 0x61_u8 && b <= 0x7A_u8) || (b >= 0x41_u8 && b <= 0x5A_u8)
    end

    @[AlwaysInline]
    private def ascii_alnum?(b : UInt8) : Bool
      (b >= 0x61_u8 && b <= 0x7A_u8) || (b >= 0x41_u8 && b <= 0x5A_u8) || (b >= 0x30_u8 && b <= 0x39_u8)
    end

    @[AlwaysInline]
    private def skip_word_ascii : Nil
      if @pos < @len && ascii_letter?(@bytes.unsafe_fetch(@pos))
        @pos += 1
        @column += 1
      end
      while @pos < @len && ascii_alnum?(@bytes.unsafe_fetch(@pos))
        @pos += 1
        @column += 1
      end
    end

    # Advance across a single word (letter followed by letters/digits)
    private def skip_word : Nil
      if (ch = @current_char) && ch.ascii_letter?
        advance
      end
      while (ch = @current_char) && (ch.ascii_letter? || ch.ascii_number?)
        advance
      end
    end

    # Read a number (zero-builder substring slicing)
    private def read_number : String
      start_pos = @pos
      while (ch = @current_char) && ch.ascii_number?
        advance
      end
      @input[start_pos...@pos]
    end

    # Read a doc comment (///)
    private def read_doc_comment : String
      advance # /
      advance # /
      advance # /
      start_pos = @pos
      while (ch = @current_char) && ch != '\n'
        advance
      end
      @input[start_pos...@pos].strip
    end

    # Returns the next `Token` from the input stream.
    #
    # Advances through the source code character by character, skipping
    # horizontal whitespace and non-doc comments, and returning the next
    # meaningful token. Raises `LexerError` if an unrecognized character is
    # encountered.
    #
    # Returns a `Token` with type `TokenType::EOF` once the end of input is
    # reached.
    #
    # ```
    # lexer = Awsm::Component::WIT::Lexer.new("interface demo {}")
    # first = lexer.next_token
    # first.type # => Awsm::Component::WIT::TokenType::Interface
    # ```
    def next_token : Token
      loop do
        return Token.new(TokenType::EOF, "", @line, @column) unless @current_char

        # Skip whitespace
        if @current_char.in?(' ', '\t', '\r')
          skip_whitespace
          next
        end

        line = @line
        column = @column
        char = @current_char.not_nil!

        # Newline
        if char == '\n'
          advance
          return Token.new(TokenType::Newline, "\n", line, column)
        end

        # Doc comment
        if char == '/' && peek == '/' && peek(2) == '/'
          comment = read_doc_comment
          return Token.new(TokenType::DocComment, comment, line, column)
        end

        # Regular comment (skip)
        if char == '/' && peek == '/'
          advance # /
          advance # /
          while @current_char && @current_char != '\n'
            advance
          end
          next
        end

        # Block comment (skip)
        if char == '/' && peek == '*'
          advance # /
          advance # *
          while @current_char
            if @current_char == '*' && peek == '/'
              advance # *
              advance # /
              break
            end
            advance
          end
          next
        end

        # Arrow ->
        if char == '-' && peek == '>'
          advance
          advance
          return Token.new(TokenType::Arrow, "->", line, column)
        end

        # Single-character symbols
        case char
        when ':'
          advance
          return Token.new(TokenType::Colon, ":", line, column)
        when ';'
          advance
          return Token.new(TokenType::Semicolon, ";", line, column)
        when ','
          advance
          return Token.new(TokenType::Comma, ",", line, column)
        when '='
          advance
          return Token.new(TokenType::Equals, "=", line, column)
        when '{'
          advance
          return Token.new(TokenType::LBrace, "{", line, column)
        when '}'
          advance
          return Token.new(TokenType::RBrace, "}", line, column)
        when '('
          advance
          return Token.new(TokenType::LParen, "(", line, column)
        when ')'
          advance
          return Token.new(TokenType::RParen, ")", line, column)
        when '<'
          advance
          return Token.new(TokenType::LAngle, "<", line, column)
        when '>'
          advance
          return Token.new(TokenType::RAngle, ">", line, column)
        when '%'
          advance
          # Escaped identifier - read the identifier after %
          identifier = read_identifier
          return Token.new(TokenType::Identifier, "%#{identifier}", line, column)
        when '@'
          advance
          return Token.new(TokenType::At, "@", line, column)
        when '/'
          advance
          return Token.new(TokenType::Slash, "/", line, column)
        when '.'
          advance
          return Token.new(TokenType::Dot, ".", line, column)
        when '_'
          advance
          return Token.new(TokenType::Identifier, "_", line, column)
        end

        # Number
        if char.ascii_number?
          number = read_number
          return Token.new(TokenType::Number, number, line, column)
        end

        # Identifier or keyword
        if char.ascii_letter?
          identifier = read_identifier
          token_type = KEYWORDS[identifier]? || TokenType::Identifier
          return Token.new(token_type, identifier, line, column)
        end

        # Unknown character
        raise LexerError.new("Unexpected character: '#{char}' at #{line}:#{column}")
      end
    end

    # Tokenizes the entire input source into an `Array(Token)`.
    #
    # Repeatedly calls `#next_token` until `TokenType::EOF` is reached,
    # collecting every token into an array. Raises `LexerError` if invalid
    # syntax is encountered.
    #
    # Returns an `Array(Token)` ending with a `TokenType::EOF` token.
    #
    # ```
    # tokens = Awsm::Component::WIT::Lexer.new("world app {}").tokenize
    # tokens.last.type # => Awsm::Component::WIT::TokenType::EOF
    # ```
    def tokenize : Array(Token)
      tokens = Array(Token).new(Math.max(@len // 4, 16))
      loop do
        token = next_token
        tokens << token
        break if token.type.eof?
      end
      tokens
    end
  end

  # Raised when `Lexer` encounters invalid or unexpected characters in WIT
  # source code.
  #
  # Error messages include 1-based line and column coordinates to help locate
  # the offending character.
  #
  # ```
  # begin
  #   Awsm::Component::WIT::Lexer.new("$invalid").tokenize
  # rescue ex : Awsm::Component::WIT::LexerError
  #   puts ex.message
  # end
  # ```
  class LexerError < Exception
  end
end
