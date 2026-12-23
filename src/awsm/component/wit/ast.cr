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
  module AST
    # Top-level WIT document.
    #
    # A document contains an optional package declaration and a list of
    # top-level items (interfaces, worlds, use statements).
    #
    # ## Example
    #
    # ```
    # doc = Document.new
    # doc.package = Package.new("wasi", "http", "0.2.0")
    # doc.items << Interface.new("request-handler", [...])
    # ```
    class Document
      property package : Package?
      property items : Array(TopLevelItem)

      def initialize(@package = nil, @items = [] of TopLevelItem)
      end
    end

    # Package declaration: package namespace:name@version
    class Package
      property namespace : String
      property name : String
      property version : String?

      def initialize(@namespace : String, @name : String, @version : String? = nil)
      end
    end

    # Top-level items (interface, world, use)
    alias TopLevelItem = Interface | World | UseStatement

    # Use statement: use namespace:name/interface.{type1, type2}
    class UseStatement
      property path : String
      property items : Array(String)

      def initialize(@path : String, @items : Array(String) = [] of String)
      end
    end

    # Interface definition grouping related types and functions.
    #
    # Interfaces are the primary way to organize functionality in WIT.
    # They can contain type definitions, functions, and use statements.
    #
    # ## Example
    #
    # ```wit
    # interface calculator {
    #   add: func(a: s32, b: s32) -> s32;
    #   subtract: func(a: s32, b: s32) -> s32;
    # }
    # ```
    class Interface
      property name : String
      property items : Array(InterfaceItem)
      property doc : String?

      def initialize(@name : String, @items : Array(InterfaceItem) = [] of InterfaceItem, @doc : String? = nil)
      end
    end

    # World definition specifying complete component interface.
    #
    # A world defines what a component imports and exports. It represents
    # the boundary of a component, declaring all external dependencies and
    # provided functionality.
    #
    # ## Example
    #
    # ```wit
    # world web-server {
    #   import wasi:http/types;
    #   export handle-request: func(req: request) -> response;
    # }
    # ```
    class World
      property name : String
      property items : Array(WorldItem)
      property doc : String?

      def initialize(@name : String, @items : Array(WorldItem) = [] of WorldItem, @doc : String? = nil)
      end
    end

    # Items that can appear in an interface
    alias InterfaceItem = TypeDef | Function | UseStatement

    # Items that can appear in a world
    alias WorldItem = Import | Export | TypeDef | UseStatement

    # Import in a world
    class Import
      property name : String
      property type : WorldItemType

      def initialize(@name : String, @type : WorldItemType)
      end
    end

    # Export in a world
    class Export
      property name : String
      property type : WorldItemType

      def initialize(@name : String, @type : WorldItemType)
      end
    end

    # Type of world item (interface reference or inline function)
    alias WorldItemType = InterfaceRef | Function

    # Reference to an interface
    class InterfaceRef
      property name : String

      def initialize(@name : String)
      end
    end

    # Type definition
    class TypeDef
      property name : String
      property type : Type
      property doc : String?

      def initialize(@name : String, @type : Type, @doc : String? = nil)
      end
    end

    # Types in WIT (including WASI 0.3 async primitives: stream, future, error-context, own, borrow)
    alias Type = PrimitiveType | ListType | OptionType | ResultType | TupleType | StreamType | FutureType | ErrorContextType | OwnType | BorrowType | RecordType | VariantType | EnumType | FlagsType | ResourceType | TypeRef

    # Primitive types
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

    # Type reference (named type)
    class TypeRef
      property name : String

      def initialize(@name : String)
      end
    end

    # List type: list<T>
    class ListType
      property element_type : Type

      def initialize(@element_type : Type)
      end
    end

    # Option type: option<T>
    class OptionType
      property some_type : Type

      def initialize(@some_type : Type)
      end
    end

    # Result type: result<T, E> or result<_, E> or result<T>
    class ResultType
      property ok_type : Type?
      property err_type : Type?

      def initialize(@ok_type : Type? = nil, @err_type : Type? = nil)
      end
    end

    # Tuple type: tuple<T1, T2, ...>
    class TupleType
      property types : Array(Type)

      def initialize(@types : Array(Type))
      end
    end

    # WASI 0.3 Stream type: stream<T> or bare stream
    class StreamType
      property element_type : Type?

      def initialize(@element_type : Type? = nil)
      end
    end

    # WASI 0.3 Future type: future<T> or bare future
    class FutureType
      property element_type : Type?

      def initialize(@element_type : Type? = nil)
      end
    end

    # WASI 0.3 Error context type: error-context
    class ErrorContextType
    end

    # Owned resource handle: own<T>
    class OwnType
      property resource_name : String

      def initialize(@resource_name : String)
      end
    end

    # Borrowed resource handle: borrow<T>
    class BorrowType
      property resource_name : String

      def initialize(@resource_name : String)
      end
    end

    # Record type
    class RecordType
      property fields : Array(Field)

      def initialize(@fields : Array(Field) = [] of Field)
      end
    end

    # Record field
    class Field
      property name : String
      property type : Type
      property doc : String?

      def initialize(@name : String, @type : Type, @doc : String? = nil)
      end
    end

    # Variant type
    class VariantType
      property cases : Array(Case)

      def initialize(@cases : Array(Case) = [] of Case)
      end
    end

    # Variant case
    class Case
      property name : String
      property type : Type?
      property doc : String?

      def initialize(@name : String, @type : Type? = nil, @doc : String? = nil)
      end
    end

    # Enum type
    class EnumType
      property cases : Array(String)

      def initialize(@cases : Array(String) = [] of String)
      end
    end

    # Flags type
    class FlagsType
      property flags : Array(String)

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
    # ## Example
    #
    # ```wit
    # resource file {
    #   constructor(path: string);
    #   read: func() -> string;
    #   static open: func(path: string) -> file;
    # }
    # ```
    class ResourceType
      property methods : Array(ResourceMethod)

      def initialize(@methods : Array(ResourceMethod) = [] of ResourceMethod)
      end
    end

    # Resource method (constructor, instance method, or static method)
    class ResourceMethod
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

      def initialize(@kind : Kind, @name : String, @params : Array(Param) = [] of Param, @results : Array(Type) = [] of Type, @doc : String? = nil, @is_async : Bool = false)
      end
    end

    # Function definition with typed parameters and results.
    #
    # Functions in WIT have named parameters and can return multiple results.
    # Supports WASI 0.3 `async func(...) -> ...`.
    class Function
      property name : String
      property params : Array(Param)
      property results : Array(Type)
      property doc : String?
      property? is_async : Bool

      def initialize(@name : String, @params : Array(Param) = [] of Param, @results : Array(Type) = [] of Type, @doc : String? = nil, @is_async : Bool = false)
      end
    end

    # Function parameter
    class Param
      property name : String
      property type : Type

      def initialize(@name : String, @type : Type)
      end
    end
  end
end
