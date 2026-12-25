module Awsm::Component::WIT
  # Writes syntax trees as formatted text. All comments that belong to an item
  # become documentation.
  #
  # ```
  # file = Awsm::Component::WIT::Parser.parse("package a:b; world c{import d:func();}")
  # Awsm::Component::WIT::Printer.print(file)
  # # package a:b;
  # #
  # # world c {
  # #   import d: func();
  # # }
  # ```
  class Printer
    # Prints a file that was parsed, but not resolved.
    def self.print(file : AST::File) : String
      String.build { |io| print(file, io) }
    end

    # :ditto:
    def self.print(file : AST::File, io : IO) : Nil
      new(io).file(file)
    end

    # Prints resolved packages: the root, and all others nested in it.
    #
    # Comments that are not documentation are lost, as are gated definitions
    # whose feature was not enabled.
    def self.print(resolution : Resolution) : String
      others = resolution.packages.values.reject(&.same?(resolution.root))
      print(SyntaxBuilder.file(resolution.root, "", others))
    end

    # Prints a single resolved package, without those that it refers to.
    def self.print(package : Package) : String
      print(SyntaxBuilder.file(package, ""))
    end

    protected def initialize(@io : IO)
      @depth = 0
    end

    private def line(& : ->) : Nil
      @io << "  " * @depth
      yield
      @io << '\n'
    end

    private def line(text : String) : Nil
      line { @io << text }
    end

    private def block(header : String, items : Array(T), separate : Bool = false, & : T ->) : Nil forall T
      return line("#{header} {}") if items.empty?
      line("#{header} {")
      @depth += 1
      items.each_with_index do |item, i|
        @io << '\n' if separate && i > 0
        yield item
      end
      @depth -= 1
      line("}")
    end

    protected def file(file : AST::File) : Nil
      file.package.try do |package|
        docs(package.metadata.docs)
        line("package #{package_name(package.name)};")
        @io << '\n' unless file.items.empty?
      end
      file.items.each_with_index do |item, i|
        @io << '\n' if i > 0
        if item.is_a?(AST::NestedPackage)
          docs(item.declaration.metadata.docs)
          block("package #{package_name(item.declaration.name)}", item.items, separate: true) { |inner| package_item(inner) }
        else
          package_item(item)
        end
      end
    end

    private def docs(text : String?) : Nil
      text.try &.each_line { |content| line(content.empty? ? "///" : "/// #{content}") }
    end

    private def metadata(metadata : Metadata) : Nil
      docs(metadata.docs)
      metadata.since.try { |version| line("@since(version = #{version})") }
      metadata.unstable.try { |feature| line("@unstable(feature = #{escape(feature)})") }
      metadata.deprecated.try { |version| line("@deprecated(version = #{version})") }
      metadata.external_id.try { |id| line("@external-id(#{quote(id)})") }
    end

    private def quote(text : String) : String
      String.build do |io|
        io << '"'
        text.each_char do |char|
          case char
          when '"', '\\' then io << '\\' << char
          when .ascii_control?, '\u{80}'..'\u{9f}', '\u{149}', '\u{202a}'..'\u{202e}', '\u{2066}'..'\u{2069}', '\u{673}', '\u{f77}', '\u{f79}', '\u{17a3}', '\u{17a4}', '\u{17b4}', '\u{17b5}'
            io << "\\u{" << char.ord.to_s(16) << '}'
          else io << char
          end
        end
        io << '"'
      end
    end

    private def package_name(name : PackageName) : String
      "#{package_path(name)}#{name.version.try { |version| "@#{version}" }}"
    end

    private def package_path(name : PackageName) : String
      namespace = name.namespace.split(':').join(':') { |part| escape(part) }
      "#{namespace}:#{name.name.split('/').join('/') { |part| escape(part) }}"
    end

    private def escape(name : AST::Identifier | String) : String
      name = name.to_s
      Token::KEYWORDS.includes?(name) ? "%#{name}" : name
    end

    private def path(path : AST::Path) : String
      package = path.package || return escape(path.name)
      "#{package_path(package)}/#{escape(path.name)}#{package.version.try { |version| "@#{version}" }}"
    end

    private def renamed(name : String, other : AST::Identifier?) : String
      other ? "#{name} as #{escape(other)}" : name
    end

    private def package_item(item : AST::PackageItem) : Nil
      metadata(item.metadata)
      case item
      in AST::FileUse   then line("use #{renamed(path(item.path), item.alias)};")
      in AST::Interface then block("interface #{escape(item.name)}", item.items) { |inner| interface_item(inner) }
      in AST::World     then block("world #{escape(item.name)}", item.items) { |inner| world_item(inner) }
      end
    end

    private def interface_item(item : AST::InterfaceItem) : Nil
      metadata(item.metadata)
      case item
      in AST::Use            then use(item)
      in AST::TypeDefinition then definition(item)
      in AST::Function       then line("#{escape(item.name)}: #{signature(item)};")
      end
    end

    private def world_item(item : AST::WorldItem) : Nil
      metadata(item.metadata)
      case item
      in AST::Use            then use(item)
      in AST::TypeDefinition then definition(item)
      in AST::Include
        next_line = "include #{path(item.path)}"
        return line("#{next_line};") if item.names.empty?
        block("#{next_line} with", item.names) { |(name, other)| line("#{renamed(escape(name), other)},") }
      in AST::Extern
        head = item.export ? "export " : "import "
        head += "#{item.name.try { |name| escape(name) }}: " if item.name
        case inner = item.item
        in AST::Function  then line("#{head}#{signature(inner)};")
        in AST::Path      then line("#{head}#{path(inner)};")
        in AST::Interface then block("#{head}interface", inner.items) { |inner_item| interface_item(inner_item) }
        end
      end
    end

    private def use(item : AST::Use) : Nil
      names = item.names.join(", ") { |name| renamed(escape(name.name), name.alias) }
      line("use #{path(item.path)}.{#{names}};")
    end

    private def signature(function : AST::Function) : String
      String.build do |io|
        io << "static " if function.static
        io << "async " if function.async
        io << (function.accessor.none? ? "func" : function.accessor.to_s.downcase)
        io << params(function)
      end
    end

    private def params(function : AST::Function) : String
      params = function.params.join(", ") { |param| "#{escape(param.name)}: #{type(param.type)}" }
      "(#{params})#{function.result.try { |result| " -> #{type(result)}" }}"
    end

    private def definition(item : AST::TypeDefinition) : Nil
      name = escape(item.name)
      case definition = item.definition
      in AST::AliasDef   then line("type #{name} = #{type(definition.type)};")
      in AST::RecordDef  then members("record #{name}", definition.fields) { |field| "#{escape(field.name)}: #{type(field.type)}" }
      in AST::VariantDef then members("variant #{name}", definition.cases) { |item| "#{escape(item.name)}#{item.type.try { |payload| "(#{type(payload)})" }}" }
      in AST::UnionDef   then members("union #{name}", definition.cases) { |item| "#{escape(item.name)}(#{type(item.type)})" }
      in AST::EnumDef    then members("enum #{name}", definition.cases) { |label| escape(label.name) }
      in AST::FlagsDef   then members("flags #{name}", definition.flags) { |label| escape(label.name) }
      in AST::ResourceDef
        return line("resource #{name};") if definition.methods.empty?
        block("resource #{name}", definition.methods) do |method|
          metadata(method.metadata)
          line(method.constructor ? "constructor#{params(method)};" : "#{escape(method.name)}: #{signature(method)};")
        end
      end
    end

    private def members(header : String, items : Array(T), & : T -> String) : Nil forall T
      block(header, items) do |item|
        docs(item.docs)
        line("#{yield item},")
      end
    end

    private def type(type : AST::Type) : String
      case type
      in AST::Primitive  then type.label
      in AST::Identifier then escape(type)
      in AST::ListType   then "list<#{type(type.element)}#{type.length.try { |length| ", #{length}" }}>"
      in AST::MapType    then "map<#{type.key.label}, #{type(type.value)}>"
      in AST::OptionType then "option<#{type(type.payload)}>"
      in AST::TupleType  then "tuple<#{type.types.join(", ") { |item| type(item) }}>"
      in AST::StreamType then "stream#{type.element.try { |element| "<#{type(element)}>" }}"
      in AST::FutureType then "future#{type.element.try { |element| "<#{type(element)}>" }}"
      in AST::HandleType then "#{type.borrow? ? "borrow" : "own"}<#{escape(type.resource)}>"
      in AST::ResultType
        ok = type.ok
        error = type.error
        return "result" unless ok || error
        "result<#{ok ? type(ok) : "_"}#{error ? ", #{type(error)}" : ""}>"
      end
    end
  end
end
