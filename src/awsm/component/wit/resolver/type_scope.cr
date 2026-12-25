module Awsm::Component::WIT
  # :nodoc:
  # The named types of an interface or world.
  class TypeScope
    MAX_FLAGS = 32

    # Active types by name.
    getter types = {} of String => TypeDef

    # The active resources that are defined here, with their definitions.
    getter resources = [] of {TypeDef, AST::ResourceDef}

    @definitions = {} of String => {AST::TypeDefinition | AST::Use, AST::Identifier}
    @inactive = Set(String).new

    # `interface` finds what a path refers to.
    def initialize(@owner : Interface | World, @gates : Gates, items : Array, @interface : AST::Path -> Interface)
      @functions = Set(String).new
      items.each do |item|
        case item
        when AST::TypeDefinition then declare(item.name, item, item.name)
        when AST::Use            then item.names.each { |name| declare(name.local, item, name.name) }
        when AST::Function
          # Whether features are active does not matter to names.
          fail("function `#{item.name}` is defined twice", item.name) unless @functions.add?(full_name(item))
        end
      end
      @functions.each do |name|
        @definitions[name]?.try { |_, original| fail("`#{name}` is both a type and a function", original) }
      end
      # Empty lists of names still refer to an interface.
      items.each { |item| used_interface(item) if item.is_a?(AST::Use) }
      sorted_names.each { |name| define(name) }
    end

    private def full_name(function : AST::Function) : String
      function.accessor.none? ? function.name.name : "[#{function.accessor.to_s.downcase}]#{function.name}"
    end

    # The same for the functions of a resource.
    private def check_unique(methods : Array(AST::Function)) : Nil
      names = Set(String).new
      methods.each do |method|
        next if names.add?("#{full_name(method)} #{method.constructor}")
        fail(method.constructor ? "there are several constructors" : "function `#{method.name}` is defined twice", method.name)
      end
    end

    private def fail(message : String, name : AST::Identifier) : NoReturn
      raise ResolutionError.new(message, name.position.location)
    end

    private def declare(name : AST::Identifier, item : AST::TypeDefinition | AST::Use, original : AST::Identifier) : Nil
      fail("`#{name}` is defined twice", name) if @definitions.has_key?(name.name)
      @definitions[name.name] = {item, original}
      item.as?(AST::TypeDefinition).try(&.definition.as?(AST::ResourceDef)).try { |resource| check_unique(resource.methods) }
      return if @gates.active?(item.metadata, name.position)
      check_methods(item, name)
      @inactive << name.name
    end

    # An inactive resource cannot have active methods.
    private def check_methods(item : AST::TypeDefinition | AST::Use, name : AST::Identifier) : Nil
      return unless item.is_a?(AST::TypeDefinition) && (resource = item.definition).is_a?(AST::ResourceDef)
      method = resource.methods.find { |method| @gates.active?(method.metadata, method.name.position) } || return
      fail("`#{method.name}` must have the feature gate of resource `#{name}`", method.name)
    end

    private def used_interface(use : AST::Use) : Interface?
      @interface.call(use.path) if @gates.active?(use.metadata, use.path.name.position)
    end

    private def sorted_names : Array(String)
      Ordering.sort(@definitions.keys,
        ->(name : String) { dependencies(@definitions[name][0]) },
        ->(name : String) { fail("type `#{name}` depends on itself", local_name(name)) })
    end

    private def local_name(name : String) : AST::Identifier
      item, original = @definitions[name]
      item.is_a?(AST::Use) ? AST::Identifier.new(name, original.position) : original
    end

    private def dependencies(item : AST::TypeDefinition | AST::Use) : Array(String)
      names = [] of String
      return names unless item.is_a?(AST::TypeDefinition)
      each_type(item.definition) do |type|
        mentioned(type) { |name| @definitions.has_key?(name.name) ? names << name.name : unknown(name) }
      end
      names
    end

    private def each_type(definition : AST::Definition, & : AST::Type ->) : Nil
      case definition
      in AST::AliasDef                                 then yield definition.type
      in AST::RecordDef                                then definition.fields.each { |field| yield field.type }
      in AST::UnionDef                                 then definition.cases.each { |item| yield item.type }
      in AST::VariantDef                               then definition.cases.each { |item| item.type.try { |type| yield type } }
      in AST::EnumDef, AST::FlagsDef, AST::ResourceDef then nil
      end
    end

    private def mentioned(type : AST::Type, &block : AST::Identifier ->) : Nil
      case type
      in AST::Primitive                   then nil
      in AST::Identifier                  then block.call(type)
      in AST::HandleType                  then block.call(type.resource)
      in AST::ListType                    then mentioned(type.element, &block)
      in AST::MapType                     then mentioned(type.value, &block)
      in AST::OptionType                  then mentioned(type.payload, &block)
      in AST::TupleType                   then type.types.each { |item| mentioned(item, &block) }
      in AST::StreamType, AST::FutureType then type.element.try { |element| mentioned(element, &block) }
      in AST::ResultType
        type.ok.try { |ok| mentioned(ok, &block) }
        type.error.try { |error| mentioned(error, &block) }
      end
    end

    # Raises unless the names of types in a function exist, active or not.
    def check_names(function : AST::Function) : Nil
      types = function.params.map(&.type)
      function.result.try { |type| types << type }
      types.each do |type|
        mentioned(type) { |name| unknown(name) unless @definitions.has_key?(name.name) }
      end
    end

    private def unknown(name : AST::Identifier) : NoReturn
      fail(@functions.includes?(name.name) ? "function `#{name}` is not a type" : "type `#{name}` is not known", name)
    end

    private def define(name : String) : Nil
      return if @inactive.includes?(name)
      item, original = @definitions[name]
      case item
      in AST::Use
        interface = @interface.call(item.path)
        type = interface.types[original.name]? || fail("interface `#{item.path.name}` has no type `#{original}`", original)
        @types[name] = TypeDef.new(name, item.metadata.copy_with(docs: nil), @owner, type)
      in AST::TypeDefinition
        type = begin
          TypeDef.new(name, item.metadata, @owner, definition(item.definition, original))
        rescue error : ResolutionError
          raise error if error.location
          fail(error.message || "invalid type", original)
        end
        @types[name] = type
        item.definition.as?(AST::ResourceDef).try { |resource| @resources << {type, resource} }
      end
    end

    # Resolves the type for a use other than as the whole of an alias, where the
    # name of a resource stands for an owned handle.
    def resolve(type : AST::Type) : Type
      case type
      in AST::Primitive  then type
      in AST::ListType   then ListType.new(resolve(type.element), type.length)
      in AST::MapType    then MapType.new(type.key, resolve(type.value))
      in AST::OptionType then OptionType.new(resolve(type.payload))
      in AST::ResultType then ResultType.new(resolve(type.ok), resolve(type.error))
      in AST::TupleType  then TupleType.new(type.types.map { |item| resolve(item).as(Type) })
      in AST::StreamType then StreamType.new(sent(type.element, "stream"))
      in AST::FutureType then FutureType.new(sent(type.element, "future"))
      in AST::Identifier
        named = find(type)
        named.resource? ? OwnType.new(named) : named
      in AST::HandleType
        resource = find(type.resource)
        fail("`#{type.resource}` is not a resource", type.resource) unless resource.resource?
        type.borrow? ? BorrowType.new(resource) : OwnType.new(resource)
      end
    end

    # :ditto:
    def resolve(type : Nil) : Nil
    end

    # The type of what a stream or future passes on, which may be long after the
    # function that got it has returned. So nothing can be lent that way.
    private def sent(element : AST::Type?, kind : String) : Type?
      type = resolve(element)
      raise ResolutionError.new("a `#{kind}` cannot contain a borrowed handle") if type && TypeDef.borrows?(type)
      type
    end

    private def find(name : AST::Identifier) : TypeDef
      if type = @types[name.name]?
        return type
      end
      fail("type `#{name}` belongs to a feature that is not active", name) if @inactive.includes?(name.name)
      unknown(name)
    end

    private def definition(definition : AST::Definition, name : AST::Identifier) : Definition
      case definition
      in AST::AliasDef
        type = definition.type
        type.is_a?(AST::Identifier) ? find(type) : resolve(type)
      in AST::RecordDef
        check_labels("field", definition.fields.map(&.name), name)
        RecordType.new(definition.fields.map { |field| Field.new(field.name.name, resolve(field.type), field.docs) })
      in AST::VariantDef
        check_labels("case", definition.cases.map(&.name), name)
        VariantType.new(definition.cases.map { |item| Case.new(item.name.name, resolve(item.type), item.docs) })
      in AST::UnionDef
        check_labels("case", definition.cases.map(&.name), name)
        cases = definition.cases.map { |item| Field.new(item.name.name, resolve(item.type), item.docs) }
        UnionCases.check(cases)
        UnionType.new(cases)
      in AST::EnumDef
        check_labels("case", definition.cases.map(&.name), name)
        EnumType.new(labels(definition.cases))
      in AST::FlagsDef
        check_labels("flag", definition.flags.map(&.name), name)
        fail("`#{name}` has more than #{MAX_FLAGS} flags", name) if definition.flags.size > MAX_FLAGS
        FlagsType.new(labels(definition.flags))
      in AST::ResourceDef then ResourceType.new
      end
    end

    private def labels(labels : Array(AST::Label)) : Array(Label)
      labels.map { |label| Label.new(label.name.name, label.docs) }
    end

    private def check_labels(what : String, labels : Array(AST::Identifier), name : AST::Identifier) : Nil
      fail("`#{name}` cannot be empty", name) if labels.empty?
      names = UniqueNames.new(what)
      labels.each { |label| names.add(label) }
    end

    # Checks that all types in an inactive interface or world are inactive too.
    def self.check_inactive(items : Array, gates : Gates) : Nil
      items.each do |item|
        name = case item
               when AST::TypeDefinition then item.name
               when AST::Use            then item.names.first?.try(&.name)
               when AST::Extern         then item.item.as?(AST::Interface).try { |inner| check_inactive(inner.items, gates) }
               end
        next unless name && gates.active?(item.metadata, name.position)
        raise ResolutionError.new("type `#{name}` must have the feature gate of what contains it", name.position.location)
      end
    end
  end
end
