# WebAssembly Interface Types (WIT) AST definitions.
module Awsm::Component::WIT
  # Abstract Syntax Tree structures for WIT (WebAssembly Interface Types).
  #
  # This module defines data structures that represent parsed WIT documents.
  # WIT is a textual format for defining component interfaces, similar to
  # how TypeScript or Protocol Buffers define type schemas.
  #
  # ## WIT Structure
  #
  # A WIT document consists of:
  # - **Package declaration**: `package namespace:name@version;`
  # - **Top-level items**: Interfaces, worlds, and use statements
  #
  # ### Interfaces
  #
  # Interfaces define collections of types and functions:
  #
  # ```wit
  # interface http {
  #   record request {
  #     method: string,
  #     uri: string,
  #   }
  #   send: func(req: request) -> string;
  # }
  # ```
  #
  # ### Worlds
  #
  # Worlds define the complete imports and exports of a component:
  #
  # ```wit
  # world app {
  #   import logger: interface { ... }
  #   export run: func() -> string;
  # }
  # ```
  #
  # ## Type System
  #
  # WIT supports rich types:
  # - **Primitives**: `bool`, `u8`-`u64`, `s8`-`s64`, `f32`, `f64`, `char`, `string`
  # - **Compound**: `record`, `variant`, `enum`, `flags`
  # - **Parameterized**: `list<T>`, `option<T>`, `result<T, E>`, `tuple<T...>`
  # - **Resources**: Opaque handles to external state
  #
  # ## Crystal Example
  #
  # ```
  # doc = Awsm::Component::WIT::AST::Document.new(
  #   package: Awsm::Component::WIT::AST::Package.new("example", "demo", "0.1.0"),
  #   items: [Awsm::Component::WIT::AST::Interface.new("greeter")] of Awsm::Component::WIT::AST::TopLevelItem
  # )
  # ```
  module AST
    # Top-level WIT document.
    #
    # A document contains an optional package declaration and a list of
    # top-level items (interfaces, worlds, use statements).
    #
    # ## Example
    #
    # ```
    # doc = Awsm::Component::WIT::AST::Document.new
    # doc.package = Awsm::Component::WIT::AST::Package.new("wasi", "http", "0.2.0")
    # doc.items << Awsm::Component::WIT::AST::Interface.new("request-handler")
    # ```
    class Document
      property package : Package?
      property items : Array(TopLevelItem)

      # Creates a new WIT `Document`.
      #
      # - `package`: Optional `Package` declaration for the document.
      # - `items`: Top-level items (interfaces, worlds, and use statements).
      def initialize(@package = nil, @items = [] of TopLevelItem)
      end
    end

    # Package declaration (`package namespace:name@version;`).
    #
    # Identifies the namespace, package name, and optional semantic version of
    # a WIT document.
    #
    # ```
    # pkg = Awsm::Component::WIT::AST::Package.new("wasi", "http", "0.2.0")
    # pkg.namespace # => "wasi"
    # ```
    class Package
      property namespace : String
      property name : String
      property version : String?

      # Creates a new `Package` declaration.
      #
      # - `namespace`: Package namespace identifier (e.g. `"wasi"`).
      # - `name`: Package name identifier (e.g. `"http"`).
      # - `version`: Optional version string (e.g. `"0.2.0"`).
      def initialize(@namespace : String, @name : String, @version : String? = nil)
      end
    end

    # Top-level items (interface, world, use)
    alias TopLevelItem = Interface | World | UseStatement

    # Use statement (`use namespace:name/interface.{type1, type2};`).
    #
    # Imports types or items from another interface or package into the
    # current scope.
    #
    # ```
    # stmt = Awsm::Component::WIT::AST::UseStatement.new("wasi:io/streams", ["input-stream"])
    # stmt.path # => "wasi:io/streams"
    # ```
    class UseStatement
      property path : String
      property items : Array(String)

      # Creates a new `UseStatement`.
      #
      # - `path`: Target interface or package path.
      # - `items`: Specific item names imported from `path`.
      def initialize(@path : String, @items : Array(String) = [] of String)
      end
    end

    # Interface definition grouping related types and functions.
    #
    # Interfaces are the primary way to organize functionality in WIT.
    # They can contain type definitions, functions, and use statements.
    #
    # ## WIT Example
    #
    # ```wit
    # interface calculator {
    #   add: func(a: s32, b: s32) -> s32;
    #   subtract: func(a: s32, b: s32) -> s32;
    # }
    # ```
    #
    # ## Crystal Example
    #
    # ```
    # iface = Awsm::Component::WIT::AST::Interface.new("calculator", doc: "Basic arithmetic")
    # iface.name # => "calculator"
    # ```
    class Interface
      property name : String
      property items : Array(InterfaceItem)
      property doc : String?

      # Creates a new `Interface` definition.
      #
      # - `name`: Kebab-case interface name.
      # - `items`: List of `InterfaceItem` members (types, functions, use statements).
      # - `doc`: Optional documentation comment associated with the interface.
      def initialize(@name : String, @items : Array(InterfaceItem) = [] of InterfaceItem, @doc : String? = nil)
      end
    end

    # World definition specifying complete component interface.
    #
    # A world defines what a component imports and exports. It represents
    # the boundary of a component, declaring all external dependencies and
    # provided functionality.
    #
    # ## WIT Example
    #
    # ```wit
    # world web-server {
    #   import wasi:http/types;
    #   export handle-request: func(req: request) -> response;
    # }
    # ```
    #
    # ## Crystal Example
    #
    # ```
    # world = Awsm::Component::WIT::AST::World.new("web-server", doc: "HTTP server component")
    # world.name # => "web-server"
    # ```
    class World
      property name : String
      property items : Array(WorldItem)
      property doc : String?

      # Creates a new `World` definition.
      #
      # - `name`: Kebab-case world name.
      # - `items`: List of `WorldItem` declarations (imports, exports, types, use statements).
      # - `doc`: Optional documentation comment associated with the world.
      def initialize(@name : String, @items : Array(WorldItem) = [] of WorldItem, @doc : String? = nil)
      end
    end

    # Items that can appear in an interface
    alias InterfaceItem = TypeDef | Function | UseStatement

    # Items that can appear in a world
    alias WorldItem = Import | Export | TypeDef | UseStatement

    # Import declaration inside a `World`.
    #
    # Represents an external interface reference or inline function required by
    # the component.
    #
    # ```
    # imp = Awsm::Component::WIT::AST::Import.new(
    #   "logger",
    #   Awsm::Component::WIT::AST::InterfaceRef.new("logger")
    # )
    # ```
    class Import
      property name : String
      property type : WorldItemType

      # Creates a new world `Import`.
      #
      # - `name`: Import name.
      # - `type`: Imported `InterfaceRef` or inline `Function`.
      def initialize(@name : String, @type : WorldItemType)
      end
    end

    # Export declaration inside a `World`.
    #
    # Represents an interface reference or inline function provided by the
    # component.
    #
    # ```
    # exp = Awsm::Component::WIT::AST::Export.new(
    #   "run",
    #   Awsm::Component::WIT::AST::Function.new("run")
    # )
    # ```
    class Export
      property name : String
      property type : WorldItemType

      # Creates a new world `Export`.
      #
      # - `name`: Export name.
      # - `type`: Exported `InterfaceRef` or inline `Function`.
      def initialize(@name : String, @type : WorldItemType)
      end
    end

    # Type of world item (interface reference or inline function)
    alias WorldItemType = InterfaceRef | Function

    # Reference to a named WIT interface used in world imports and exports.
    #
    # ```
    # ref = Awsm::Component::WIT::AST::InterfaceRef.new("logger")
    # ref.name # => "logger"
    # ```
    class InterfaceRef
      property name : String

      # Creates a new `InterfaceRef`.
      #
      # - `name`: Referenced interface name.
      def initialize(@name : String)
      end
    end

    # Named type definition (`type`, `record`, `variant`, `enum`, `flags`, or
    # `resource`) inside an interface or world.
    #
    # ```
    # typedef = Awsm::Component::WIT::AST::TypeDef.new(
    #   "user-id",
    #   Awsm::Component::WIT::AST::PrimitiveType::U64
    # )
    # ```
    class TypeDef
      property name : String
      property type : Type
      property doc : String?

      # Creates a new `TypeDef`.
      #
      # - `name`: Kebab-case name of the defined type.
      # - `type`: Underlying WIT `Type` (alias target or compound definition).
      # - `doc`: Optional documentation comment.
      def initialize(@name : String, @type : Type, @doc : String? = nil)
      end
    end

    # Types in WIT (including WASI 0.3 async primitives: stream, future, error-context, own, borrow)
    alias Type = PrimitiveType | ListType | OptionType | ResultType | TupleType | StreamType | FutureType | ErrorContextType | OwnType | BorrowType | RecordType | VariantType | EnumType | FlagsType | ResourceType | TypeRef

    # Built-in scalar and string primitive types in WIT.
    #
    # Covers booleans, unsigned/signed integers (`u8`–`u64`, `s8`–`s64`),
    # floating-point numbers (`f32`, `f64`), Unicode scalar values (`char`),
    # and UTF-8 strings (`string`).
    #
    # ```
    # prim = Awsm::Component::WIT::AST::PrimitiveType::String
    # prim.string? # => true
    # ```
    enum PrimitiveType
      Bool
      U8
      U16
      U32
      U64
      S8
      S16
      S32
      S64
      F32
      F64
      Char
      String
    end

    # Reference to a user-defined or imported named type.
    #
    # ```
    # ref = Awsm::Component::WIT::AST::TypeRef.new("person")
    # ref.name # => "person"
    # ```
    class TypeRef
      property name : String

      # Creates a new `TypeRef`.
      #
      # - `name`: Name of the referenced type.
      def initialize(@name : String)
      end
    end

    # Parameterized list type (`list<T>`).
    #
    # Represents a variable-length homogeneous sequence of `element_type`.
    #
    # ```
    # bytes = Awsm::Component::WIT::AST::ListType.new(Awsm::Component::WIT::AST::PrimitiveType::U8)
    # ```
    class ListType
      property element_type : Type

      # Creates a new `ListType`.
      #
      # - `element_type`: The element `Type` contained in the list.
      def initialize(@element_type : Type)
      end
    end

    # Parameterized optional type (`option<T>`).
    #
    # Represents a value that is either present (`some_type`) or absent.
    #
    # ```
    # opt = Awsm::Component::WIT::AST::OptionType.new(Awsm::Component::WIT::AST::PrimitiveType::String)
    # ```
    class OptionType
      property some_type : Type

      # Creates a new `OptionType`.
      #
      # - `some_type`: The inner `Type` when a value is present.
      def initialize(@some_type : Type)
      end
    end

    # Parameterized result type (`result<T, E>`, `result<_, E>`, `result<T>`,
    # or bare `result`).
    #
    # Represents an outcome that either succeeds with `ok_type` or fails with
    # `err_type`. Either side may be `nil` when omitted (`_`).
    #
    # ```
    # res = Awsm::Component::WIT::AST::ResultType.new(
    #   ok_type: Awsm::Component::WIT::AST::PrimitiveType::U32,
    #   err_type: Awsm::Component::WIT::AST::PrimitiveType::String
    # )
    # ```
    class ResultType
      property ok_type : Type?
      property err_type : Type?

      # Creates a new `ResultType`.
      #
      # - `ok_type`: Optional success payload `Type`.
      # - `err_type`: Optional error payload `Type`.
      def initialize(@ok_type : Type? = nil, @err_type : Type? = nil)
      end
    end

    # Parameterized tuple type (`tuple<T1, T2, ...>`).
    #
    # Represents a fixed-length heterogeneous product of ordered element types.
    #
    # ```
    # pair = Awsm::Component::WIT::AST::TupleType.new([
    #   Awsm::Component::WIT::AST::PrimitiveType::U32,
    #   Awsm::Component::WIT::AST::PrimitiveType::String,
    # ] of Awsm::Component::WIT::AST::Type)
    # ```
    class TupleType
      property types : Array(Type)

      # Creates a new `TupleType`.
      #
      # - `types`: Ordered `Array(Type)` of tuple element types.
      def initialize(@types : Array(Type))
      end
    end

    # WASI 0.3 asynchronous stream type (`stream<T>` or bare `stream`).
    #
    # Represents a readable/writable stream of `element_type` items, or an
    # untyped signal stream when `element_type` is `nil`.
    #
    # ```
    # byte_stream = Awsm::Component::WIT::AST::StreamType.new(Awsm::Component::WIT::AST::PrimitiveType::U8)
    # ```
    class StreamType
      property element_type : Type?

      # Creates a new `StreamType`.
      #
      # - `element_type`: Optional element `Type` carried by the stream.
      def initialize(@element_type : Type? = nil)
      end
    end

    # WASI 0.3 asynchronous future type (`future<T>` or bare `future`).
    #
    # Represents a single value of `element_type` that resolves asynchronously,
    # or a unit completion signal when `element_type` is `nil`.
    #
    # ```
    # fut = Awsm::Component::WIT::AST::FutureType.new(Awsm::Component::WIT::AST::PrimitiveType::String)
    # ```
    class FutureType
      property element_type : Type?

      # Creates a new `FutureType`.
      #
      # - `element_type`: Optional resolved value `Type` of the future.
      def initialize(@element_type : Type? = nil)
      end
    end

    # WASI 0.3 error context type (`error-context`).
    #
    # Represents an opaque, structured diagnostic error handle used with WASI
    # 0.3 async operations.
    #
    # ```
    # err_ctx = Awsm::Component::WIT::AST::ErrorContextType.new
    # ```
    class ErrorContextType
    end

    # Owned resource handle type (`own<T>`).
    #
    # Transfers ownership of a resource instance named `resource_name` across a
    # component boundary.
    #
    # ```
    # owned = Awsm::Component::WIT::AST::OwnType.new("file")
    # owned.resource_name # => "file"
    # ```
    class OwnType
      property resource_name : String

      # Creates a new `OwnType`.
      #
      # - `resource_name`: Name of the owned resource type.
      def initialize(@resource_name : String)
      end
    end

    # Borrowed resource handle type (`borrow<T>`).
    #
    # Grants temporary, non-owning access to a resource instance named
    # `resource_name` for the duration of a function call.
    #
    # ```
    # borrowed = Awsm::Component::WIT::AST::BorrowType.new("file")
    # borrowed.resource_name # => "file"
    # ```
    class BorrowType
      property resource_name : String

      # Creates a new `BorrowType`.
      #
      # - `resource_name`: Name of the borrowed resource type.
      def initialize(@resource_name : String)
      end
    end

    # Record (struct-like product) type containing named typed fields.
    #
    # ```
    # rec = Awsm::Component::WIT::AST::RecordType.new([
    #   Awsm::Component::WIT::AST::Field.new("name", Awsm::Component::WIT::AST::PrimitiveType::String),
    # ])
    # ```
    class RecordType
      property fields : Array(Field)

      # Creates a new `RecordType`.
      #
      # - `fields`: Ordered `Array(Field)` definitions belonging to the record.
      def initialize(@fields : Array(Field) = [] of Field)
      end
    end

    # Named field inside a `RecordType`.
    #
    # ```
    # field = Awsm::Component::WIT::AST::Field.new(
    #   "age",
    #   Awsm::Component::WIT::AST::PrimitiveType::U32,
    #   doc: "Age in years"
    # )
    # ```
    class Field
      property name : String
      property type : Type
      property doc : String?

      # Creates a new record `Field`.
      #
      # - `name`: Kebab-case field name.
      # - `type`: Field `Type`.
      # - `doc`: Optional documentation comment.
      def initialize(@name : String, @type : Type, @doc : String? = nil)
      end
    end

    # Tagged union (`variant`) type with one or more named cases, each
    # optionally carrying a payload type.
    #
    # ```
    # variant = Awsm::Component::WIT::AST::VariantType.new([
    #   Awsm::Component::WIT::AST::Case.new("none"),
    #   Awsm::Component::WIT::AST::Case.new("text", Awsm::Component::WIT::AST::PrimitiveType::String),
    # ])
    # ```
    class VariantType
      property cases : Array(Case)

      # Creates a new `VariantType`.
      #
      # - `cases`: Ordered `Array(Case)` entries in the variant.
      def initialize(@cases : Array(Case) = [] of Case)
      end
    end

    # Single case inside a `VariantType`.
    #
    # ```
    # c = Awsm::Component::WIT::AST::Case.new("code", Awsm::Component::WIT::AST::PrimitiveType::U32)
    # ```
    class Case
      property name : String
      property type : Type?
      property doc : String?

      # Creates a new variant `Case`.
      #
      # - `name`: Kebab-case case name.
      # - `type`: Optional payload `Type` associated with this case.
      # - `doc`: Optional documentation comment.
      def initialize(@name : String, @type : Type? = nil, @doc : String? = nil)
      end
    end

    # Enumeration type with a fixed list of unit (payload-free) case names.
    #
    # ```
    # color = Awsm::Component::WIT::AST::EnumType.new(["red", "green", "blue"])
    # ```
    class EnumType
      property cases : Array(String)

      # Creates a new `EnumType`.
      #
      # - `cases`: Ordered `Array(String)` of enum case names.
      def initialize(@cases : Array(String) = [] of String)
      end
    end

    # Bitflags type representing a set of named boolean flags.
    #
    # ```
    # perms = Awsm::Component::WIT::AST::FlagsType.new(["read", "write", "execute"])
    # ```
    class FlagsType
      property flags : Array(String)

      # Creates a new `FlagsType`.
      #
      # - `flags`: Ordered `Array(String)` of flag names.
      def initialize(@flags : Array(String) = [] of String)
      end
    end

    # Resource type representing opaque handles to external state.
    #
    # Resources enable components to work with stateful objects that are
    # managed by the host or another component. Resources support:
    # - Constructors (creating new instances)
    # - Methods (operating on instances)
    # - Static methods (associated functions)
    #
    # ## WIT Example
    #
    # ```wit
    # resource file {
    #   constructor(path: string);
    #   read: func() -> string;
    #   static open: func(path: string) -> file;
    # }
    # ```
    #
    # ## Crystal Example
    #
    # ```
    # res = Awsm::Component::WIT::AST::ResourceType.new([
    #   Awsm::Component::WIT::AST::ResourceMethod.new(
    #     Awsm::Component::WIT::AST::ResourceMethod::Kind::Method,
    #     "read",
    #     results: [Awsm::Component::WIT::AST::PrimitiveType::String] of Awsm::Component::WIT::AST::Type
    #   ),
    # ])
    # ```
    class ResourceType
      property methods : Array(ResourceMethod)

      # Creates a new `ResourceType`.
      #
      # - `methods`: List of `ResourceMethod` declarations belonging to the resource.
      def initialize(@methods : Array(ResourceMethod) = [] of ResourceMethod)
      end
    end

    # Method declared on a `ResourceType` (constructor, instance method, or
    # static method), optionally marked `async` for WASI 0.3.
    #
    # ```
    # method = Awsm::Component::WIT::AST::ResourceMethod.new(
    #   Awsm::Component::WIT::AST::ResourceMethod::Kind::Constructor,
    #   "constructor",
    #   params: [Awsm::Component::WIT::AST::Param.new("path", Awsm::Component::WIT::AST::PrimitiveType::String)]
    # )
    # ```
    class ResourceMethod
      # Distinguishes whether a `ResourceMethod` is a constructor, an instance
      # method, or a static method.
      #
      # ```
      # kind = Awsm::Component::WIT::AST::ResourceMethod::Kind::Static
      # kind.static? # => true
      # ```
      enum Kind
        Constructor
        Method
        Static
      end

      property kind : Kind
      property name : String
      property params : Array(Param)
      property results : Array(Type)
      property doc : String?
      property? is_async : Bool

      # Creates a new `ResourceMethod`.
      #
      # - `kind`: Whether this is a `Kind::Constructor`, `Kind::Method`, or `Kind::Static`.
      # - `name`: Method name (or `"constructor"` for constructors).
      # - `params`: Ordered `Array(Param)` parameter list.
      # - `results`: Ordered `Array(Type)` return types.
      # - `doc`: Optional documentation comment.
      # - `is_async`: Whether the method uses WASI 0.3 `async func` syntax.
      def initialize(@kind : Kind, @name : String, @params : Array(Param) = [] of Param, @results : Array(Type) = [] of Type, @doc : String? = nil, @is_async : Bool = false)
      end
    end

    # Function definition with typed parameters and results.
    #
    # Functions in WIT have named parameters and can return zero, one, or
    # multiple results. Supports WASI 0.3 `async func(...) -> ...`.
    #
    # ```
    # fn = Awsm::Component::WIT::AST::Function.new(
    #   "greet",
    #   params: [Awsm::Component::WIT::AST::Param.new("name", Awsm::Component::WIT::AST::PrimitiveType::String)],
    #   results: [Awsm::Component::WIT::AST::PrimitiveType::String] of Awsm::Component::WIT::AST::Type
    # )
    # ```
    class Function
      property name : String
      property params : Array(Param)
      property results : Array(Type)
      property doc : String?
      property? is_async : Bool

      # Creates a new `Function` definition.
      #
      # - `name`: Kebab-case function name.
      # - `params`: Ordered `Array(Param)` parameter list.
      # - `results`: Ordered `Array(Type)` return types.
      # - `doc`: Optional documentation comment.
      # - `is_async`: Whether the function uses WASI 0.3 `async func` syntax.
      def initialize(@name : String, @params : Array(Param) = [] of Param, @results : Array(Type) = [] of Type, @doc : String? = nil, @is_async : Bool = false)
      end
    end

    # Named, typed parameter in a `Function` or `ResourceMethod` signature.
    #
    # ```
    # param = Awsm::Component::WIT::AST::Param.new("count", Awsm::Component::WIT::AST::PrimitiveType::U32)
    # param.name # => "count"
    # ```
    class Param
      property name : String
      property type : Type

      # Creates a new function `Param`.
      #
      # - `name`: Kebab-case parameter name.
      # - `type`: Parameter `Type`.
      def initialize(@name : String, @type : Type)
      end
    end
  end
end
