module Awsm::Component::WIT
  # :nodoc:
  # What a core module can import under one module name: the functions of an
  # interface or world, and the builtins that belong to them.
  class ImportScope
    private alias Syntax = Component::AST

    EXPORT = "[export]"
    ASYNC  = "[async-lower]"

    # Builtins that take a resource.
    RESOURCES = {
      "[resource-drop]" => Syntax::TypedBuiltin::ResourceDrop,
      "[resource-new]"  => Syntax::TypedBuiltin::ResourceNew,
      "[resource-rep]"  => Syntax::TypedBuiltin::ResourceRep,
    }

    # Builtins that take a stream or future, by the part after `stream-` or
    # `future-`.
    TYPED = {
      "stream-new"           => Syntax::TypedBuiltin::StreamNew,
      "stream-drop-readable" => Syntax::TypedBuiltin::StreamDropReadable,
      "stream-drop-writable" => Syntax::TypedBuiltin::StreamDropWritable,
      "stream-forward"       => Syntax::TypedBuiltin::StreamForward,
      "future-new"           => Syntax::TypedBuiltin::FutureNew,
      "future-drop-readable" => Syntax::TypedBuiltin::FutureDropReadable,
      "future-drop-writable" => Syntax::TypedBuiltin::FutureDropWritable,
      "future-forward"       => Syntax::TypedBuiltin::FutureForward,
    }

    # :ditto:
    COPIES = {
      "stream-read"  => Syntax::CopyBuiltin::StreamRead,
      "stream-write" => Syntax::CopyBuiltin::StreamWrite,
      "future-read"  => Syntax::CopyBuiltin::FutureRead,
      "future-write" => Syntax::CopyBuiltin::FutureWrite,
    }

    # :ditto:
    CANCELS = {
      "stream-cancel-read"  => Syntax::CancelBuiltin::StreamCancelRead,
      "stream-cancel-write" => Syntax::CancelBuiltin::StreamCancelWrite,
      "future-cancel-read"  => Syntax::CancelBuiltin::FutureCancelRead,
      "future-cancel-write" => Syntax::CancelBuiltin::FutureCancelWrite,
    }

    @key : String?
    @exported : Bool
    @functions = {} of String => Function
    @named = {} of String => TypeDef

    # `name` is the module name of an import; nil is returned if it stands for
    # nothing in the worlds of the module.
    def self.find(guest : GuestModule, name : String, types : WorldTypes) : self?
      bare = name.lchop(EXPORT)
      exported = bare != name
      return new(types, nil, exported, guest.worlds) if bare == SymbolNames::ROOT
      key = (exported ? guest.export(bare) : guest.import(bare)) || return
      new(types, key, exported)
    end

    private def initialize(@types : WorldTypes, @key : Nil, @exported : Bool, worlds : Array(World))
      worlds.each do |world|
        (@exported ? world.exports : world.imports).each { |name, item| @functions[name] ||= item if item.is_a?(Function) }
        world.imports.each { |name, item| @named[name] ||= item if item.is_a?(TypeDef) }
      end
    end

    private def initialize(@types : WorldTypes, key : String, @exported : Bool)
      @functions, @named = @types.members(key, @exported)
      @key = key
    end

    # Finds what an import stands for, and sees to it that the component will
    # import what it needs.
    def resolve(name : String) : CoreImport?
      Intrinsics.find(name) || resource(name) || task_return(name) || endpoint(name) || lowered(name)
    end

    private def lowered(name : String) : CoreImport?
      return if @exported
      bare = name.lchop(ASYNC)
      async = bare != name
      function = @functions[bare]? || return
      @types.use_function(@key, function)
      CoreImport.new(indirect: async || !direct?(function)) do |options|
        Syntax::CanonLower.new(@types.function(@key, bare), options ? options.canon(async) : Syntax::CanonOptions.new)
      end
    end

    # Whether a function passes nothing through memory.
    private def direct?(function : Function) : Bool
      simple = true
      function.each_type { |type| simple &&= simple?(type) }
      simple && function.params.size <= Abi::MAX_FLAT_PARAMS
    end

    private def simple?(type : Definition) : Bool
      case type
      when Primitive                                   then !type.string?
      when TypeDef                                     then simple?(type.definition)
      when EnumType, FlagsType                         then true
      when OwnType, BorrowType, StreamType, FutureType then true
      else                                                  false
      end
    end

    private def resource(name : String) : CoreImport?
      RESOURCES.each do |prefix, builtin|
        type = name.lchop?(prefix).try { |resource| @named[resource]? } || next
        raise ComponentizeError.new("`#{name}` is only for resources that the component exports") unless @exported || builtin.resource_drop?
        @types.use_type(type, @key, @exported)
        return CoreImport.new { Syntax::CanonTyped.new(builtin, @types.named(type, @key, @exported)) }
      end
    end

    private def task_return(name : String) : CoreImport?
      function = name.lchop?("[task-return]").try { |bare| @functions[bare]? } if @exported
      return unless function
      result = function.result
      CoreImport.new(indirect: true) do |options|
        Syntax::CanonTaskReturn.new(space.reference(result), options.not_nil!.canon(allocates: false))
      end
    end

    # Builtins for streams and futures are named after a function that has them in
    # its type, and the position there.
    private def endpoint(name : String) : CoreImport?
      bare = name.lchop(ASYNC)
      async = bare != name
      return unless bare.starts_with?('[') && (finish = bare.index(']'))
      operation, _, position = bare[1...finish].rpartition('-')
      return unless operation.starts_with?("stream-") || operation.starts_with?("future-")
      type = endpoint_type(operation.starts_with?("stream-"), position, bare[finish + 1..]) || return
      @types.use_type(type, @key, @exported)
      typed(operation, type, async)
    end

    private def typed(operation : String, type : StreamType | FutureType, async : Bool) : CoreImport?
      if (builtin = TYPED[operation]?) && !async
        CoreImport.new { Syntax::CanonTyped.new(builtin, index(type)) }
      elsif cancel = CANCELS[operation]?
        CoreImport.new { Syntax::CanonCancel.new(cancel, index(type), async) }
      elsif copy = COPIES[operation]?
        reads = operation.ends_with?("read")
        CoreImport.new(indirect: true) do |options|
          Syntax::CanonCopy.new(copy, index(type), options.not_nil!.canon(async, allocates: reads))
        end
      end
    end

    private def endpoint_type(stream : Bool, position : String, function : String) : StreamType | FutureType | Nil
      return stream ? StreamType.new(nil) : FutureType.new(nil) if position == "unit"
      function = @functions[function]? || return
      type = position.to_i?(whitespace: false).try { |i| Endpoints.of(function)[i]? if i >= 0 }
      type if type.is_a?(StreamType) == stream
    end

    private def space : AssemblyTypes
      @types.space(@key, @exported)
    end

    private def index(type : StreamType | FutureType) : UInt32
      space.reference(type).as(UInt32)
    end
  end

  # :nodoc:
  # The streams and futures in the type of a function, in the order in which
  # names of builtins count them.
  module Endpoints
    def self.of(function : Function) : Array(StreamType | FutureType)
      found = [] of StreamType | FutureType
      function.each_type { |type| walk(type, found) }
      found
    end

    private def self.walk(type : Type, found : Array(StreamType | FutureType)) : Nil
      # Handles do not contain what the resource is made of.
      return if type.is_a?(OwnType | BorrowType)
      if type.is_a?(TypeDef)
        definition = type.definition
        # The type itself can be a stream or future.
        return walk(definition, found) if definition.is_a?(Type)
      end
      TypeWalk.each_part(definition || type) { |part| walk(part, found) }
      found << type if type.is_a?(StreamType | FutureType)
    end
  end
end
