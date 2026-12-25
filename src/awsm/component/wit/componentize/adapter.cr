require "awsm-opt"

module Awsm::Component::WIT
  # :nodoc:
  # A core module that provides functions which another one imports, by means of
  # what components can import. The usual one implements the first version of WASI.
  #
  # Adapters use the memory of the main module, but have a stack of their own,
  # which has to be allocated.
  class Adapter
    private alias CoreExport = ::Awsm::AST::Export

    STACK_SIZE = 65536

    # Mutable globals that have names by which they are known.
    STACK_POINTER    = "__stack_pointer"
    ALLOCATION_STATE = "allocation_state"

    getter name : String
    getter module : GuestModule

    # Whether neither the module nor the component needs it.
    getter? unused : Bool

    # Which of its imported functions are needed.
    getter needed_imports : Set(String)

    # Which of the known globals there are.
    getter globals : Array(String)

    # Reduces an adapter to the functions in `needed` and what it exports to the
    # outside.
    def initialize(@name : String, bytes : Bytes, needed : Set(String))
      guest = GuestModule.parse(bytes)
      missing = needed.reject { |function| guest.exports?(function) }
      raise ComponentizeError.new("adapter `#{@name}` does not export `#{missing.first}`") unless missing.empty?
      mod = guest.module
      own = own_exports(guest.worlds)
      @unused = needed.empty? && own.empty?
      mod.exports.select! { |export| needed.includes?(export.name) || interface?(export.name, own) }
      @globals = export_globals(mod)
      ::Awsm::Opt::DeadCodeEliminationPass.new.run(mod)
      mod.custom_sections.clear
      @needed_imports = live_imports(mod)
      bytes = ::Awsm::Binary::Encoder.encode(mod)
      @module = GuestModule.new(bytes, ::Awsm::Binary::Parser.parse(bytes), guest.worlds, guest.string_encoding)
    end

    # Instructions that allocate the stack. Adapters need to know when it is
    # there, since allocating may already call them.
    def self.allocation(stack : String, state : String?) : String
      String.build do |io|
        io << "i32.const 1 global.set " << state << '\n' if state
        io << "(global.set " << stack << " (i32.add (call $realloc (i32.const 0) (i32.const 0) (i32.const 8) (i32.const "
        io << STACK_SIZE << ")) (i32.const " << STACK_SIZE << ")))\n"
        io << "i32.const 2 global.set " << state if state
      end
    end

    # Allocates whole pages at the end of the memory, for main modules that have
    # no allocator.
    class_getter memory_growth : Component::AST::CoreModule do
      Shim.parse(<<-WAT)
        (module
          (import "env" "memory" (memory 0))
          (func (export "cabi_realloc") (param $old i32) (param $old_size i32) (param $align i32) (param $size i32) (result i32)
            (local $page i32)
            (if (local.get $old) (then unreachable))
            (local.set $page (memory.grow (i32.div_u (i32.add (local.get $size) (i32.const 65535)) (i32.const 65536))))
            (if (i32.eq (local.get $page) (i32.const -1)) (then unreachable))
            (i32.mul (local.get $page) (i32.const 65536))))
        WAT
    end

    # What the component gets from the adapter besides what the module imports, as
    # core functions are named without prefixes.
    private def own_exports(worlds : Array(World)) : Set(String)
      names = Set(String).new
      worlds.each &.exports.each do |key, item|
        case item
        when Function      then names << key
        when InterfaceItem then item.interface.functions.each_key { |name| names << "#{key}##{name}" }
        end
      end
      names
    end

    # Whether an export belongs to one of the component.
    private def interface?(name : String, own : Set(String)) : Bool
      bare = name.lchop("cabi_post_").lchop("[callback]").lchop("[async-lift]").lchop("[async-lift-stackful]")
      own.includes?(bare) || name.includes?("#[dtor]") || name.in?("cabi_realloc", "cabi_import_realloc", "cabi_export_realloc")
    end

    private def export_globals(mod : ::Awsm::AST::Module) : Array(String)
      names = GlobalNames.read(mod)
      live = ::Awsm::Opt::Liveness.new(mod)
      {STACK_POINTER, ALLOCATION_STATE}.compact_map do |name|
        index = names[name]?
        next unless index && live.include?(:global, index)
        mod.exports << CoreExport.new(name, :global, index)
        name
      end
    end

    private def live_imports(mod : ::Awsm::AST::Module) : Set(String)
      live = ::Awsm::Opt::Liveness.new(mod)
      needed = Set(String).new
      index = 0_u32
      mod.imports.each do |import|
        next unless import.kind.function?
        needed << "#{import.module_name}##{import.name}" if live.include?(:function, index)
        index += 1
      end
      needed
    end

    # Reads which names the globals have.
    private module GlobalNames
      private SUBSECTION = 7_u8

      def self.read(mod : ::Awsm::AST::Module) : Hash(String, UInt32)
        names = {} of String => UInt32
        section = mod.custom_sections.find(&.name.== "name") || return names
        input = IO::Memory.new(section.data)
        while id = input.read_byte
          size = ::Awsm::LEB128.read_u32(input)
          next input.skip(size) unless id == SUBSECTION
          ::Awsm::LEB128.read_u32(input).times do
            index = ::Awsm::LEB128.read_u32(input)
            names[input.read_string(::Awsm::LEB128.read_u32(input))] = index
          end
        end
        names
      rescue IO::EOFError
        raise ComponentizeError.new("the adapter has a malformed name section")
      end
    end
  end
end
