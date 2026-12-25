module Awsm::Component::WIT
  # :nodoc:
  # The functions that a core module imports, for one of the modules that they
  # come from.
  class ModuleImports
    private alias Syntax = Component::AST
    private alias CoreType = ::Awsm::Types::FuncType

    private record Item, module_name : String, name : String, type : CoreType, import : CoreImport?

    @items = [] of Item

    # Functions of the shim, by module and name.
    @indirect = {} of {String, String} => String

    # The options of the module, once it has an instance.
    property options : MemoryOptions?

    def initialize(@assembly : Assembly, @shim : Shim)
    end

    # Adds an import; without a definition, calling it traps.
    def add(module_name : String, name : String, type : CoreType, import : CoreImport?) : Nil
      @items << Item.new(module_name, name, type, import)
    end

    # Adds what has to go through the shim to it.
    def prepare : Nil
      @items.each do |item|
        place = {item.module_name, item.name}
        next if @indirect.has_key?(place)
        import = item.import
        if import.nil?
          @indirect[place] = @shim.add_trap(item.type)
        elsif import.indirect?
          @indirect[place] = @shim.add(item.type) { @assembly.core_function(import.definition(options.not_nil!)) }
        end
      end
    end

    # Adds a function that is defined by the block, after everything has an
    # instance.
    def defer(module_name : String, name : String, type : CoreType, &definition : -> UInt32) : Nil
      @indirect[{module_name, name}] ||= @shim.add(type, &definition)
    end

    # Defines all functions, and returns an instance for each module name.
    def instances : Hash(String, UInt32)
      exports = {} of String => Hash(String, {Syntax::CoreSort, UInt32})
      @indirect.each { |(module_name, name), function| place(exports, module_name)[name] = {Syntax::CoreSort::Func, @shim.function(function)} }
      @items.each do |item|
        next if (import = item.import).nil? || import.indirect?
        place(exports, item.module_name)[item.name] ||= {Syntax::CoreSort::Func, @assembly.core_function(import.definition)}
      end
      exports.transform_values { |items| @assembly.core_instance(items) }
    end

    private def place(exports, module_name : String)
      exports[module_name] ||= {} of String => {Syntax::CoreSort, UInt32}
    end
  end
end
