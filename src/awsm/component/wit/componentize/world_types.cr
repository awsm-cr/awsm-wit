module Awsm::Component::WIT
  # :nodoc:
  # The imports of the component that is being made, and the types that its
  # definitions refer to.
  #
  # An interface that is both imported and exported has two sets of types. What
  # an exported interface uses of another one comes from the exported one, if
  # there is one, and from the import otherwise.
  #
  # Of several compatible versions of an interface, only the latest is imported.
  class WorldTypes
    private alias Syntax = Component::AST

    # Items of a world, by the name of an interface; nil for the world itself.
    alias Key = String?

    # What an interface needs to have when it is imported.
    private class Use
      getter functions = Set(String).new
      getter types = Set(String).new
    end

    # The types of an interface of which several modules have a copy, by the first
    # of those.
    private class SharedTypes < TypeSpace
      @first = {} of String => TypeDef

      def initialize(@world_types : WorldTypes, @key : String, interface : Interface, &foreign : TypeDef, TypeSpace -> UInt32)
        super(interface, &foreign)
      end

      protected def own?(type : TypeDef) : Bool
        @world_types.owner_key(type, @key) == @key
      end

      def named(type : TypeDef) : UInt32
        super(own?(type) ? (@first[type.name] ||= type) : type)
      end
    end

    # Imported interfaces by name, and the names of the latest version of each.
    @items = {} of String => InterfaceItem
    @latest = {} of String => String

    @uses = {} of String => Use
    @used_functions = Set(String).new

    # Component instances of imported interfaces, and of exported ones once they
    # exist.
    @imported = {} of String => UInt32
    @exported = {} of String => UInt32
    @functions = {} of {Key, String} => UInt32

    @world_types = {} of String => UInt32
    @aliases = {} of {String, String} => UInt32
    @defined = {} of {String, String} => UInt32
    @destructors = {} of {String, String} => String

    @import_spaces = {} of Key => AssemblyTypes
    @export_spaces = {} of Key => AssemblyTypes
    @world : World

    def initialize(@assembly : Assembly, @worlds : Array(World), @shim : Shim)
      @world = @worlds.first? || raise ComponentizeError.new("the module does not say for which world it was written")
      @interfaces = {} of {Bool, String} => Array(Interface)
      @worlds.each do |world|
        { {world.imports, false}, {world.exports, true} }.each do |items, exported|
          items.each { |key, item| (@interfaces[{exported, key}] ||= [] of Interface) << item.interface if item.is_a?(InterfaceItem) }
        end
        world.imports.each { |key, item| @items[key] ||= item if item.is_a?(InterfaceItem) }
      end
      merge_versions
      @worlds.each &.imports.each_value { |item| use_parts(item.definition, nil, false) if item.is_a?(TypeDef) }
      @worlds.each &.exports.each do |key, item|
        case item
        when Function      then use_signature(item, nil, false)
        when InterfaceItem then use_export(key, item.interface)
        end
      end
    end

    private def merge_versions : Nil
      names = @items.keys.to_h { |key| {key, key} }
      names.each_key do |key|
        latest = Names.find_compatible(names, key) || next
        next if latest == key
        @latest[key] = latest
        @interfaces[{false, latest}].concat(@interfaces[{false, key}])
      end
    end

    private def latest(key : String) : String
      @latest[key]? || key
    end

    # All that an imported interface has in the versions that the modules know, or
    # what an exported one has.
    def members(key : String, exported : Bool) : {Hash(String, Function), Hash(String, TypeDef)}
      functions = {} of String => Function
      types = {} of String => TypeDef
      @interfaces[{exported, exported ? key : latest(key)}].each do |interface|
        interface.functions.each { |name, function| functions[name] ||= function }
        interface.types.each { |name, type| types[name] ||= type }
      end
      {functions, types}
    end

    # Sees to it that a function will be imported.
    def use_function(key : Key, function : Function) : Nil
      key ? use(key).functions << function.name : @used_functions << function.name
      use_signature(function, key, false)
    end

    # Sees to it that the types that a function mentions will be there.
    def use_signature(function : Function, key : Key, exported : Bool) : Nil
      function.each_type { |type| use_type(type, key, exported) }
      # Static functions need not mention it.
      function.resource.try { |resource| use_type(resource, key, exported) }
    end

    def use_type(type : Type, key : Key, exported : Bool) : Nil
      return use_parts(type, key, exported) unless type.is_a?(TypeDef)
      owner = type.owner
      return unless owner.is_a?(Interface)
      owner_key, exported = locate(owner, key, exported)
      return use_parts(type.definition, owner_key, true) if exported
      use_parts(type.definition, owner_key, false) if use(owner_key).types.add?(type.name)
    end

    private def use_parts(definition : Definition, key : Key, exported : Bool) : Nil
      TypeWalk.each_part(definition) { |part| use_type(part, key, exported) }
    end

    private def use_export(key : String, interface : Interface) : Nil
      interface.types.each_value { |type| use_parts(type.definition, key, true) }
      interface.functions.each_value { |function| use_signature(function, key, true) }
    end

    private def use(key : String) : Use
      raise ComponentizeError.new("the world does not import `#{key}`") unless @items.has_key?(key)
      @uses[latest(key)] ||= Use.new
    end

    # Finds the interface that a type comes from, when it is mentioned by the
    # imported or exported interface `key`.
    private def locate(owner : Interface, key : Key, exported : Bool) : {String, Bool}
      key = latest(key) if key && !exported
      return {key, exported} if key && @interfaces[{exported, key}]?.try(&.any? { |interface| interface.id == owner.id })
      id = owner.id || raise ComponentizeError.new("a type belongs to an interface without a name")
      exported && @interfaces.has_key?({true, id}) ? {id, true} : {latest(id), false}
    end

    # The imported interface that a type comes from when `key` mentions it.
    protected def owner_key(type : TypeDef, key : String) : String?
      type.owner.as?(Interface).try { |owner| locate(owner, key, false).first }
    end

    # Adds the imports that are in use.
    def import : Nil
      @worlds.each do |world|
        ScopeEncoder.ordered(world.imports).each do |key, item|
          case item
          in TypeDef       then import_type(item)
          in Function      then import_function(key, item)
          in InterfaceItem then imported(latest(key)) if @uses.has_key?(latest(key))
          end
        end
      end
    end

    private def import_type(type : TypeDef) : Nil
      return if @world_types.has_key?(type.name)
      bound = import_space(nil).index_of(type.definition) unless type.definition.is_a?(ResourceType)
      name = Syntax::ExternName.new(type.name, external_id: type.metadata.external_id)
      @world_types[type.name] = @assembly.add(:type, Syntax::Import.new(name, Syntax::TypeExtern.new(Syntax::TypeBound.new(bound))))
    end

    private def import_function(key : String, function : Function) : Nil
      return if !@used_functions.includes?(key) || @functions.has_key?({nil, key})
      type = Syntax::FuncExtern.new(import_space(nil).function(function))
      @functions[{nil, key}] = @assembly.add(:func, Syntax::Import.new(ScopeEncoder.name(key, function), type))
    end

    # The instance of an imported interface.
    private def imported(key : String) : UInt32
      @imported[key] ||= import_interface(key, @uses[key])
    end

    private def import_interface(key : String, use : Use) : UInt32
      copies = @interfaces[{false, key}]
      space = SharedTypes.new(self, key, copies.first) do |type, inner|
        inner.type(Syntax::OuterAlias.new(Syntax::Sort::Type, 1_u32, named(type, key, false)))
      end
      done = Set(String).new
      copies.each do |interface|
        ScopeEncoder.ordered(interface.functions).each do |name, function|
          next unless use.functions.includes?(name) && done.add?(name)
          function.resource.try { |resource| space.named(resource) }
          extern = Syntax::ExternName.new(name, external_id: function.metadata.external_id)
          space.declarations << Syntax::ExportDecl.new(extern, Syntax::FuncExtern.new(space.function(function)))
        end
      end
      types = members(key, false).last
      use.types.each { |name| space.named(types[name]) }
      type = @assembly.type(Syntax::ScopeTypeDef.new(:instance, space.declarations))
      @assembly.add(:instance, Syntax::Import.new(ScopeEncoder.name(key, @items[key]), Syntax::InstanceExtern.new(type)))
    end

    # The index of an imported function.
    def function(key : Key, name : String) : UInt32
      key = latest(key) if key
      @functions[{key, name}] ||= @assembly.alias(:func, imported(key.not_nil!), name)
    end

    # The types as an imported or exported interface sees them, or as functions of
    # the world do.
    def space(key : Key, exported : Bool) : AssemblyTypes
      return import_space(key) if !exported || key.nil?
      @export_spaces[key] ||= AssemblyTypes.new(@assembly, @interfaces[{true, key}].first) { |type| named(type, key, true) }
    end

    private def import_space(key : Key) : AssemblyTypes
      @import_spaces[key] ||= AssemblyTypes.new(@assembly, @world) { |type| named(type, key, false) }
    end

    # The index of a named type.
    def named(type : TypeDef, key : Key, exported : Bool) : UInt32
      owner = type.owner
      return @world_types[type.name] if owner.is_a?(World)
      owner_key, exported = locate(owner, key, exported)
      place = {owner_key, type.name}
      return exported_type(type, owner_key) if exported
      @aliases[place] ||= @assembly.alias(:type, imported(owner_key), type.name)
    end

    private def exported_type(type : TypeDef, key : String) : UInt32
      place = {key, type.name}
      @defined[place]? || (@defined[place] = begin
        instance = @exported[key]?
        if instance
          @assembly.alias(:type, instance, type.name)
        elsif type.definition.is_a?(ResourceType)
          define_resource(place)
        else
          space(key, true).index_of(type.definition)
        end
      end)
    end

    # Declares which function of the shim destroys an exported resource.
    def destructor(key : String, resource : String, function : String) : Nil
      @destructors[{key, resource}] = function
    end

    private def define_resource(place : {String, String}) : UInt32
      destructor = @destructors[place]?.try { |name| @shim.function(name) }
      @assembly.type(Syntax::ResourceTypeDef.new(::Awsm::Types::ValueType::I32, destructor))
    end

    # Exports an interface with the given functions, which are in the order of the
    # interface.
    def export(key : String, item : InterfaceItem, functions : Array(UInt32)) : Nil
      component, args = InterfaceExport.new(item.interface, key, self).build(functions)
      @assembly << component
      index = @assembly.last_component
      instance = @assembly.add(:instance, Syntax::Instantiate.new(index, args))
      @exported[key] = @assembly.add(:instance, Syntax::Export.new(ScopeEncoder.name(key, item), Syntax::SortIndex.new(Syntax::Sort::Instance, instance), nil))
      # From now on, the types are those of the exported instance.
      @defined.reject! { |(owner, _), _| owner == key }
      @export_spaces.clear
    end
  end

  # :nodoc:
  # Makes a component which exports what it is given as an interface. This is how
  # types get their names, which functions of an exported instance have to use.
  class InterfaceExport
    private alias Syntax = Component::AST

    @assembly = Assembly.new
    @args = [] of Syntax::InstantiateArg
    @imported = {} of TypeDef => UInt32
    @exported = {} of TypeDef => UInt32

    def initialize(@interface : Interface, @key : String, @types : WorldTypes)
    end

    def build(functions : Array(UInt32)) : {Syntax::Component, Array(Syntax::InstantiateArg)}
      imports = AssemblyTypes.new(@assembly, @interface) { |type| import(type) }
      @interface.types.each_value { |type| import(type, imports) if type.definition.is_a?(ResourceType) }
      items = @interface.functions.values
      inner = items.map_with_index do |function, i|
        type = Syntax::FuncExtern.new(imports.function(function))
        name = "import-func-f#{i}"
        @args << Syntax::InstantiateArg.new(name, Syntax::SortIndex.new(Syntax::Sort::Func, functions[i]))
        @assembly.add(:func, Syntax::Import.new(Syntax::ExternName.new(name), type))
      end

      exports = AssemblyTypes.new(@assembly, @interface) { |type| @exported[type]? || import(type) }
      @interface.types.each { |name, type| @exported[type] = export(name, type, exports) }
      ordered = ScopeEncoder.ordered(@interface.functions)
      ordered.each do |name, function|
        extern = Syntax::ExternName.new(name, external_id: function.metadata.external_id)
        target = Syntax::SortIndex.new(Syntax::Sort::Func, inner[items.index!(&.same?(function))])
        @assembly.add(:func, Syntax::Export.new(extern, target, Syntax::FuncExtern.new(exports.function(function))))
      end
      {@assembly.component, @args}
    end

    private def import(type : TypeDef) : UInt32
      @imported[type]? || import(type, AssemblyTypes.new(@assembly, @interface) { |inner| import(inner) })
    end

    private def import(type : TypeDef, space : AssemblyTypes) : UInt32
      bound = space.index_of(type.definition) unless type.definition.is_a?(ResourceType)
      name = "import-type-t#{@args.size}"
      @args << Syntax::InstantiateArg.new(name, Syntax::SortIndex.new(Syntax::Sort::Type, @types.named(type, @key, true)))
      @imported[type] = @assembly.add(:type, Syntax::Import.new(Syntax::ExternName.new(name), Syntax::TypeExtern.new(Syntax::TypeBound.new(bound))))
    end

    private def export(name : String, type : TypeDef, space : AssemblyTypes) : UInt32
      index = type.definition.is_a?(ResourceType) ? @imported[type] : space.index_of(type.definition)
      extern = Syntax::ExternName.new(name, external_id: type.metadata.external_id)
      @assembly.add(:type, Syntax::Export.new(extern, Syntax::SortIndex.new(Syntax::Sort::Type, index), nil))
    end
  end
end
