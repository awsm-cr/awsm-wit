module Awsm::Component::WIT
  # Checks that a value tells which case of a union it belongs to.
  #
  # :nodoc:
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
      cases.each_with_index do |item, i|
        case structure(item.type)
        when UnionType, OptionType, ResultType
          raise ResolutionError.new("union case `#{item.name}` cannot be a union, option or result")
        end
        cases.each(within: i + 1..) do |other|
          next if distinguishable?(structure(item.type), structure(other.type))
          raise ResolutionError.new("union cases `#{item.name}` and `#{other.name}` are not distinguishable")
        end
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
