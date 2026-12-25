module Awsm::Component::WIT
  # Makes components from core modules that were written for the canonical ABI.
  #
  # A module says for which world it was written in custom sections whose names
  # start with `component-type`, and names its imports and exports after those of
  # the world. This is what guest bindings do, both the ones that `awsm-bindgen`
  # generates and those of
  # [`wit-bindgen`](https://github.com/bytecodealliance/wit-bindgen).
  #
  # ```
  # adapter = File.read("wasi_snapshot_preview1.reactor.wasm").to_slice
  # component = Awsm::Component::WIT::Componentizer.componentize(core, {"wasi_snapshot_preview1" => adapter})
  # ```
  #
  # The module has to export its memory as `memory`. Modules with a 64-bit memory
  # and libraries for dynamic linking are not supported.
  class Componentizer
    private alias Syntax = Component::AST
    private alias CoreType = ::Awsm::Types::FuncType

    # Modules whose functions adapters import.
    private MAIN = "__main_module__"
    private ENV  = "env"

    private MEMORY  = "memory"
    private REALLOC = "cabi_realloc"

    private REALLOC_TYPE = CoreType.new([::Awsm::Types::ValueType::I32] * 4, [::Awsm::Types::ValueType::I32])

    # What there is only one of per core module.
    private class Part
      getter guest : GuestModule
      getter imports : ModuleImports
      property instance = 0_u32

      def initialize(@guest : GuestModule, @imports : ModuleImports)
      end
    end

    # Whether a module says for which world it was written, and thus can be made
    # into a component.
    def self.metadata?(core : ::Awsm::AST::Module) : Bool
      core.custom_sections.any? { |section| ModuleMetadata.section?(section.name) }
    end

    # Makes a component from a module in the binary format.
    #
    # `adapters` are modules that provide functions which the module imports, by
    # the name of the module that it imports them from. They are made for the
    # purpose, such as those that implement the first version of WASI by means of
    # the second. Those that are not needed are left out. Adapters may also have
    # exports of their own for the component, such as to run a program.
    #
    # Raises `ComponentizeError` if the module does not fit its world.
    def self.componentize(core : Bytes, adapters : Hash(String, Bytes) = {} of String => Bytes) : Bytes
      new(core, adapters).build
    rescue error : ::Awsm::Error::ValidationError
      raise ComponentizeError.new("the module does not fit its world: #{error.message}")
    end

    @assembly = Assembly.new
    @types : WorldTypes
    @main : Part
    @adapters = {} of String => {Adapter, Part}
    @memory : UInt32?

    private def initialize(core : Bytes, adapters : Hash(String, Bytes))
      @shim = Shim.new(@assembly)
      main = GuestModule.parse(core)
      raise ComponentizeError.new("the module does not say for which world it was written") if main.worlds.empty?
      @main = part(main)
      needed = adapters.compact_map do |name, bytes|
        functions = main.function_imports.select { |import, _| import.module_name == name }.map(&.first.name)
        adapter = Adapter.new(name, bytes, functions.to_set)
        adapter unless adapter.unused?
      end
      needed.each { |adapter| @adapters[adapter.name] = {adapter, part(adapter.module)} }
      @types = WorldTypes.new(@assembly, main.worlds + needed.flat_map(&.module.worlds), @shim)
    end

    private def part(guest : GuestModule) : Part
      Part.new(guest, ModuleImports.new(@assembly, @shim))
    end

    private def parts : Array(Part)
      [@main] + @adapters.values.map(&.last)
    end

    protected def build : Bytes
      collect_main
      @adapters.each_value { |adapter, part| collect_adapter(adapter, part) }
      add_destructors
      parts.each(&.imports.prepare)
      @types.import
      modules = parts.map { |part| @assembly.core_module(part.guest.core_module) }
      @shim.instantiate
      instantiate_main(modules.shift)
      @adapters.each_value { |adapter, part| instantiate_adapter(adapter, part, modules.shift) }
      @shim.step("call $_initialize", [initializer]) if @main.guest.exports?("_initialize")
      @shim.finish
      add_exports
      @assembly.encode
    end

    private def initializer : {String, Syntax::CoreSort, UInt32, String}
      {"_initialize", Syntax::CoreSort::Func, @assembly.core_alias(:func, @main.instance, "_initialize"), "(func $_initialize)"}
    end

    # Finds what all functions that the main module imports stand for.
    private def collect_main : Nil
      check_imports(@main.guest)
      scopes = {} of String => ImportScope?
      @main.guest.function_imports.each do |import, type|
        name = import.module_name
        if adapter = @adapters[name]?
          @main.imports.defer(name, import.name, type) { @assembly.core_alias(:func, adapter[1].instance, import.name) }
        else
          @main.imports.add(name, import.name, type, resolve(@main.guest, import, scopes))
        end
      end
    end

    private def collect_adapter(adapter : Adapter, part : Part) : Nil
      scopes = {} of String => ImportScope?
      part.guest.function_imports.each do |import, type|
        next if import.module_name.in?(MAIN, ENV)
        needed = adapter.needed_imports.includes?("#{import.module_name}##{import.name}")
        part.imports.add(import.module_name, import.name, type, needed ? resolve(part.guest, import, scopes) : nil)
      end
    end

    private def resolve(guest : GuestModule, import : ::Awsm::AST::Import, scopes : Hash(String, ImportScope?)) : CoreImport
      name = import.module_name
      scope = scopes.fetch(name) { scopes[name] = ImportScope.find(guest, name, @types) }
      raise ComponentizeError.new("the module imports `#{import.name}` from `#{name}`, which is neither in its world nor an adapter") unless scope
      scope.resolve(import.name) || raise ComponentizeError.new("the module imports `#{import.name}` from `#{name}`, where the world has no such function")
    end

    private def check_imports(guest : GuestModule) : Nil
      other = guest.module.imports.find { |import| !import.kind.function? } || return
      raise ComponentizeError.new("the module imports the #{other.kind.to_s.downcase} `#{other.name}` from `#{other.module_name}`, but can only import functions")
    end

    # Destructors come from the module, whose instance needs the resources.
    private def add_destructors : Nil
      type = CoreType.new([::Awsm::Types::ValueType::I32], [] of ::Awsm::Types::ValueType)
      each_exported_interface do |key, interface, part|
        interface.types.each do |name, resource|
          next unless resource.definition.is_a?(ResourceType)
          export = "#{key}#[dtor]#{name}"
          next unless part.guest.exports?(export)
          @types.destructor(key, name, @shim.add(type) { @assembly.core_alias(:func, part.instance, export) })
        end
      end
    end

    private def each_exported_interface(& : String, Interface, Part ->) : Nil
      done = Set(String).new
      parts.each do |part|
        part.guest.worlds.each do |world|
          world.exports.each { |key, item| yield key, item.interface, part if item.is_a?(InterfaceItem) && done.add?(key) }
        end
      end
    end

    private def instantiate_main(module_index : UInt32) : Nil
      @main.instance = @assembly.core_instantiate(module_index, @main.imports.instances)
      @memory = @assembly.core_alias(:memory, @main.instance, MEMORY) if @main.guest.exports?(MEMORY, :memory)
      @main.imports.options = options(@main, "cabi_import_realloc")
    end

    # Adapters work with the memory of the main module. The options are for
    # functions that they import, or for those that they export.
    private def options(part : Part, preferred : String) : MemoryOptions
      name = {preferred, REALLOC}.find { |name| part.guest.exports?(name) }
      realloc = name.try { |name| @assembly.core_alias(:func, part.instance, name) }
      MemoryOptions.new(part.guest.string_encoding, @memory, realloc)
    end

    private def instantiate_adapter(adapter : Adapter, part : Part, module_index : UInt32) : Nil
      args = part.imports.instances
      from_main = {} of String => {Syntax::CoreSort, UInt32}
      part.guest.module.imports.each do |import|
        case import.module_name
        when ENV
          raise ComponentizeError.new("adapter `#{adapter.name}` imports `#{import.name}`, which is not a memory") unless import.kind.memory?
          memory = @memory || raise ComponentizeError.new("the module does not export its memory, which adapter `#{adapter.name}` needs")
          args[ENV] = @assembly.core_instance({import.name => {Syntax::CoreSort::Memory, memory}})
        when MAIN
          from_main[import.name] = {Syntax::CoreSort::Func, main_function(import.name)}
        end
      end
      args[MAIN] = @assembly.core_instance(from_main) unless from_main.empty?
      part.instance = @assembly.core_instantiate(module_index, args)
      part.imports.options = options(part, "cabi_import_realloc")
      allocate_stack(adapter, part) if adapter.globals.includes?(Adapter::STACK_POINTER)
    end

    private def main_function(name : String) : UInt32
      return realloc if name == REALLOC
      raise ComponentizeError.new("the module does not export `#{name}`, which an adapter needs") unless @main.guest.exports?(name)
      @assembly.core_alias(:func, @main.instance, name)
    end

    # The function by which adapters get memory from the main module.
    private def realloc : UInt32
      @realloc ||= begin
        if name = {"cabi_realloc_adapter", REALLOC}.find { |name| @main.guest.exports?(name) }
          @assembly.core_alias(:func, @main.instance, name)
        else
          grow = @assembly.core_module(Adapter.memory_growth)
          memory = @memory || raise ComponentizeError.new("the module does not export its memory, which an adapter needs")
          env = @assembly.core_instance({MEMORY => {Syntax::CoreSort::Memory, memory}})
          @assembly.core_alias(:func, @assembly.core_instantiate(grow, {ENV => env}), REALLOC)
        end
      end
    end

    @realloc : UInt32?

    # Gives an adapter its stack before anything calls it.
    private def allocate_stack(adapter : Adapter, part : Part) : Nil
      stack = "$stack_#{adapter.name}"
      state = "$state_#{adapter.name}"
      imports = [
        {REALLOC, Syntax::CoreSort::Func, realloc, "(func $realloc (param i32 i32 i32 i32) (result i32))"},
        {stack, Syntax::CoreSort::Global, @assembly.core_alias(:global, part.instance, Adapter::STACK_POINTER), "(global #{stack} (mut i32))"},
      ]
      stateful = adapter.globals.includes?(Adapter::ALLOCATION_STATE)
      if stateful
        imports << {state, Syntax::CoreSort::Global, @assembly.core_alias(:global, part.instance, Adapter::ALLOCATION_STATE), "(global #{state} (mut i32))"}
      end
      @shim.step(Adapter.allocation(stack, stateful ? state : nil), imports)
    end

    private def add_exports : Nil
      done = Set(String).new
      options = {} of Part => MemoryOptions
      parts.each do |part|
        part.guest.worlds.each do |world|
          ScopeEncoder.ordered(world.exports).each do |key, item|
            next if item.is_a?(TypeDef) || !done.add?(key)
            lift = FunctionLift.new(@assembly, @types, part.guest, part.instance, options[part] ||= options(part, "cabi_export_realloc"))
            case item
            in InterfaceItem then @types.export(key, item, item.interface.functions.values.map { |function| lift.lift(key, function) })
            in Function
              target = Syntax::SortIndex.new(Syntax::Sort::Func, lift.lift(nil, item))
              @assembly.add(:func, Syntax::Export.new(ScopeEncoder.name(key, item), target, nil))
            end
          end
        end
      end
    end
  end

  # :nodoc:
  # Makes functions of a component from those that a core module exports.
  class FunctionLift
    private alias Syntax = Component::AST

    private ASYNC    = "[async-lift]"
    private STACKFUL = "[async-lift-stackful]"

    def initialize(@assembly : Assembly, @types : WorldTypes, @guest : GuestModule, @instance : UInt32, @options : MemoryOptions)
    end

    # Adds the function of an exported interface, or one of the world.
    def lift(key : String?, function : Function) : UInt32
      name = key ? "#{key}##{function.name}" : function.name
      type = @types.space(key, true).function(function)
      options = @options.canon
      if @guest.exports?(name)
        core = name
        options = options.copy_with(post_return: find("cabi_post_#{name}"))
      elsif @guest.exports?(ASYNC + name)
        core = ASYNC + name
        callback = find("[callback]#{core}") || raise ComponentizeError.new("the module exports `#{core}` without a callback")
        options = options.copy_with(async: true, callback: callback)
      elsif @guest.exports?(STACKFUL + name)
        core = STACKFUL + name
        options = options.copy_with(async: true)
      else
        raise ComponentizeError.new("the module does not export `#{name}`, which its world requires")
      end
      @assembly.add(:func, Syntax::CanonLift.new(find(core).not_nil!, options, type))
    end

    private def find(name : String) : UInt32?
      @assembly.core_alias(:func, @instance, name) if @guest.exports?(name)
    end
  end
end
