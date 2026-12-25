module Awsm::Component::WIT
  # Parses a single text without resolving the names in it.
  #
  # ```
  # file = Awsm::Component::WIT::Parser.parse("package a:b; interface c { d: func(); }")
  # file.package.try(&.name.to_s) # => "a:b"
  # ```
  #
  # Every step of the parser consumes a token or fails, and the nesting of types
  # is bounded.
  class Parser
    # How deep types can be nested.
    MAX_TYPE_DEPTH = 100

    # Parses a text; `name` is used in error messages.
    #
    # Raises `ParseError`.
    def self.parse(text : String, name : String = "input.wit") : AST::File
      new(Source.new(name, text)).file
    end

    @token : Token

    protected def initialize(source : Source)
      @lexer = Lexer.new(source)
      @token = @lexer.next_token
      @type_depth = 0
    end

    private def fail(message : String, position : Position = @token.position) : NoReturn
      raise ParseError.new(message, position.location)
    end

    # Moves on and returns the token that was current.
    private def advance : Token
      token = @token
      @token = @lexer.next_token
      token
    end

    private def accept(symbol : String) : Bool
      return false unless @token.symbol?(symbol)
      advance
      true
    end

    private def accept_keyword(text : String) : Bool
      return false unless @token.keyword?(text)
      advance
      true
    end

    private def expect(symbol : String) : Nil
      accept(symbol) || fail("expected `#{symbol}`, found #{@token}")
    end

    private def expect_keyword(text : String) : Nil
      accept_keyword(text) || fail("expected `#{text}`, found #{@token}")
    end

    private def identifier : AST::Identifier
      fail("expected an identifier, found #{@token}") unless @token.kind.identifier?
      token = advance
      AST::Identifier.new(token.text, token.position)
    end

    # Items separated by commas, optionally with one at the end.
    private def list(open : String, close : String, & : -> T) : Array(T) forall T
      expect(open)
      items = [] of T
      until accept(close)
        items << yield
        next if accept(",")
        expect(close)
        break
      end
      items
    end

    private def block(& : ->) : Nil
      expect("{")
      until accept("}")
        yield
      end
    end

    protected def file : AST::File
      declaration = nil
      items = [] of AST::PackageItem | AST::NestedPackage
      until @token.kind.end_of_file?
        metadata = self.metadata
        if @token.keyword?("package")
          package = package_declaration(metadata)
          if items.empty? && declaration.nil? && accept(";")
            declaration = package
          else
            nested = [] of AST::PackageItem
            block { nested << package_item(self.metadata) }
            items << AST::NestedPackage.new(package, nested)
          end
        else
          items << package_item(metadata)
        end
      end
      AST::File.new(declaration, items)
    end

    private def forbid_attributes(metadata : Metadata, what : String) : Nil
      fail("#{what} cannot have attributes") if metadata.gated? || metadata.deprecated || metadata.external_id
    end

    private def package_declaration(metadata : Metadata) : AST::PackageDeclaration
      forbid_attributes(metadata, "packages")
      position = advance.position
      namespace = identifier
      expect(":")
      AST::PackageDeclaration.new(metadata, package_name(namespace), position)
    end

    # The rest of a package name after the first colon.
    private def package_name(namespace : AST::Identifier) : PackageName
      namespaces, names = package_parts(namespace)
      PackageName.new(namespaces.join(':'), names.join('/'), version)
    end

    # The namespaces and the names of a package or member of a package, of which
    # the first namespace and the colon after it have been read.
    private def package_parts(first : AST::Identifier) : {Array(AST::Identifier), Array(AST::Identifier)}
      namespaces = [first]
      names = [identifier]
      while accept(":")
        namespaces << names.pop
        names << identifier
      end
      while accept("/")
        names << identifier
      end
      {namespaces, names}
    end

    private def version : String?
      @token.symbol?("@") ? version_text : nil
    end

    private def package_item(metadata : Metadata) : AST::PackageItem
      case
      when @token.keyword?("use")       then file_use(metadata)
      when @token.keyword?("interface") then interface(metadata)
      when @token.keyword?("world")     then world(metadata)
      when @token.keyword?("package")   then fail("packages can only be nested at the top of a file")
      else                                   fail("expected `use`, `interface` or `world`, found #{@token}")
      end
    end

    # Comments and attributes before an item.
    private def metadata : Metadata
      docs = @token.docs
      metadata = Metadata.new(docs)
      while @token.symbol?("@")
        start = @token.position
        advance
        name = identifier
        fail("attribute `@#{name}` occurs twice", start) if attribute?(metadata, name.name)
        metadata = attribute(metadata, name)
        docs ||= @token.docs
      end
      fail("`@since` and `@unstable` exclude each other") if metadata.since && metadata.unstable
      fail("`@deprecated` requires `@since` or `@unstable`") if metadata.deprecated && !metadata.gated?
      metadata.copy_with(docs: docs)
    end

    private def attribute?(metadata : Metadata, name : String) : Bool
      value = case name
              when "since"       then metadata.since
              when "unstable"    then metadata.unstable
              when "deprecated"  then metadata.deprecated
              when "external-id" then metadata.external_id
              end
      !value.nil?
    end

    private def attribute(metadata : Metadata, name : AST::Identifier) : Metadata
      expect("(")
      metadata = case name.name
                 when "since"       then metadata.copy_with(since: version_field)
                 when "deprecated"  then metadata.copy_with(deprecated: version_field)
                 when "unstable"    then metadata.copy_with(unstable: feature_field)
                 when "external-id" then metadata.copy_with(external_id: external_id)
                 else                    fail("unknown attribute `@#{name}`", name.position)
                 end
      expect(")")
      metadata
    end

    private def field(name : String) : Nil
      actual = identifier
      fail("expected `#{name}`, found `#{actual}`", actual.position) unless actual.name == name
      fail("expected `=`, found #{@token}") unless @token.symbol?("=")
    end

    private def version_field : String
      field("version")
      version_text
    end

    # Versions are not made of tokens, so the lexer must be right before one.
    private def version_text : String
      @lexer.skip_blanks
      text = @lexer.version
      advance
      text
    end

    private def feature_field : String
      field("feature")
      advance
      identifier.name
    end

    private def external_id : String
      fail("expected a string, found #{@token}") unless @token.kind.string?
      advance.text
    end

    private def reject_external_id(metadata : Metadata, what : String) : Nil
      fail("`@external-id` is not allowed on #{what}") if metadata.external_id
    end

    private def file_use(metadata : Metadata) : AST::FileUse
      forbid_attributes(metadata, "`use` outside of interfaces and worlds")
      advance
      path = self.path
      name = accept_keyword("as") ? identifier : nil
      expect(";")
      AST::FileUse.new(metadata, path, name)
    end

    private def path : AST::Path
      path_after(identifier)
    end

    private def path_after(first : AST::Identifier) : AST::Path
      return AST::Path.new(nil, first) unless accept(":")
      namespaces, names = package_parts(first)
      # Reports that there should be a member.
      expect("/") if names.size == 1
      member_path(namespaces, names)
    end

    private def member_path(namespaces : Array(AST::Identifier), names : Array(AST::Identifier)) : AST::Path
      name = names.pop
      AST::Path.new(PackageName.new(namespaces.join(':'), names.join('/'), version), name)
    end

    private def use(metadata : Metadata) : AST::Use
      reject_external_id(metadata, "`use`")
      advance
      path = self.path
      expect(".")
      names = list("{", "}") { AST::UseName.new(identifier, accept_keyword("as") ? identifier : nil) }
      expect(";")
      AST::Use.new(metadata, path, names)
    end

    private def interface(metadata : Metadata) : AST::Interface
      reject_external_id(metadata, "interfaces")
      advance
      AST::Interface.new(metadata, identifier, interface_items)
    end

    private def interface_items : Array(AST::InterfaceItem)
      items = [] of AST::InterfaceItem
      block do
        metadata = self.metadata
        items << case
        when @token.keyword?("use")  then use(metadata)
        when @token.kind.identifier? then function(metadata, identifier)
        else                              type_definition(metadata) || fail("expected a type, function or `use`, found #{@token}")
        end
      end
      items
    end

    private def world(metadata : Metadata) : AST::World
      reject_external_id(metadata, "worlds")
      advance
      name = identifier
      items = [] of AST::WorldItem
      block { items << world_item(self.metadata) }
      AST::World.new(metadata, name, items)
    end

    private def world_item(metadata : Metadata) : AST::WorldItem
      case
      when @token.keyword?("import"), @token.keyword?("export") then extern(metadata)
      when @token.keyword?("include")                           then include_item(metadata)
      when @token.keyword?("use")                               then use(metadata)
      else
        type_definition(metadata) || fail("expected `import`, `export`, `include`, `use` or a type, found #{@token}")
      end
    end

    private def include_item(metadata : Metadata) : AST::Include
      reject_external_id(metadata, "`include`")
      advance
      path = self.path
      names = [] of {AST::Identifier, AST::Identifier}
      if accept_keyword("with")
        names = list("{", "}") do
          name = identifier
          expect_keyword("as")
          {name, identifier}
        end
      else
        expect(";")
      end
      AST::Include.new(metadata, path, names)
    end

    private def extern(metadata : Metadata) : AST::Extern
      export = advance.text == "export"
      name = identifier
      if @token.symbol?(":")
        # Tells `a: b:c:d/e` from `a:b:c:d/e`.
        separate = @lexer.blank?
        advance
        if @token.keyword?("interface")
          advance
          return AST::Extern.new(metadata, export, name, AST::Interface.new(metadata, name, interface_items))
        elsif accessor? || !@token.kind.identifier?
          return AST::Extern.new(metadata, export, name, function_after(metadata, name))
        end
        namespaces, names = package_parts(name)
        if names.size == 1 && namespaces.size == 1
          item = AST::Path.new(nil, names.first)
        elsif names.size > 1 && (namespaces.size == 2 || (separate && namespaces.size > 2))
          # `name: namespace:package/interface`.
          item = member_path(namespaces[1..], names)
        else
          # What looked like a name was the namespace of a path.
          expect("/") if names.size == 1
          item = member_path(namespaces, names)
          name = nil
        end
      else
        item = AST::Path.new(nil, name)
        name = nil
      end
      expect(";")
      AST::Extern.new(metadata, export, name, item)
    end

    private def function(metadata : Metadata, name : AST::Identifier) : AST::Function
      expect(":")
      function_after(metadata, name)
    end

    # `get` and `set` are no keywords; a parameter list tells them from names.
    private def accessor? : Bool
      @token.kind.identifier? && @token.text.in?("get", "set") && @lexer.follows?('(')
    end

    # The rest of a function after its name and colon.
    private def function_after(metadata : Metadata, name : AST::Identifier, static : Bool = false) : AST::Function
      accessor = Accessor::None
      async = false
      if accessor?
        accessor = advance.text == "get" ? Accessor::Get : Accessor::Set
      else
        async = accept_keyword("async")
        expect_keyword("func")
      end
      params = self.params
      result = accept("->") ? type : nil
      expect(";")
      AST::Function.new(metadata, name, params, result, async, accessor, static)
    end

    private def params : Array(AST::Param)
      list("(", ")") do
        name = identifier
        expect(":")
        AST::Param.new(name, type)
      end
    end

    private def type_definition(metadata : Metadata) : AST::TypeDefinition?
      return nil unless @token.kind.keyword?
      case @token.text
      when "type"
        advance
        name = identifier
        expect("=")
        definition = AST::AliasDef.new(type)
        expect(";")
      when "record"
        name = definition_name
        definition = AST::RecordDef.new(list("{", "}") { record_field })
      when "variant"
        name = definition_name
        definition = AST::VariantDef.new(list("{", "}") { variant_case })
      when "union"
        name = definition_name
        definition = AST::UnionDef.new(list("{", "}") { union_case })
      when "enum"
        name = definition_name
        definition = AST::EnumDef.new(list("{", "}") { label })
      when "flags"
        name = definition_name
        definition = AST::FlagsDef.new(list("{", "}") { label })
      when "resource"
        name = definition_name
        definition = resource(name)
      else
        return nil
      end
      AST::TypeDefinition.new(metadata, name, definition)
    end

    private def definition_name : AST::Identifier
      advance
      identifier
    end

    private def record_field : AST::Field
      docs = @token.docs
      name = identifier
      expect(":")
      AST::Field.new(name, type, docs)
    end

    private def variant_case : AST::Case
      docs = @token.docs
      name = identifier
      return AST::Case.new(name, nil, docs) unless accept("(")
      payload = type
      expect(")")
      AST::Case.new(name, payload, docs)
    end

    private def union_case : AST::Field
      docs = @token.docs
      name = identifier
      expect("(")
      payload = type
      expect(")")
      AST::Field.new(name, payload, docs)
    end

    private def label : AST::Label
      docs = @token.docs
      AST::Label.new(identifier, docs)
    end

    private def resource(name : AST::Identifier) : AST::ResourceDef
      methods = [] of AST::Function
      return AST::ResourceDef.new(methods) if accept(";")
      block { methods << method(self.metadata, name) }
      AST::ResourceDef.new(methods)
    end

    private def method(metadata : Metadata, resource : AST::Identifier) : AST::Function
      if @token.keyword?("constructor")
        position = advance.position
        params = self.params
        result = accept("->") ? type : nil
        expect(";")
        return AST::Function.new(metadata, AST::Identifier.new(resource.name, position), params, result, constructor: true)
      end
      name = identifier
      expect(":")
      function_after(metadata, name, static: accept_keyword("static"))
    end

    private def type : AST::Type
      fail("types are nested too deeply") if @type_depth == MAX_TYPE_DEPTH
      @type_depth += 1
      type = nested_type
      @type_depth -= 1
      type
    end

    private def nested_type : AST::Type
      return identifier if @token.kind.identifier?
      fail("expected a type, found #{@token}") unless @token.kind.keyword?
      AST::Primitive.each { |primitive| return primitive if accept_keyword(primitive.label) }
      case name = @token.text
      when "list"   then list_type
      when "map"    then map_type
      when "result" then result_type
      when "tuple"
        advance
        types = list("<", ">") { type }
        fail("tuples cannot be empty") if types.empty?
        AST::TupleType.new(types)
      when "option"
        advance
        AST::OptionType.new(parameter { type })
      when "stream"
        advance
        AST::StreamType.new(@token.symbol?("<") ? parameter { type } : nil)
      when "future"
        advance
        AST::FutureType.new(@token.symbol?("<") ? parameter { type } : nil)
      when "own", "borrow"
        advance
        AST::HandleType.new(parameter { identifier }, borrow: name == "borrow")
      else
        fail("expected a type, found #{@token}")
      end
    end

    private def parameter(& : -> T) : T forall T
      expect("<")
      result = yield
      expect(">")
      result
    end

    private def list_type : AST::ListType
      advance
      parameter do
        element = type
        length = nil
        if accept(",")
          fail("expected a length, found #{@token}") unless @token.kind.integer?
          length = @token.text.to_u32? || fail("the length of the list is too large")
          advance
        end
        AST::ListType.new(element, length)
      end
    end

    private def map_type : AST::MapType
      advance
      parameter do
        position = @token.position
        key = type
        if !key.is_a?(AST::Primitive) || key.f32? || key.f64? || key.error_context?
          fail("map keys must be booleans, integers, characters or strings", position)
        end
        expect(",")
        AST::MapType.new(key, type)
      end
    end

    private def result_type : AST::ResultType
      advance
      return AST::ResultType.new(nil, nil) unless @token.symbol?("<")
      parameter do
        if accept_keyword("_")
          expect(",")
          next AST::ResultType.new(nil, type)
        end
        ok = type
        AST::ResultType.new(ok, accept(",") ? type : nil)
      end
    end
  end
end
