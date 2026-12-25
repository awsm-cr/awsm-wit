module Awsm::Component::WIT
  # A named type.
  class TypeDef
    getter name : String
    getter metadata : Metadata

    # The interface or world that the name belongs to.
    getter owner : Interface | World

    getter definition : Definition

    # Whether values contain a borrowed handle.
    getter? borrows : Bool

    # :nodoc:
    # Number of named types on the longest path through the definition.
    getter depth : Int32

    # :nodoc:
    MAX_DEPTH = 100

    # :nodoc:
    def initialize(@name : String, @metadata : Metadata, @owner : Interface | World, @definition : Definition)
      @borrows = false
      depth = 0
      TypeDef.each_name(@definition) { |type, _| depth = Math.max(depth, type.depth) }
      @borrows = TypeDef.borrows?(@definition)
      @depth = depth + 1
      raise ResolutionError.new("type `#{@name}` is nested too deeply") if @depth >= MAX_DEPTH
    end

    # :nodoc:
    # Yields the named types that a definition mentions, along with the handle
    # type if a name is used in one.
    def self.each_name(definition : Definition, &block : TypeDef, OwnType | BorrowType | Nil ->) : Nil
      case definition
      when TypeDef             then block.call(definition, nil)
      when OwnType, BorrowType then block.call(definition.resource, definition)
      else                          TypeWalk.each_part(definition) { |part| each_name(part, &block) }
      end
    end

    # :nodoc:
    # Whether values of the type contain a borrowed handle.
    def self.borrows?(definition : Definition) : Bool
      found = false
      each_name(definition) { |type, handle| found ||= handle ? handle.is_a?(BorrowType) : type.borrows? }
      found
    end

    # The type that this one is another name for, or this one itself.
    def original : TypeDef
      type = self
      while (definition = type.definition).is_a?(TypeDef)
        type = definition
      end
      type
    end

    def resource? : Bool
      original.definition.is_a?(ResourceType)
    end

    def_equals_and_hash object_id

    def inspect(io : IO) : Nil
      io << "#<" << self.class << ' ' << @name << '>'
    end
  end

  # A parameter of a function.
  record Param, name : String, type : Type

  # A function, including methods, static functions and constructors.
  class Function
    # What a function belongs to and how it is called.
    enum Kind
      Freestanding
      Method
      Static
      Constructor
    end

    # The name as it occurs in components, such as `[method]file.read`.
    getter name : String

    # The name without annotations, such as `read`; nil for constructors.
    getter label : String?

    getter metadata : Metadata
    getter kind : Kind
    getter accessor : Accessor

    # The resource that a method, static function or constructor belongs to.
    getter resource : TypeDef?

    # The parameters, including `self` of a method.
    getter params : Array(Param)
    getter result : Type?
    getter? async : Bool

    # :nodoc:
    def initialize(@label : String?, @metadata : Metadata, @params : Array(Param), @result : Type?, *,
                   @async : Bool = false, @kind : Kind = :freestanding, @accessor : Accessor = :none, @resource : TypeDef? = nil)
      accessor = @accessor.none? ? "" : "[#{@accessor.to_s.downcase}]"
      @name = case @kind
              in .freestanding? then "#{accessor}#{@label}"
              in .constructor?  then "[constructor]#{@resource.try(&.name)}"
              in .method?       then "[method]#{accessor}#{@resource.try(&.name)}.#{@label}"
              in .static?       then "[static]#{accessor}#{@resource.try(&.name)}.#{@label}"
              end
    end

    # :nodoc:
    def with(label : String?, names : Hash(TypeDef, TypeDef)) : Function
      params = @params.map { |param| Param.new(param.name, TypeWalk.replace(param.type, names)) }
      Function.new(label, @metadata, params, TypeWalk.replace(@result, names),
        async: @async, kind: @kind, accessor: @accessor, resource: @resource.try { |resource| names[resource]? || resource })
    end

    # Yields the types of the parameters and the result.
    def each_type(& : Type ->) : Nil
      @params.each { |param| yield param.type }
      @result.try { |result| yield result }
    end
  end

  # An interface. One written inside of a world has no name.
  class Interface
    getter name : String?
    getter package : PackageName
    getter metadata : Metadata

    # Named types; those that use others come after them.
    getter types = {} of String => TypeDef

    # Functions by `Function#name`.
    getter functions = {} of String => Function

    # :nodoc:
    def initialize(@name : String?, @package : PackageName, @metadata : Metadata)
    end

    # The name by which components import and export the interface, such as
    # `wasi:http/types@0.2.0`; nil if it has no name.
    def id : String?
      @name.try { |name| @package.member(name) }
    end

    # The interfaces whose types this one uses.
    def dependencies : Array(Interface)
      @types.each_value.compact_map { |type| type.definition.as?(TypeDef).try(&.owner.as?(Interface)) }
        .reject(&.same?(self)).uniq.to_a
    end

    def_equals_and_hash object_id
  end

  # An interface as import or export of a world.
  record InterfaceItem, interface : Interface, metadata : Metadata

  # What a component imports and exports.
  class World
    alias Item = InterfaceItem | Function | TypeDef

    getter name : String
    getter package : PackageName
    getter metadata : Metadata

    # Imports by name. Types defined or used by the world are among them.
    getter imports = {} of String => Item

    # Exports by name.
    getter exports = {} of String => Item

    # :nodoc:
    def initialize(@name : String, @package : PackageName, @metadata : Metadata)
    end

    # The full name, such as `wasi:cli/command@0.2.0`.
    def id : String
      @package.member(@name)
    end

    def_equals_and_hash object_id
  end

  # The interfaces and worlds of a package.
  class Package
    getter name : PackageName
    getter docs : String?
    getter interfaces = {} of String => Interface
    getter worlds = {} of String => World

    # :nodoc:
    def initialize(@name : PackageName, @docs : String?)
    end
  end
end
