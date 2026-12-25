module Awsm::Component::WIT
  # A builtin type without parameters, such as `u32`.
  alias Primitive = AST::Primitive

  # Declared here for the aliases below; see the definition.
  class TypeDef
  end

  # A type in a resolved package: a primitive, a named type or a structure of
  # other types. Structures compare by content, named types by identity.
  alias Type = Primitive | TypeDef | ListType | MapType | OptionType | ResultType | TupleType | StreamType | FutureType | OwnType | BorrowType

  # A list; `length` is given for those of a fixed length.
  class ListType
    getter element : Type
    getter length : UInt32?

    def initialize(@element : Type, @length : UInt32? = nil)
    end

    def_equals_and_hash @element, @length
  end

  # A map. Only some primitives can be keys.
  class MapType
    getter key : Primitive
    getter value : Type

    def initialize(@key : Primitive, @value : Type)
    end

    def_equals_and_hash @key, @value
  end

  # An option.
  class OptionType
    getter payload : Type

    def initialize(@payload : Type)
    end

    def_equals_and_hash @payload
  end

  # A result, of which each case may lack a payload.
  class ResultType
    getter ok : Type?
    getter error : Type?

    def initialize(@ok : Type?, @error : Type?)
    end

    def_equals_and_hash @ok, @error
  end

  # A tuple.
  class TupleType
    getter types : Array(Type)

    def initialize(@types : Array(Type))
    end

    def_equals_and_hash @types
  end

  # A stream; one without element type only tells how many there were.
  class StreamType
    getter element : Type?

    def initialize(@element : Type?)
    end

    def_equals_and_hash @element
  end

  # A future; one without element type only tells that it is complete.
  class FutureType
    getter element : Type?

    def initialize(@element : Type?)
    end

    def_equals_and_hash @element
  end

  # An owned handle. The resource is given by the name that was used for it,
  # which may be an alias.
  class OwnType
    getter resource : TypeDef

    def initialize(@resource : TypeDef)
    end

    def_equals_and_hash @resource
  end

  # A borrowed handle.
  class BorrowType
    getter resource : TypeDef

    def initialize(@resource : TypeDef)
    end

    def_equals_and_hash @resource
  end

  # A field of a record, or a case of a union.
  record Field, name : String, type : Type, docs : String? = nil

  # A case of a variant, with the type of its payload if it has one.
  record Case, name : String, type : Type? = nil, docs : String? = nil

  # A case of an enum, or one of several flags.
  record Label, name : String, docs : String? = nil

  # The definition of a record.
  record RecordType, fields : Array(Field)

  # The definition of a variant.
  record VariantType, cases : Array(Case)

  # A variant whose cases can be told apart by the type of their payload.
  record UnionType, cases : Array(Field)

  # The definition of an enum.
  record EnumType, cases : Array(Label)

  # The definition of flags, any number of which can be set.
  record FlagsType, flags : Array(Label)

  # The definition of a resource. Its functions are those of the interface or
  # world.
  record ResourceType

  # What a name stands for. A `Type` makes it an alias.
  alias Definition = Type | RecordType | VariantType | UnionType | EnumType | FlagsType | ResourceType

  # :nodoc:
  # Walks over and rebuilds types.
  module TypeWalk
    extend self

    # Yields the types that a definition directly consists of.
    def each_part(definition : Definition, & : Type ->) : Nil
      case definition
      in Primitive, EnumType, FlagsType, ResourceType then nil
      in TypeDef                                      then yield definition
      in ListType                                     then yield definition.element
      in MapType                                      then yield definition.value
      in OptionType                                   then yield definition.payload
      in TupleType                                    then definition.types.each { |type| yield type }
      in StreamType, FutureType                       then definition.element.try { |type| yield type }
      in OwnType, BorrowType                          then yield definition.resource
      in ResultType
        definition.ok.try { |type| yield type }
        definition.error.try { |type| yield type }
      in RecordType  then definition.fields.each { |field| yield field.type }
      in UnionType   then definition.cases.each { |item| yield item.type }
      in VariantType then definition.cases.each { |item| item.type.try { |type| yield type } }
      end
    end

    # Replaces named types.
    def replace(type : Type, names : Hash(TypeDef, TypeDef)) : Type
      case type
      in Primitive  then type
      in TypeDef    then names[type]? || type
      in ListType   then ListType.new(replace(type.element, names), type.length)
      in MapType    then MapType.new(type.key, replace(type.value, names))
      in OptionType then OptionType.new(replace(type.payload, names))
      in ResultType then ResultType.new(replace(type.ok, names), replace(type.error, names))
      in TupleType  then TupleType.new(type.types.map { |item| replace(item, names).as(Type) })
      in StreamType then StreamType.new(replace(type.element, names))
      in FutureType then FutureType.new(replace(type.element, names))
      in OwnType    then OwnType.new(names[type.resource]? || type.resource)
      in BorrowType then BorrowType.new(names[type.resource]? || type.resource)
      end
    end

    # :ditto:
    def replace(type : Nil, names : Hash(TypeDef, TypeDef)) : Nil
    end

    # :ditto:
    def replace_in(definition : Definition, names : Hash(TypeDef, TypeDef)) : Definition
      case definition
      in Type                              then replace(definition, names)
      in EnumType, FlagsType, ResourceType then definition
      in RecordType
        RecordType.new(definition.fields.map { |field| field.copy_with(type: replace(field.type, names)) })
      in UnionType
        UnionType.new(definition.cases.map { |item| item.copy_with(type: replace(item.type, names)) })
      in VariantType
        VariantType.new(definition.cases.map { |item| item.copy_with(type: replace(item.type, names)) })
      end
    end
  end
end
