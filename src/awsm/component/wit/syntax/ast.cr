module Awsm::Component::WIT
  # A package name such as `wasi:http@0.2.0`.
  record PackageName, namespace : String, name : String, version : String? = nil do
    # Parses a package name; nil when it is malformed.
    def self.parse(text : String) : PackageName?
      path, at, version = text.partition('@')
      namespace, colon, name = path.partition(':')
      return nil unless !colon.empty? && Names.label?(namespace) && Names.label?(name)
      return nil unless at.empty? || Semver.valid?(version)
      new(namespace, name, at.empty? ? nil : version)
    end

    # The name of an interface or world of this package.
    def member(name : String) : String
      "#{namespace}:#{self.name}/#{name}#{version.try { |version| "@#{version}" }}"
    end

    def to_s(io : IO) : Nil
      io << namespace << ':' << name
      version.try { |version| io << '@' << version }
    end
  end

  # What can be said about any definition: its documentation, feature gates and
  # external id.
  record Metadata, docs : String? = nil, since : String? = nil, unstable : String? = nil, deprecated : String? = nil, external_id : String? = nil do
    # Whether there is a feature gate.
    def gated? : Bool
      !(since.nil? && unstable.nil?)
    end
  end

  # Whether a function gets or sets a property.
  enum Accessor
    None
    Get
    Set
  end

  # The definitions of a WIT file as written.
  module AST
    record Identifier, name : String, position : Position do
      def to_s(io : IO) : Nil
        io << name
      end
    end

    # Refers to an interface or world: `name` or `namespace:package/name@1.0.0`.
    record Path, package : PackageName?, name : Identifier

    # A builtin type without parameters.
    enum Primitive
      Bool
      S8
      U8
      S16
      U16
      S32
      U32
      S64
      U64
      F32
      F64
      Char
      String
      ErrorContext

      def to_wit : ::String
        error_context? ? "error-context" : to_s.downcase
      end

      # Whether a map can have keys of this type.
      def key? : ::Bool
        !(f32? || f64? || error_context?)
      end
    end

    alias Type = Primitive | Identifier | ListType | MapType | OptionType | ResultType | TupleType | StreamType | FutureType | HandleType

    class ListType
      getter element : Type
      getter length : UInt32?

      def initialize(@element : Type, @length : UInt32?)
      end
    end

    class MapType
      getter key : Primitive
      getter value : Type

      def initialize(@key : Primitive, @value : Type)
      end
    end

    class OptionType
      getter payload : Type

      def initialize(@payload : Type)
      end
    end

    class ResultType
      getter ok : Type?
      getter error : Type?

      def initialize(@ok : Type?, @error : Type?)
      end
    end

    class TupleType
      getter types : Array(Type)

      def initialize(@types : Array(Type))
      end
    end

    class StreamType
      getter element : Type?

      def initialize(@element : Type?)
      end
    end

    class FutureType
      getter element : Type?

      def initialize(@element : Type?)
      end
    end

    # `own<resource>` or `borrow<resource>`.
    class HandleType
      getter resource : Identifier
      getter? borrow : Bool

      def initialize(@resource : Identifier, @borrow : Bool)
      end
    end

    # A record field or variant case.
    record Field, name : Identifier, type : Type, docs : String?
    record Case, name : Identifier, type : Type?, docs : String?
    record Label, name : Identifier, docs : String?

    record RecordDef, fields : Array(Field)
    record VariantDef, cases : Array(Case)
    record EnumDef, cases : Array(Label)
    record FlagsDef, flags : Array(Label)
    record ResourceDef, methods : Array(Function)
    record AliasDef, type : Type

    alias Definition = RecordDef | VariantDef | EnumDef | FlagsDef | ResourceDef | AliasDef

    record TypeDefinition, metadata : Metadata, name : Identifier, definition : Definition

    record Param, name : Identifier, type : Type

    # A function, method, static function or constructor. A constructor has the
    # name of its resource.
    record Function, metadata : Metadata, name : Identifier, params : Array(Param), result : Type?, async : Bool = false,
      accessor : Accessor = :none, static : Bool = false, constructor : Bool = false

    record UseName, name : Identifier, alias : Identifier? do
      # The name that is introduced.
      def local : Identifier
        self.alias || name
      end
    end

    # `use path.{a, b as c}` within an interface or world.
    record Use, metadata : Metadata, path : Path, names : Array(UseName)

    # `use path as name` at the top of a file.
    record FileUse, metadata : Metadata, path : Path, alias : Identifier? do
      def local : Identifier
        self.alias || path.name
      end
    end

    alias InterfaceItem = Use | TypeDefinition | Function

    record Interface, metadata : Metadata, name : Identifier, items : Array(InterfaceItem)

    # An import or export of a world. A function has its own name; otherwise the
    # name is nil when the interface's is used.
    record Extern, metadata : Metadata, export : Bool, name : Identifier?, item : Function | Interface | Path

    # `include path with { a as b }`.
    record Include, metadata : Metadata, path : Path, names : Array({Identifier, Identifier})

    alias WorldItem = Use | TypeDefinition | Include | Extern

    record World, metadata : Metadata, name : Identifier, items : Array(WorldItem)

    record PackageDeclaration, metadata : Metadata, name : PackageName, position : Position

    alias PackageItem = FileUse | Interface | World

    # `package name { ... }`.
    record NestedPackage, declaration : PackageDeclaration, items : Array(PackageItem)

    # A whole file.
    record File, package : PackageDeclaration?, items : Array(PackageItem | NestedPackage)
  end
end
