module Awsm::Component::WIT
  # Finds the named types that the types of a component stand for.
  #
  # :nodoc:
  class TypeDecoder
    @values = {} of Types::ValueType => TypeDef
    @resources = {} of Types::ResourceType => TypeDef
    @structures = {} of Types::ValueType => Type

    def initialize
      @values.compare_by_identity
      @resources.compare_by_identity
      @structures.compare_by_identity
    end

    private def fail(message : String) : NoReturn
      raise ResolutionError.new("this component cannot be expressed in WIT: #{message}")
    end

    # Makes a named type from one that was imported or exported under the name.
    def define(name : String, type : Types::AnyType, owner : Interface | World, docs : PackageDocs::Entry, external_id : String?) : TypeDef
      fail("the type `#{name}` does not have a plain name") unless Names.label?(name)
      original = find(type)
      if original && owner.is_a?(Interface) && original.owner.is_a?(World)
        fail("type `#{name}` of interface `#{owner.id}` is defined in a world")
      end
      definition = original || definition(name, type, docs)
      result = TypeDef.new(name, docs.metadata(external_id), owner, definition)
      remember(type, result)
      result
    end

    # Notes that a type is one that is known already.
    def identify(type : Types::AnyType, known : TypeDef, interface : Interface) : Nil
      # Both must come from the same place.
      original = find(type).try { |found| found if found != known && found.owner != interface }
      definition = known.definition.as?(TypeDef).try { |found| found if found.owner != interface }
      fail("uses of interface `#{interface.id}` disagree on where its type `#{known.name}` comes from") unless original == definition
      remember(type, known)
    end

    private def remember(type : Types::AnyType, known : TypeDef) : Nil
      case type
      when Types::ValueType    then @values[type] ||= known
      when Types::ResourceType then @resources[type] ||= known
      else                          fail("`#{known.name}` is not the type of a value")
      end
    end

    # The named type that a type is, or is another name for.
    private def find(type : Types::AnyType) : TypeDef?
      case type
      when Types::ValueType
        while type
          @values[type]?.try { |known| return known }
          type = type.alias_of
        end
      when Types::ResourceType
        while type
          @resources[type]?.try { |known| return known }
          type = type.alias_of
        end
      end
    end

    private def definition(name : String, type : Types::AnyType, docs : PackageDocs::Entry) : Definition
      item = ->(member : String) { docs["items", member].docs }
      case type
      when Types::ResourceType then ResourceType.new
      when Types::RecordType   then RecordType.new(type.fields.map { |field| Field.new(field.name, resolve(field.type), item.call(field.name)) })
      when Types::UnionType    then UnionType.new(type.cases.map { |case_| Field.new(case_.name, resolve(case_.type), item.call(case_.name)) })
      when Types::VariantType  then VariantType.new(type.cases.map { |case_| Case.new(case_.name, resolve(case_.type), item.call(case_.name)) })
      when Types::EnumType     then EnumType.new(type.labels.map { |label| Label.new(label, item.call(label)) })
      when Types::FlagsType    then FlagsType.new(type.labels.map { |label| Label.new(label, item.call(label)) })
      when Types::ValueType    then structure(type)
      else                          fail("`#{name}` is not the type of a value")
      end
    end

    # The type of a parameter, field or other part.
    def resolve(type : Types::ValueType) : Type
      return type.kind if type.is_a?(Types::PrimitiveType) && type.alias_of.nil?
      find(type) || (@structures[type] ||= structure(type))
    end

    # :ditto:
    def resolve(type : Nil) : Nil
    end

    private def structure(type : Types::ValueType) : Type
      case type
      when Types::PrimitiveType then type.kind
      when Types::ListType      then ListType.new(resolve(type.element), type.length)
      when Types::OptionType    then OptionType.new(resolve(type.type))
      when Types::ResultType    then ResultType.new(resolve(type.ok), resolve(type.error))
      when Types::TupleType     then TupleType.new(type.types.map { |item| resolve(item).as(Type) })
      when Types::StreamType    then StreamType.new(resolve(type.element))
      when Types::FutureType    then FutureType.new(resolve(type.element))
      when Types::OwnType       then OwnType.new(resource(type.resource))
      when Types::BorrowType    then BorrowType.new(resource(type.resource))
      when Types::MapType
        key = resolve(type.key)
        key = key.original.definition if key.is_a?(TypeDef)
        MapType.new(key.as?(Primitive) || fail("map keys must be primitive"), resolve(type.value))
      else fail("the type #{type} has no name")
      end
    end

    private def resource(type : Types::ResourceType) : TypeDef
      find(type) || fail("resource `#{type.name}` has no name")
    end

    def function(name : String, type : Types::FuncType, owner : Interface | World, metadata : Metadata) : Function
      plain = Names.parse(name).as?(Names::PlainName) || fail("function `#{name}` has the name of an interface")
      resource = plain.resource.try do |resource|
        types = owner.is_a?(Interface) ? owner.types : owner.imports
        types[resource]?.as?(TypeDef) || fail("function `#{name}` is not next to its resource")
      end
      kind = case plain.kind
             in .function?    then Function::Kind::Freestanding
             in .constructor? then Function::Kind::Constructor
             in .method?      then Function::Kind::Method
             in .static?      then Function::Kind::Static
             end
      accessor = case plain.accessor
                 in .none? then Accessor::None
                 in .get?  then Accessor::Get
                 in .set?  then Accessor::Set
                 end
      params = type.params.map { |param| Param.new(param.name, resolve(param.type)) }
      Function.new(plain.label, metadata, params, resolve(type.result), async: type.async?, kind: kind, accessor: accessor, resource: resource)
    end
  end
end
