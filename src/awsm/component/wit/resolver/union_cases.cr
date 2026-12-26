module Awsm::Component::WIT
  # :nodoc:
  # Checks that a value tells which case of a union it belongs to.
  module UnionCases
    # What dynamically typed languages can represent a value by. Handles have a
    # kind of their own, for each resource.
    @[Flags]
    private enum Kinds
      Numeric
      String
      Object
      List
    end

    # Raises `ResolutionError` for cases that are not distinguishable.
    def self.check(cases : Array(Field)) : Nil
      seen = Kinds::None
      resources = Set(TypeDef).new.compare_by_identity
      cases.each_with_index do |item, i|
        case definition = structure(item.type)
        when UnionType, OptionType, ResultType
          raise ResolutionError.new("union case `#{item.name}` cannot be a union, option or result")
        when OwnType, BorrowType
          next if resources.add?(definition.resource.original)
        else
          kinds = kinds(definition)
          next seen |= kinds if (seen & kinds).none?
        end
        other = cases.first(i).find! { |earlier| !distinguishable?(structure(earlier.type), definition) }
        raise ResolutionError.new("union cases `#{other.name}` and `#{item.name}` are not distinguishable")
      end
    end

    private def self.structure(type : Type) : Definition
      return type unless type.is_a?(TypeDef)
      type.original.definition
    end

    private def self.distinguishable?(left : Definition, right : Definition) : Bool
      if left.is_a?(OwnType | BorrowType) && right.is_a?(OwnType | BorrowType)
        return !left.resource.original.same?(right.resource.original)
      end
      (kinds(left) & kinds(right)).none?
    end

    private def self.kinds(definition : Definition) : Kinds
      case definition
      when Primitive
        case definition
        when .string?        then Kinds::String
        when .char?          then Kinds::Numeric | Kinds::String
        when .error_context? then Kinds::Object
        else                      Kinds::Numeric
        end
      when EnumType            then Kinds::Numeric | Kinds::String
      when FlagsType           then Kinds::Numeric | Kinds::Object
      when ListType, TupleType then Kinds::List
      when OwnType, BorrowType then Kinds::None
      else                          Kinds::Object
      end
    end
  end
end
