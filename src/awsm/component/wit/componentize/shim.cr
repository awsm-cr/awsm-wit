module Awsm::Component::WIT
  # :nodoc:
  # Functions that a module can import before what they do can be defined.
  #
  # Functions that access the memory of a module need the instance of it, which in
  # turn needs the functions. So it gets functions that call others through a
  # table, and that table is filled later.
  class Shim
    alias Syntax = Component::AST

    # By its definition, a function is added to the component and its index
    # returned.
    private record Entry, type : ::Awsm::Types::FuncType, definition : Proc(UInt32)

    @entries = [] of Entry

    # Types of functions that trap, which are at the end of the table.
    @traps = [] of ::Awsm::Types::FuncType
    @instance : UInt32?

    # Steps to run once everything else is there.
    @steps = [] of String
    @step_imports = [] of {String, Syntax::CoreSort, UInt32, String}

    def initialize(@assembly : Assembly)
    end

    # Adds a function, and returns its name in the instance of the shim.
    def add(type : ::Awsm::Types::FuncType, &definition : -> UInt32) : String
      @entries << Entry.new(type, definition)
      (@entries.size - 1).to_s
    end

    # Adds a function that must not be called.
    def add_trap(type : ::Awsm::Types::FuncType) : String
      index = @traps.index(type) || (@traps << type; @traps.size - 1)
      "trap#{index}"
    end

    # Adds instructions that run when all functions work. `imports` are the items
    # that they refer to, by the names they use for them.
    def step(code : String, imports : Array({String, Syntax::CoreSort, UInt32, String})) : Nil
      @steps << code
      @step_imports.concat(imports)
    end

    def instantiate : Nil
      return if @entries.empty? && @traps.empty?
      @instance = @assembly.core_instantiate(@assembly.core_module(Shim.parse(text)), {} of String => UInt32)
    end

    # The index of a function by the name that `#add` returned.
    def function(name : String) : UInt32
      @assembly.core_alias(:func, instance, name)
    end

    # Fills the table, and runs all steps.
    def finish : Nil
      return if @entries.empty? && @steps.empty?
      items = {} of String => {Syntax::CoreSort, UInt32}
      @entries.each_with_index { |entry, i| items[i.to_s] = {Syntax::CoreSort::Func, entry.definition.call} }
      items["table"] = {Syntax::CoreSort::Table, @assembly.core_alias(:table, instance, "table")} unless @entries.empty?
      @step_imports.each { |name, sort, index, _| items[name] ||= {sort, index} }
      module_index = @assembly.core_module(Shim.parse(filler))
      @assembly.core_instantiate(module_index, {"" => @assembly.core_instance(items)})
    end

    private def instance : UInt32
      @instance || raise ArgumentError.new("the shim has no functions")
    end

    # A module from its text.
    def self.parse(text : String) : Syntax::CoreModule
      bytes = ::Awsm::Binary::Encoder.encode(::Awsm::Text::Parser.parse(text))
      Syntax::CoreModule.new(bytes, ::Awsm::Binary::Parser.parse(bytes))
    end

    private def size : Int32
      @entries.size + @traps.size
    end

    private def text : String
      String.build do |io|
        io << "(module (table (export \"table\") " << size << ' ' << size << " funcref)\n"
        @entries.each_with_index { |entry, i| function(io, i.to_s, entry.type, i) }
        @traps.each_with_index { |type, i| function(io, "trap#{i}", type, @entries.size + i) }
        io << ")"
      end
    end

    private def function(io : IO, name : String, type : ::Awsm::Types::FuncType, index : Int32) : Nil
      io << "(func (export " << name.inspect << ") " << signature(type)
      type.params.size.times { |i| io << " local.get " << i }
      io << " i32.const " << index << " call_indirect " << signature(type) << ")\n"
    end

    private def filler : String
      String.build do |io|
        io << "(module\n"
        @entries.each_with_index { |entry, i| io << "(import \"\" \"" << i << "\" (func " << signature(entry.type) << "))\n" }
        unless @entries.empty?
          io << "(import \"\" \"table\" (table " << size << ' ' << size << " funcref))\n"
        end
        @step_imports.uniq(&.first).each { |name, _, _, type| io << "(import \"\" \"" << name << "\" " << type << ")\n" }
        unless @entries.empty?
          io << "(elem (i32.const 0) func"
          @entries.size.times { |i| io << ' ' << i }
          io << ")\n"
        end
        io << "(func $start " << @steps.join('\n') << ")\n(start $start)\n" unless @steps.empty?
        io << ")"
      end
    end

    private def signature(type : ::Awsm::Types::FuncType) : String
      String.build do |io|
        io << "(param " << type.params.join(' ') << ')' unless type.params.empty?
        io << "(result " << type.results.join(' ') << ')' unless type.results.empty?
      end
    end
  end
end
