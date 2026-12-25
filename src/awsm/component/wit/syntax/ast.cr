module Awsm::Component::WIT
  # A package name such as `wasi:http@0.2.0`.
  #
  # The parts of nested namespaces are separated by `:` and those of nested
  # packages by `/`, so that `a:b:c/d` is the package `c/d` in the namespace
  # `a:b`. Components cannot refer to such packages yet.
  record PackageName, namespace : String, name : String, version : String? = nil do
    # Parses a package name; nil when it is malformed.
    def self.parse(text : String) : PackageName?
      path, at, version = text.partition('@')
      namespace, colon, name = path.rpartition(':')
      return nil unless !colon.empty? && (namespace.split(':') + name.split('/')).all? { |part| Names.label?(part) }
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
    # A name and where it is written.
    record Identifier, name : String, position : Position do
      def to_s(io : IO) : Nil
        io << name
      end
    end

    # Refers to an interface or world: `name` or `namespace:package/name@1.0.0`.
    record Path, package : PackageName?, name : Identifier

    # A builtin type without parameters.
    alias Primitive = ::Awsm::Component::AST::Primitive

    # Any type where one is used. An identifier refers to a named type.
    alias Type = Primitive | Identifier | ListType | MapType | OptionType | ResultType | TupleType | StreamType | FutureType | HandleType

    # `list<element>` or `list<element, length>`.
    class ListType
      getter element : Type
      getter length : UInt32?

      def initialize(@element : Type, @length : UInt32?)
      end
    end

    # `map<key, value>`.
    class MapType
      getter key : Primitive
      getter value : Type

      def initialize(@key : Primitive, @value : Type)
      end
    end

    # `option<payload>`.
    class OptionType
      getter payload : Type

      def initialize(@payload : Type)
      end
    end

    # `result`, `result<ok>`, `result<_, error>` or `result<ok, error>`.
    class ResultType
      getter ok : Type?
      getter error : Type?

      def initialize(@ok : Type?, @error : Type?)
      end
    end

    # `tuple<type, type>`.
    class TupleType
      getter types : Array(Type)

      def initialize(@types : Array(Type))
      end
    end

    # `stream` or `stream<element>`.
    class StreamType
      getter element : Type?

      def initialize(@element : Type?)
      end
    end

    # `future` or `future<element>`.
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

    # A field of a record, or a case of a union.
    record Field, name : Identifier, type : Type, docs : String?

    # A case of a variant.
    record Case, name : Identifier, type : Type?, docs : String?

    # A case of an enum, or one of several flags.
    record Label, name : Identifier, docs : String?

    # `record name { field: type }`, without the name.
    record RecordDef, fields : Array(Field)

    # `variant name { case(type) }`, without the name.
    record VariantDef, cases : Array(Case)

    # `union name { case(type) }`, without the name.
    record UnionDef, cases : Array(Field)

    # `enum name { case }`, without the name.
    record EnumDef, cases : Array(Label)

    # `flags name { flag }`, without the name.
    record FlagsDef, flags : Array(Label)

    # `resource name { ... }`, without the name.
    record ResourceDef, methods : Array(Function)

    # What `type name = type` makes a name for.
    record AliasDef, type : Type

    # What can be given a name.
    alias Definition = RecordDef | VariantDef | UnionDef | EnumDef | FlagsDef | ResourceDef | AliasDef

    # The definition of a named type.
    record TypeDefinition, metadata : Metadata, name : Identifier, definition : Definition

    # A parameter of a function.
    record Param, name : Identifier, type : Type

    # A function, method, static function or constructor. A constructor has the
    # name of its resource.
    record Function, metadata : Metadata, name : Identifier, params : Array(Param), result : Type?, async : Bool = false,
      accessor : Accessor = :none, static : Bool = false, constructor : Bool = false

    # One name of a `use`, with the one that it gets instead, if any.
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
      # The name that is introduced.
      def local : Identifier
        self.alias || path.name
      end
    end

    # What an interface consists of.
    alias InterfaceItem = Use | TypeDefinition | Function

    # An interface. One that is written within a world has the name of the import or
    # export.
    record Interface, metadata : Metadata, name : Identifier, items : Array(InterfaceItem)

    # An import or export of a world. A function has its own name; otherwise the
    # name is nil when the interface's is used.
    record Extern, metadata : Metadata, export : Bool, name : Identifier?, item : Function | Interface | Path

    # `include path with { a as b }`.
    record Include, metadata : Metadata, path : Path, names : Array({Identifier, Identifier})

    # What a world consists of.
    alias WorldItem = Use | TypeDefinition | Include | Extern

    # A world.
    record World, metadata : Metadata, name : Identifier, items : Array(WorldItem)

    # `package name;`, or the start of a nested package.
    record PackageDeclaration, metadata : Metadata, name : PackageName, position : Position

    # What a package consists of.
    alias PackageItem = FileUse | Interface | World

    # `package name { ... }`.
    record NestedPackage, declaration : PackageDeclaration, items : Array(PackageItem)

    # A whole file.
    record File, package : PackageDeclaration?, items : Array(PackageItem | NestedPackage)
  end
end
