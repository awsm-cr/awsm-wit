module Awsm::Component::WIT
  # :nodoc:
  # Splits a text into tokens on demand.
  #
  # Every token carries the comments before it, as its documentation.
  class Lexer
    private SYMBOLS = "=,:;(){}<>*/.@"

    # Code points that Unicode deprecates or strongly discourages.
    private DISCOURAGED = "\u{149}\u{673}\u{f77}\u{f79}\u{17a3}\u{17a4}\u{17b4}\u{17b5}"

    @reader : Char::Reader

    def initialize(@source : Source)
      @work = Work.current?
      @work.try(&.spend(@source.text.bytesize))
      check_characters
      @reader = Char::Reader.new(@source.text)
      @reader.next_char if @reader.current_char == '\uFEFF'
    end

    def fail(message : String, offset : Int32) : NoReturn
      raise ParseError.new(message, @source.location(offset))
    end

    # Offset of the next character.
    def offset : Int32
      @reader.pos
    end

    def next_token : Token
      @work.try(&.spend(1))
      docs = Documentation.join(comments)
      start = offset
      char = @reader.current_char
      case char
      when .ascii_letter?, '%', '_' then word(start, docs)
      when .ascii_number?           then token(:integer, start, docs) { skip(&.ascii_number?) }
      when '"'                      then Token.new(:string, string, Position.new(@source, start), docs)
      when '-'
        @reader.next_char
        fail("unexpected `-`", start) unless accept('>')
        token(:symbol, start, docs) { }
      else
        return Token.new(:end_of_file, "", Position.new(@source, start), docs) unless @reader.has_next?
        fail("unexpected character #{char.inspect}", start) unless SYMBOLS.includes?(char)
        token(:symbol, start, docs) { @reader.next_char }
      end
    end

    # Reads the semantic version that starts at the next character.
    def version : String
      start = offset
      3.times do |i|
        fail("expected a semantic version", start) unless i == 0 || accept('.')
        skip(&.ascii_number?)
      end
      {'-', '+'}.each do |mark|
        next unless accept(mark)
        skip { |char| in_identifier?(char) }
        # A dot can also follow the version, as in `use a:b/c@1.0.0.{d}`.
        while @reader.current_char == '.' && in_identifier?(@reader.peek_next_char)
          @reader.next_char
          skip { |char| in_identifier?(char) }
        end
      end
      text = @source.text.byte_slice(start, offset - start)
      fail("`#{text}` is not a semantic version", start) unless Semver.valid?(text)
      text
    end

    # Skips whitespace and comments.
    def skip_blanks : Nil
      comments
    end

    # Whether there is a space or line break right here.
    def blank? : Bool
      @reader.current_char.ascii_whitespace?
    end

    # Whether this is the next character after whitespace and comments.
    def follows?(char : Char) : Bool
      skip_blanks
      @reader.current_char == char
    end

    private def token(kind : Token::Kind, start : Int32, docs : String?, & : ->) : Token
      yield
      Token.new(kind, @source.text.byte_slice(start, offset - start), Position.new(@source, start), docs)
    end

    private def word(start : Int32, docs : String?) : Token
      escaped = accept('%')
      word_start = offset
      skip { |char| in_identifier?(char) || char == '_' }
      text = @source.text.byte_slice(word_start, offset - word_start)
      kind = !escaped && Token::KEYWORDS.includes?(text) ? Token::Kind::Keyword : Token::Kind::Identifier
      fail("`#{text}` is not a valid identifier", start) unless kind.keyword? || Names.label?(text)
      Token.new(kind, text, Position.new(@source, start), docs)
    end

    private def accept(char : Char) : Bool
      return false unless @reader.current_char == char
      @reader.next_char
      true
    end

    private def skip(& : Char -> Bool) : Nil
      while yield @reader.current_char
        @reader.next_char
      end
    end

    private def in_identifier?(char : Char) : Bool
      char.ascii_alphanumeric? || char == '-'
    end

    private def check_characters : Nil
      raise ParseError.new("the text is not valid UTF-8", Location.new(@source.name, 1, 1)) unless @source.text.valid_encoding?
      reader = Char::Reader.new(@source.text)
      while reader.has_next?
        char = reader.current_char
        case char
        when '\n', '\r', '\t' then nil
        when '\uFEFF'
          fail("byte order mark after the start of the text", reader.pos) unless reader.pos == 0
        when .control?, '\u{202a}'..'\u{202e}', '\u{2066}'..'\u{2069}'
          fail("character #{char.inspect} is not allowed", reader.pos)
        else
          fail("character #{char.inspect} is discouraged by Unicode", reader.pos) if !char.ascii? && DISCOURAGED.includes?(char)
        end
        reader.next_char
      end
    end

    # Skips whitespace and returns the comments in it.
    private def comments : Array(String)
      found = [] of String
      loop do
        case @reader.current_char
        when ' ', '\n', '\r', '\t' then @reader.next_char
        when '/'
          start = offset
          case @reader.peek_next_char
          when '/' then skip { |char| char != '\n' && @reader.has_next? }
          when '*' then block_comment
          else          return found
          end
          found << @source.text.byte_slice(start, offset - start)
        else return found
        end
      end
    end

    private def block_comment : Nil
      start = offset
      depth = 0
      loop do
        fail("unterminated comment", start) unless @reader.has_next?
        case {@reader.current_char, @reader.peek_next_char}
        when {'/', '*'}
          depth += 1
          @reader.next_char
        when {'*', '/'}
          depth -= 1
          @reader.next_char
        end
        @reader.next_char
        return if depth == 0
      end
    end

    private def string : String
      start = offset
      @reader.next_char
      bytes = IO::Memory.new
      loop do
        fail("unterminated string", start) unless @reader.has_next?
        char = @reader.current_char
        @reader.next_char
        case char
        when '"'  then break
        when '\\' then escape(bytes)
        when '\n' then fail("unterminated string", start)
        else           bytes << char
        end
      end
      text = String.new(bytes.to_slice)
      fail("the string is not valid UTF-8", start) unless text.valid_encoding?
      text
    end

    private def escape(bytes : IO::Memory) : Nil
      start = offset - 1
      char = @reader.current_char
      @reader.next_char
      case char
      when 't'             then bytes << '\t'
      when 'n'             then bytes << '\n'
      when 'r'             then bytes << '\r'
      when '"', '\'', '\\' then bytes << char
      when 'u'
        fail("invalid escape sequence", start) unless accept('{')
        digits = offset
        skip(&.hex?)
        code = @source.text.byte_slice(digits, offset - digits).to_u32?(16)
        fail("invalid escape sequence", start) unless code && accept('}') && code <= 0x10ffff && !(0xd800 <= code <= 0xdfff)
        bytes << code.unsafe_chr
      else
        high = char.to_i?(16)
        low = @reader.current_char.to_i?(16)
        fail("invalid escape sequence", start) unless high && low
        @reader.next_char
        bytes.write_byte((high * 16 + low).to_u8)
      end
    end
  end

  # :nodoc:
  # Makes documentation from comments.
  module Documentation
    # The text of consecutive comments without their delimiters, or nil if there
    # is none.
    def self.join(comments : Array(String)) : String?
      return nil if comments.empty?
      parts = comments.map do |comment|
        text = comment.starts_with?("/**") ? comment.lchop("/**").rchop("*/") : comment.lstrip('/')
        text.rstrip
      end
      margin = parts.reject(&.empty?).min_of? { |part| part.size - part.lstrip(" \t\n\f\r").size } || 0
      indent = " " * margin
      parts.map!(&.lchop(indent))
      parts.join('\n').gsub("\r\n", "\n").rstrip('\n')
    end
  end
end
