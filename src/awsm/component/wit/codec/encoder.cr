module Awsm::Component::WIT
  # Writes packages as components, as described by the
  # [package format](https://github.com/WebAssembly/component-model/blob/5a1a972d35f3583bc818577cf787ecf21f8bc0a2/design/mvp/WIT.md#package-format)
  # of WIT.
  #
  # Documentation and feature gates go to a custom section named `package-docs`,
  # where other tools look for them too.
  #
  # ```
  # package = Awsm::Component::WIT.load("wit").root
  # File.write("package.wasm", Awsm::Component::WIT::Encoder.encode(package))
  # ```
  module Encoder
    private alias Syntax = Component::AST

    # Encodes one package. Other packages that it refers to are not included, but
    # the types that it uses from them are.
    #
    # Raises `ResolutionError` for a package in nested namespaces, which
    # components have no names for.
    def self.encode(package : Package) : Bytes
      Component::Binary::Encoder.encode(component(package))
    end

    # The component that stands for a package.
    def self.component(package : Package) : Syntax::Component
      check_name(package.name)
      component = Syntax::Component.new
      interfaces(package).each { |name, interface| add(component, name, ScopeEncoder.interface(interface)) }
      package.worlds.each { |name, world| add(component, name, ScopeEncoder.world(world)) }
      component << Syntax::CustomSection.new(PackageDocs::SECTION, PackageDocs.encode(package))
      component
    end

    # Encodes a single world, without documentation. The component exports the
    # type of the world by its name, as the encoded package does.
    def self.encode(world : World) : Bytes
      Component::Binary::Encoder.encode(component(world))
    end

    # The component that stands for a single world.
    def self.component(world : World) : Syntax::Component
      check_name(world.package)
      component = Syntax::Component.new
      add(component, world.name, ScopeEncoder.world(world))
      component
    end

    private def self.add(component : Syntax::Component, name : String, type : ScopeEncoder) : Nil
      # So far there are only types and their exports, each of which is another type.
      index = component.definitions.size.to_u32
      component << Syntax::TypeDef.new(type.finish)
      component << Syntax::Export.new(Syntax::ExternName.new(name), Syntax::SortIndex.new(Syntax::Sort::Type, index), nil)
    end

    private def self.check_name(package : PackageName) : Nil
      return unless package.namespace.includes?(':') || package.name.includes?('/')
      raise ResolutionError.new("package `#{package}` cannot be encoded: components do not support nested namespaces and packages")
    end

    # Decoders need to know an interface before others that use it.
    private def self.interfaces(package : Package) : Array({String, Interface})
      own = package.interfaces.values
      sorted = Ordering.sort(own,
        ->(interface : Interface) { interface.dependencies.select { |other| own.includes?(other) } },
        ->(interface : Interface) { raise ResolutionError.new("interface `#{interface.id}` depends on itself") })
      sorted.map { |interface| {interface.name.not_nil!, interface} }
    end
  end

  # :nodoc:
  # Writes the component type of an interface or world.
  class ScopeEncoder
    private alias Syntax = Component::AST

    # The component type that exports the interface and imports others that it
    # uses types of.
    def self.interface(interface : Interface) : self
      encoder = new(interface)
      encoder.export(interface)
      encoder
    end

    # The component type that exports the type of components for this world.
    def self.world(world : World) : self
      encoder = new(world)
      encoder.items(world)
      encoder
    end

    @space : TypeSpace
    @instance_count = 0_u32
    @instances = {} of Interface => UInt32
    # Types in the instances, by their index in the component type.
    @aliases = {} of TypeDef => UInt32

    protected def initialize(@item : Interface | World)
      @space = TypeSpace.new(@item) { |type, _| alias_type(type) }
    end

    def finish : Syntax::ScopeTypeDef
      type = Syntax::ScopeTypeDef.new(:component, @space.declarations)
      world = @item.as?(World) || return type
      Syntax::ScopeTypeDef.new(:component, [
        Syntax::TypeDef.new(type),
        Syntax::ExportDecl.new(Syntax::ExternName.new(world.id), Syntax::ComponentExtern.new(0_u32)),
      ] of Syntax::Declaration)
    end

    protected def export(interface : Interface) : Nil
      dependencies = Ordering.sort([interface], ->(other : Interface) { other.dependencies },
        ->(other : Interface) { raise ResolutionError.new("interface `#{other.id}` depends on itself") })
      dependencies.each do |other|
        name = Syntax::ExternName.new(other.id.not_nil!)
        if other == interface
          @space.declarations << Syntax::ExportDecl.new(name, Syntax::InstanceExtern.new(instance(other)))
        else
          @space.declarations << Syntax::ImportDecl.new(name, Syntax::InstanceExtern.new(instance(other, functions: false)))
        end
      end
    end

    protected def items(world : World) : Nil
      ScopeEncoder.ordered(world.imports).each do |key, item|
        next @space.named(item) if item.is_a?(TypeDef)
        @space.declarations << Syntax::ImportDecl.new(*extern(key, item))
      end
      ScopeEncoder.ordered(world.exports).each do |key, item|
        next if item.is_a?(TypeDef)
        @space.declarations << Syntax::ExportDecl.new(*extern(key, item))
      end
    end

    # Components must have getters before their setters, which WIT leaves open.
    def self.ordered(items : Hash(String, T)) : Array({String, T}) forall T
      ordered = {} of String => T
      items.each do |name, item|
        if name.includes?("[set]") && (getter = items[name.sub("[set]", "[get]")]?)
          ordered[name.sub("[set]", "[get]")] = getter
        end
        ordered[name] = item
      end
      ordered.to_a
    end

    # The name by which a component imports or exports something.
    def self.name(key : String, item : InterfaceItem | Function) : Syntax::ExternName
      id = item.interface.id if item.is_a?(InterfaceItem)
      Syntax::ExternName.new(key, implements: id == key ? nil : id, external_id: item.metadata.external_id)
    end

    private def extern(key : String, item : InterfaceItem | Function) : {Syntax::ExternName, Syntax::ExternType}
      type = case item
             in Function      then Syntax::FuncExtern.new(@space.function(item))
             in InterfaceItem then Syntax::InstanceExtern.new(instance(item.interface))
             end
      {ScopeEncoder.name(key, item), type}
    end

    # Declares an instance type, and returns its index.
    private def instance(interface : Interface, functions : Bool = true) : UInt32
      space = TypeSpace.new(interface) do |type, inner|
        inner.type(Syntax::OuterAlias.new(Syntax::Sort::Type, 1_u32, alias_type(type)))
      end
      interface.types.each_value { |type| space.named(type) }
      if functions
        ScopeEncoder.ordered(interface.functions).each do |_, function|
          name = Syntax::ExternName.new(function.name, external_id: function.metadata.external_id)
          space.declarations << Syntax::ExportDecl.new(name, Syntax::FuncExtern.new(space.function(function)))
        end
      end
      index = @space.type(Syntax::ScopeTypeDef.new(:instance, space.declarations))
      # What follows an export refers to it rather than to the import.
      @aliases.reject! { |type, _| type.owner == interface } if @instances.has_key?(interface)
      @instances[interface] = @instance_count
      @instance_count += 1
      index
    end

    # Makes a type of an instance available, and returns its index.
    private def alias_type(type : TypeDef) : UInt32
      @aliases[type] ||= begin
        owner = type.owner.as?(Interface)
        instance = owner.try { |interface| @instances[interface]? }
        raise ResolutionError.new("type `#{type.name}` is used before the interface that it belongs to") unless instance
        @space.type(Syntax::ExportAlias.new(Syntax::Sort::Type, instance, type.name))
      end
    end
  end
end
