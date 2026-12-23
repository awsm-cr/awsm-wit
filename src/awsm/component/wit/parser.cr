require "./token"
require "./lexer"
require "./ast"

# WebAssembly Interface Types (WIT) recursive-descent parser.
module Awsm::Component::WIT
  # Raised when `Parser` encounters an unexpected token or malformed WIT
  # grammar construct.
  #
  # Error messages include the expected and actual token types along with
  # source line and column information when available.
  #
  # ```
  # begin
  #   tokens = Awsm::Component::WIT::Lexer.new("interface {}").tokenize
  #   Awsm::Component::WIT::Parser.new(tokens).parse
  # rescue ex : Awsm::Component::WIT::ParseError
  #   puts ex.message
  # end
  # ```
  class ParseError < Exception
  end

  # Parser for WIT (WebAssembly Interface Types) text format.
  #
  # The parser consumes tokens from the lexer and builds an Abstract Syntax Tree (AST)
  # representing the structure of a WIT document. It implements a recursive descent
  # parser that follows the WIT grammar specification.
  #
  # ## Usage
  #
  # ```
  # source = "interface example { greet: func(name: string) -> string; }"
  # lexer = Awsm::Component::WIT::Lexer.new(source)
  # tokens = lexer.tokenize
  # parser = Awsm::Component::WIT::Parser.new(tokens)
  # document = parser.parse
  #
  # # Access parsed elements
  # document.items.each do |item|
  #   case item
  #   when Awsm::Component::WIT::AST::Interface
  #     puts "Interface: #{item.name}"
  #   when Awsm::Component::WIT::AST::World
  #     puts "World: #{item.name}"
  #   end
  # end
  # ```
  #
  # ## Error Handling
  #
  # The parser raises `ParseError` when it encounters unexpected tokens or
  # malformed syntax. Errors include position information for debugging.
  class Parser
    @tokens : Array(Token)
    @pos : Int32
    @current : Token

    # Initializes a new `Parser` over a non-empty token stream produced by
    # `Lexer#tokenize`.
    #
    # - `tokens`: The `Array(Token)` to parse (typically ending with `TokenType::EOF`).
    def initialize(tokens : Array(Token))
      @tokens = tokens
      @pos = 0
      @current = @tokens[0]
    end

    # Parses the token stream into a top-level `AST::Document`.
    #
    # Reads an optional package declaration followed by all top-level items
    # (interfaces, worlds, and use statements) until `TokenType::EOF`. Raises
    # `ParseError` on invalid syntax.
    #
    # Returns the parsed `AST::Document`.
    #
    # ```
    # tokens = Awsm::Component::WIT::Lexer.new("package demo:app@0.1.0;").tokenize
    # doc = Awsm::Component::WIT::Parser.new(tokens).parse
    # doc.package.try(&.name) # => "app"
    # ```
    def parse : AST::Document
      doc = AST::Document.new

      # Skip leading newlines
      skip_newlines

      # Parse package declaration if present
      if current_type.package?
        doc.package = parse_package
        skip_newlines
      end

      # Parse top-level items
      until current_type.eof?
        skip_newlines
        break if current_type.eof?

        item = parse_top_level_item
        doc.items << item if item
        skip_newlines
      end

      doc
    end

    # Parse a package declaration
    private def parse_package : AST::Package
      consume(TokenType::Package)

      # Format: namespace:name@version or namespace:name
      namespace = consume(TokenType::Identifier).value
      consume(TokenType::Colon)
      name = consume(TokenType::Identifier).value

      # Check for version (format: 0.1.0 or similar)
      version = nil
      if current_type.at?
        consume(TokenType::At)
        version = String.build do |str|
          # Read version as sequence of numbers and dots
          loop do
            if current_type.number?
              str << consume(TokenType::Number).value
            elsif current_type.dot?
              str << consume(TokenType::Dot).value
            else
              break
            end
          end
        end
      end

      consume(TokenType::Semicolon)

      AST::Package.new(namespace, name, version)
    end

    # Parse a top-level item
    private def parse_top_level_item : AST::TopLevelItem?
      doc_comment = collect_doc_comments

      case current_type
      when .interface?
        parse_interface(doc_comment)
      when .world?
        parse_world(doc_comment)
      when .use?
        parse_use
      else
        nil
      end
    end

    # Parse an interface definition
    private def parse_interface(doc : String? = nil) : AST::Interface
      consume(TokenType::Interface)
      name = consume(TokenType::Identifier).value
      consume(TokenType::LBrace)
      skip_newlines

      items = [] of AST::InterfaceItem
      until current_type.r_brace?
        skip_newlines
        break if current_type.r_brace?

        item = parse_interface_item
        items << item if item
        skip_newlines
      end

      consume(TokenType::RBrace)

      AST::Interface.new(name, items, doc)
    end

    # Parse a world definition
    private def parse_world(doc : String? = nil) : AST::World
      consume(TokenType::World)
      name = consume(TokenType::Identifier).value
      consume(TokenType::LBrace)
      skip_newlines

      items = [] of AST::WorldItem
      until current_type.r_brace?
        skip_newlines
        break if current_type.r_brace?

        item = parse_world_item
        items << item if item
        skip_newlines
      end

      consume(TokenType::RBrace)

      AST::World.new(name, items, doc)
    end

    # Parse an interface item
    private def parse_interface_item : AST::InterfaceItem?
      doc_comment = collect_doc_comments

      case current_type
      when .type?
        parse_type_def(doc_comment)
      when .record?
        parse_record_type_def(doc_comment)
      when .variant?
        parse_variant_type_def(doc_comment)
      when .enum?
        parse_enum_type_def(doc_comment)
      when .flags?
        parse_flags_type_def(doc_comment)
      when .resource?
        parse_resource_type_def(doc_comment)
      when .use?
        parse_use
      when .identifier?
        # Could be a function definition
        parse_function(doc_comment)
      else
        nil
      end
    end

    # Parse a world item
    private def parse_world_item : AST::WorldItem?
      doc_comment = collect_doc_comments

      case current_type
      when .import?
        parse_import
      when .export?
        parse_export
      when .type?
        parse_type_def(doc_comment)
      when .use?
        parse_use
      else
        nil
      end
    end

    # Parse an import statement
    private def parse_import : AST::Import
      consume(TokenType::Import)
      name = consume(TokenType::Identifier).value
      consume(TokenType::Semicolon)

      # For now, just create an interface reference
      # In the future, we'll need to resolve this
      AST::Import.new(name, AST::InterfaceRef.new(name))
    end

    # Parse an export statement
    private def parse_export : AST::Export
      consume(TokenType::Export)
      name = consume(TokenType::Identifier).value

      # Check if it's an inline function or interface reference
      if current_type.colon?
        # Inline function
        consume(TokenType::Colon)
        func = parse_function_signature(name)
        AST::Export.new(name, func)
      else
        # Interface reference
        consume(TokenType::Semicolon)
        AST::Export.new(name, AST::InterfaceRef.new(name))
      end
    end

    # Parse a use statement
    private def parse_use : AST::UseStatement
      consume(TokenType::Use)

      # Parse path (e.g., "wasi:io/streams")
      path = consume(TokenType::Identifier).value

      # Check for .{items}
      items = [] of String
      if current_type.identifier?
        # Single item without braces
        items << consume(TokenType::Identifier).value
      end

      consume(TokenType::Semicolon)

      AST::UseStatement.new(path, items)
    end

    # Parse a type definition
    private def parse_type_def(doc : String? = nil) : AST::TypeDef
      consume(TokenType::Type)
      name = consume(TokenType::Identifier).value
      consume(TokenType::Equals)
      type = parse_type
      consume(TokenType::Semicolon)

      AST::TypeDef.new(name, type, doc)
    end

    # Parse a record type definition
    private def parse_record_type_def(doc : String? = nil) : AST::TypeDef
      consume(TokenType::Record)
      name = consume(TokenType::Identifier).value
      consume(TokenType::LBrace)
      skip_newlines

      fields = [] of AST::Field
      until current_type.r_brace?
        skip_newlines
        break if current_type.r_brace?

        field_doc = collect_doc_comments
        field_name = consume(TokenType::Identifier).value
        consume(TokenType::Colon)
        field_type = parse_type
        consume(TokenType::Comma)
        skip_newlines

        fields << AST::Field.new(field_name, field_type, field_doc)
      end

      consume(TokenType::RBrace)

      AST::TypeDef.new(name, AST::RecordType.new(fields), doc)
    end

    # Parse a variant type definition
    private def parse_variant_type_def(doc : String? = nil) : AST::TypeDef
      consume(TokenType::Variant)
      name = consume(TokenType::Identifier).value
      consume(TokenType::LBrace)
      skip_newlines

      cases = [] of AST::Case
      until current_type.r_brace?
        skip_newlines
        break if current_type.r_brace?

        case_doc = collect_doc_comments
        case_name = consume(TokenType::Identifier).value

        # Check for associated type
        case_type = nil
        if current_type.l_paren?
          consume(TokenType::LParen)
          case_type = parse_type
          consume(TokenType::RParen)
        end

        consume(TokenType::Comma)
        skip_newlines

        cases << AST::Case.new(case_name, case_type, case_doc)
      end

      consume(TokenType::RBrace)

      AST::TypeDef.new(name, AST::VariantType.new(cases), doc)
    end

    # Parse an enum type definition
    private def parse_enum_type_def(doc : String? = nil) : AST::TypeDef
      consume(TokenType::Enum)
      name = consume(TokenType::Identifier).value
      consume(TokenType::LBrace)
      skip_newlines

      cases = [] of String
      until current_type.r_brace?
        skip_newlines
        break if current_type.r_brace?

        cases << consume(TokenType::Identifier).value
        consume(TokenType::Comma)
        skip_newlines
      end

      consume(TokenType::RBrace)

      AST::TypeDef.new(name, AST::EnumType.new(cases), doc)
    end

    # Parse a flags type definition
    private def parse_flags_type_def(doc : String? = nil) : AST::TypeDef
      consume(TokenType::Flags)
      name = consume(TokenType::Identifier).value
      consume(TokenType::LBrace)
      skip_newlines

      flags = [] of String
      until current_type.r_brace?
        skip_newlines
        break if current_type.r_brace?

        flags << consume(TokenType::Identifier).value
        consume(TokenType::Comma)
        skip_newlines
      end

      consume(TokenType::RBrace)

      AST::TypeDef.new(name, AST::FlagsType.new(flags), doc)
    end

    # Parse a resource type definition
    private def parse_resource_type_def(doc : String? = nil) : AST::TypeDef
      consume(TokenType::Resource)
      name = consume(TokenType::Identifier).value
      consume(TokenType::LBrace)
      skip_newlines

      methods = [] of AST::ResourceMethod
      until current_type.r_brace?
        skip_newlines
        break if current_type.r_brace?

        method = parse_resource_method
        methods << method if method
        skip_newlines
      end

      consume(TokenType::RBrace)

      AST::TypeDef.new(name, AST::ResourceType.new(methods), doc)
    end

    # Parse a resource method (constructor, static, or instance method, sync or async)
    private def parse_resource_method : AST::ResourceMethod?
      method_doc = collect_doc_comments

      if current_type.identifier? && @current.value == "constructor"
        advance
        consume(TokenType::LParen)
        params = parse_params
        consume(TokenType::RParen)
        consume(TokenType::Semicolon)
        return AST::ResourceMethod.new(
          AST::ResourceMethod::Kind::Constructor,
          "constructor",
          params,
          [] of AST::Type,
          method_doc
        )
      end

      method_name = consume(TokenType::Identifier).value
      consume(TokenType::Colon)

      kind = AST::ResourceMethod::Kind::Method
      if current_type.identifier? && @current.value == "static"
        kind = AST::ResourceMethod::Kind::Static
        advance
      end

      is_async = false
      if current_type.async?
        is_async = true
        advance
      end

      consume(TokenType::Func)
      consume(TokenType::LParen)

      params = parse_params
      consume(TokenType::RParen)

      results = [] of AST::Type
      if current_type.arrow?
        consume(TokenType::Arrow)
        results = parse_results
      end

      consume(TokenType::Semicolon)

      AST::ResourceMethod.new(
        kind,
        method_name,
        params,
        results,
        method_doc,
        is_async
      )
    end

    # Parse a function definition
    private def parse_function(doc : String? = nil) : AST::Function
      name = consume(TokenType::Identifier).value
      consume(TokenType::Colon)
      parse_function_signature(name, doc)
    end

    # Parse a function signature (supports sync `func` and WASI 0.3 `async func`)
    private def parse_function_signature(name : String, doc : String? = nil) : AST::Function
      is_async = false
      if current_type.async?
        consume(TokenType::Async)
        is_async = true
      end
      consume(TokenType::Func)
      consume(TokenType::LParen)

      params = parse_params
      consume(TokenType::RParen)

      results = [] of AST::Type
      if current_type.arrow?
        consume(TokenType::Arrow)
        results = parse_results
      end

      consume(TokenType::Semicolon)

      AST::Function.new(name, params, results, doc, is_async: is_async)
    end

    # Parse function parameters
    private def parse_params : Array(AST::Param)
      params = [] of AST::Param

      until current_type.r_paren?
        param_name = consume(TokenType::Identifier).value
        consume(TokenType::Colon)
        param_type = parse_type

        params << AST::Param.new(param_name, param_type)

        break unless current_type.comma?
        consume(TokenType::Comma)
      end

      params
    end

    # Parse function results
    private def parse_results : Array(AST::Type)
      results = [] of AST::Type

      # Could be a single type or tuple
      type = parse_type
      results << type

      results
    end

    # Parse a type
    private def parse_type : AST::Type
      case current_type
      # Primitive types
      when .bool?
        consume(TokenType::Bool)
        AST::PrimitiveType::Bool
      when .u8?
        consume(TokenType::U8)
        AST::PrimitiveType::U8
      when .u16?
        consume(TokenType::U16)
        AST::PrimitiveType::U16
      when .u32?
        consume(TokenType::U32)
        AST::PrimitiveType::U32
      when .u64?
        consume(TokenType::U64)
        AST::PrimitiveType::U64
      when .s8?
        consume(TokenType::S8)
        AST::PrimitiveType::S8
      when .s16?
        consume(TokenType::S16)
        AST::PrimitiveType::S16
      when .s32?
        consume(TokenType::S32)
        AST::PrimitiveType::S32
      when .s64?
        consume(TokenType::S64)
        AST::PrimitiveType::S64
      when .f32?
        consume(TokenType::F32)
        AST::PrimitiveType::F32
      when .f64?
        consume(TokenType::F64)
        AST::PrimitiveType::F64
      when .char?
        consume(TokenType::Char)
        AST::PrimitiveType::Char
      when .string?
        consume(TokenType::String)
        AST::PrimitiveType::String
        # Parameterized types
      when .list?
        consume(TokenType::List)
        consume(TokenType::LAngle)
        element_type = parse_type
        consume(TokenType::RAngle)
        AST::ListType.new(element_type)
      when .option?
        consume(TokenType::Option)
        consume(TokenType::LAngle)
        some_type = parse_type
        consume(TokenType::RAngle)
        AST::OptionType.new(some_type)
      when .result?
        consume(TokenType::Result)
        if current_type.l_angle?
          consume(TokenType::LAngle)
          ok_type : AST::Type? = nil
          if current_type.identifier? && @current.value == "_"
            consume(TokenType::Identifier)
          else
            ok_type = parse_type
          end

          err_type = nil
          if current_type.comma?
            consume(TokenType::Comma)
            err_type = parse_type
          end

          consume(TokenType::RAngle)
          AST::ResultType.new(ok_type, err_type)
        else
          AST::ResultType.new
        end
      when .stream?
        consume(TokenType::Stream)
        if current_type.l_angle?
          consume(TokenType::LAngle)
          elem_type = parse_type
          consume(TokenType::RAngle)
          AST::StreamType.new(elem_type)
        else
          AST::StreamType.new
        end
      when .future?
        consume(TokenType::Future)
        if current_type.l_angle?
          consume(TokenType::LAngle)
          elem_type = parse_type
          consume(TokenType::RAngle)
          AST::FutureType.new(elem_type)
        else
          AST::FutureType.new
        end
      when .error_context?
        consume(TokenType::ErrorContext)
        AST::ErrorContextType.new
      when .own?
        consume(TokenType::Own)
        consume(TokenType::LAngle)
        res_name = consume(TokenType::Identifier).value
        consume(TokenType::RAngle)
        AST::OwnType.new(res_name)
      when .borrow?
        consume(TokenType::Borrow)
        consume(TokenType::LAngle)
        res_name = consume(TokenType::Identifier).value
        consume(TokenType::RAngle)
        AST::BorrowType.new(res_name)
      when .tuple?
        consume(TokenType::Tuple)
        consume(TokenType::LAngle)

        types = [] of AST::Type
        types << parse_type

        while current_type.comma?
          consume(TokenType::Comma)
          types << parse_type
        end

        consume(TokenType::RAngle)
        AST::TupleType.new(types)
      when .identifier?
        # Type reference
        name = consume(TokenType::Identifier).value
        AST::TypeRef.new(name)
      else
        raise ParseError.new("Expected type, got #{current_type}")
      end
    end

    # Collect consecutive doc comments
    private def collect_doc_comments : String?
      comments = [] of String

      while current_type.doc_comment?
        comments << @current.value
        advance
        skip_newlines
      end

      comments.empty? ? nil : comments.join("\n")
    end

    # Skip newlines
    private def skip_newlines : Nil
      while current_type.newline?
        advance
      end
    end

    # Get current token type
    private def current_type : TokenType
      @current.type
    end

    # Advance to next token
    private def advance : Nil
      @pos += 1
      @current = @pos < @tokens.size ? @tokens[@pos] : @tokens[-1]
    end

    # Consume a token of a specific type
    private def consume(type : TokenType) : Token
      if @current.type != type
        raise ParseError.new("Expected #{type}, got #{@current.type} at #{@current.line}:#{@current.column}")
      end

      token = @current
      advance
      token
    end
  end
end
