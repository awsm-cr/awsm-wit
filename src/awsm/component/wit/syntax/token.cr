module Awsm::Component::WIT
  # :nodoc:
  record Token, kind : Kind, text : String, position : Position, docs : String? do
    enum Kind
      Identifier
      Keyword
      Integer
      String
      Symbol
      EndOfFile
    end

    # Words that cannot be identifiers unless escaped by a `%`.
    KEYWORDS = Set{
      "_", "as", "async", "bool", "borrow", "char", "constructor", "enum", "error-context", "export", "f32", "f64",
      "flags", "from", "func", "future", "import", "include", "interface", "list", "map", "option", "own", "package",
      "record", "resource", "result", "s16", "s32", "s64", "s8", "static", "stream", "string", "tuple", "type", "u16",
      "u32", "u64", "u8", "union", "use", "variant", "with", "world",
    }

    def symbol?(text : ::String) : Bool
      kind.symbol? && @text == text
    end

    def keyword?(text : ::String) : Bool
      kind.keyword? && @text == text
    end

    def to_s(io : IO) : Nil
      case kind
      in .identifier?  then io << "identifier `" << text << '`'
      in .keyword?     then io << "keyword `" << text << '`'
      in .integer?     then io << "an integer"
      in .string?      then io << "a string"
      in .symbol?      then io << '`' << text << '`'
      in .end_of_file? then io << "the end of the file"
      end
    end
  end
end
