module Awsm::Component::WIT
  # :nodoc:
  # The declarations of a component or instance type that is being written, and
  # the indices of the types among them.
  class TypeSpace
    private alias Syntax = Component::AST

    private record Signature, params : Array(Param), result : Type?, async : Bool

    getter declarations = [] of Syntax::Declaration
    @types = 0_u32
    @named = {} of TypeDef => UInt32
    @structures = {} of Type => UInt32
    @functions = {} of Signature => UInt32

    # The block gives the index of a named type of another interface, after
    # declaring an alias for it.
    def initialize(@owner : Interface | World, &@foreign : TypeDef, TypeSpace -> UInt32)
    end

    # Declares something that adds a type, and returns the index of that.
    def type(declaration : Syntax::Declaration) : UInt32
      @declarations << declaration
      @types += 1
      @types - 1
    end

    # :ditto:
    def type(definition : Syntax::TypeDefinition) : UInt32
      type(Syntax::TypeDef.new(definition))
    end

    # The index of a named type, which is declared unless it was already.
    def named(type : TypeDef) : UInt32
      @named[type]? || (@named[type] = own?(type) ? declare(type) : @foreign.call(type, self))
    end

    protected def own?(type : TypeDef) : Bool
      owner = type.owner
      owner.is_a?(World) || owner == @owner
    end

    private def declare(type : TypeDef) : UInt32
      bound = case definition = type.definition
              when ResourceType then nil
              else
                reference = define(definition)
                reference.is_a?(UInt32) ? reference : type(reference)
              end
      introduce(type, bound)
    end

    # Gives a type its name, and returns the index of the result. `bound` is the
    # index of its definition; a resource has none.
    protected def introduce(type : TypeDef, bound : UInt32?) : UInt32
      name = Syntax::ExternName.new(type.name, external_id: type.metadata.external_id)
      extern = Syntax::TypeExtern.new(Syntax::TypeBound.new(bound))
      # A world does not export types.
      type(@owner.is_a?(World) ? Syntax::ImportDecl.new(name, extern) : Syntax::ExportDecl.new(name, extern))
    end

    # What a name stands for. Structures are declared anew, since one that had no
    # name before would keep having none where it is used.
    protected def define(definition : Definition) : Syntax::ValType
      case definition
      in Primitive    then definition
      in TypeDef      then named(definition)
      in Type         then type(structure(definition))
      in ResourceType then raise ResolutionError.new("resources have no structure")
      in RecordType   then type(Syntax::RecordDef.new(fields(definition.fields)))
      in UnionType    then type(Syntax::UnionDef.new(fields(definition.cases)))
      in EnumType     then type(Syntax::EnumDef.new(definition.cases.map(&.name)))
      in FlagsType    then type(Syntax::FlagsDef.new(definition.flags.map(&.name)))
      in VariantType
        type(Syntax::VariantDef.new(definition.cases.map { |item| Syntax::Case.new(item.name, reference(item.type)) }))
      end
    end

    private def fields(fields : Array(Field)) : Array(Syntax::Field)
      fields.map { |field| Syntax::Field.new(field.name, reference(field.type)) }
    end

    # Refers to a type, after declaring what it needs.
    def reference(type : Type) : Syntax::ValType
      case type
      when Primitive then type
      when TypeDef   then named(type)
      else                @structures[type]? || (@structures[type] = type(structure(type)))
      end
    end

    # :ditto:
    def reference(type : Nil) : Nil
    end

    private def structure(type : Type) : Syntax::DefinedValType
      case type
      in Primitive  then type
      in TypeDef    then raise ResolutionError.new("named types are not structures")
      in ListType   then Syntax::ListDef.new(reference(type.element), type.length)
      in MapType    then Syntax::MapDef.new(type.key, reference(type.value))
      in OptionType then Syntax::OptionDef.new(reference(type.payload))
      in ResultType then Syntax::ResultDef.new(reference(type.ok), reference(type.error))
      in TupleType  then Syntax::TupleDef.new(type.types.map { |item| reference(item).as(Syntax::ValType) })
      in StreamType then Syntax::StreamDef.new(reference(type.element))
      in FutureType then Syntax::FutureDef.new(reference(type.element))
      in OwnType    then Syntax::OwnDef.new(named(type.resource))
      in BorrowType then Syntax::BorrowDef.new(named(type.resource))
      end
    end

    # The index of the type of a function.
    def function(function : Function) : UInt32
      signature = Signature.new(function.params, function.result, function.async?)
      @functions[signature] ||= begin
        params = function.params.map { |param| Syntax::Field.new(param.name, reference(param.type)) }
        type(Syntax::FuncTypeDef.new(params, reference(function.result), function.async?))
      end
    end
  end
end
