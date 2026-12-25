module Awsm::Component::WIT
  # :nodoc:
  # The component that is being made, with the indices of what was added to it.
  class Assembly
    alias Syntax = Component::AST

    @builder = Component::Builder.new
    @core_functions = 0_u32
    @core_memories = 0_u32
    @core_tables = 0_u32
    @core_globals = 0_u32
    @core_instances = 0_u32

    delegate :<<, to: @builder

    # Completes and encodes the component.
    def encode : Bytes
      Component::Binary::Encoder.encode(@builder.finish.component)
    end

    # The definition of a component for use in another one.
    def component : Syntax::Component
      @builder.finish.component
    end

    # The index of the component that was added last.
    def last_component : UInt32
      @builder.last(Syntax::Sort::Component)
    end

    # Adds something to the index space of `sort`.
    def add(sort : Syntax::Sort, definition : Syntax::Definition) : UInt32
      @builder << definition
      @builder.last(sort)
    end

    def type(definition : Syntax::TypeDefinition) : UInt32
      add(:type, Syntax::TypeDef.new(definition))
    end

    def alias(sort : Syntax::Sort, instance : UInt32, name : String) : UInt32
      add(sort, Syntax::ExportAlias.new(sort, instance, name))
    end

    def core_module(definition : Syntax::CoreModule) : UInt32
      @builder << definition
      @builder.last_core_module
    end

    def core_function(definition : Syntax::CoreFuncCanon) : UInt32
      @builder << definition
      next_core(:func)
    end

    def core_alias(sort : Syntax::CoreSort, instance : UInt32, name : String) : UInt32
      @builder << Syntax::CoreExportAlias.new(sort, instance, name)
      next_core(sort)
    end

    def core_instance(items : Hash(String, {Syntax::CoreSort, UInt32})) : UInt32
      exports = items.map { |name, (sort, index)| Syntax::CoreInlineExport.new(name, Syntax::CoreSortIndex.new(sort, index)) }
      @builder << Syntax::CoreInlineInstance.new(exports)
      next_core(:instance)
    end

    def core_instantiate(module_index : UInt32, args : Hash(String, UInt32)) : UInt32
      @builder << Syntax::CoreInstantiate.new(module_index, args.map { |name, instance| Syntax::CoreInstantiateArg.new(name, instance) })
      next_core(:instance)
    end

    private def next_core(sort : Syntax::CoreSort) : UInt32
      case sort
      when .func?     then (@core_functions += 1) - 1
      when .memory?   then (@core_memories += 1) - 1
      when .table?    then (@core_tables += 1) - 1
      when .global?   then (@core_globals += 1) - 1
      when .instance? then (@core_instances += 1) - 1
      else                 raise ArgumentError.new("no such index space")
      end
    end
  end

  # :nodoc:
  # Types within a component, in which the block finds all named types.
  class AssemblyTypes < TypeSpace
    def initialize(@assembly : Assembly, owner : Interface | World, &resolver : TypeDef -> UInt32)
      super(owner) { |type, _| resolver.call(type) }
    end

    def type(declaration : Component::AST::Declaration) : UInt32
      case declaration
      when Component::AST::ImportDecl, Component::AST::ExportDecl
        raise ArgumentError.new("not a definition of a component")
      else @assembly.add(:type, declaration)
      end
    end

    protected def own?(type : TypeDef) : Bool
      false
    end

    # The index of a definition, which has no name.
    def index_of(definition : Definition) : UInt32
      reference = define(definition)
      reference.is_a?(UInt32) ? reference : type(reference)
    end
  end
end
