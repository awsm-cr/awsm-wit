module Awsm::Component::WIT
  # Resolves the references within and between packages.
  #
  # :nodoc:
  class Resolver
    # Bounds what small inputs with many worlds or long chains can expand to.
    MAX_WORLD_ITEMS     = 1_000_000
    MAX_INTERFACE_DEPTH =       500

    @depths = {} of Interface => Int32
    @world_items = 0

    # `features` are the unstable features to enable, or nil to enable all.
    def initialize(@packages : PackageSet, @features : Set(String)?)
    end

    private def fail(message : String, name : AST::Identifier) : NoReturn
      raise ResolutionError.new(message, name.position.location)
    end

    def resolve(root : PackageSource) : Resolution
      resolved = {} of PackageName => Package
      @packages.sorted.each { |source| resolved[source.name] = resolve_package(source) }
      Resolution.new(resolved, resolved[root.name])
    end

    private def resolve_package(source : PackageSource) : Package
      source.files.each(&.uses.each_value { |use| check_file_use(use, source) })
      gates = Gates.new(source.name, @features)
      sorted(source).each { |declaration| resolve_declaration(declaration, source, gates) }
      package = Package.new(source.name, source.docs)
      source.declarations.each do |name, declaration|
        case result = declaration.result
        in Interface then package.interfaces[name] = result
        in World     then package.worlds[name] = result
        in Nil       then nil
        end
      end
      package
    end

    private def check_file_use(use : AST::FileUse, source : PackageSource) : Nil
      # Names of other `use`s do not count here.
      declaration = @packages.find(use.path, source, FileScope.new)
      return if declaration.item.is_a?(AST::Interface) || use.path.package.nil?
      fail("`#{use.path.name}` is a world, not an interface", use.path.name)
    end

    private def sorted(source : PackageSource) : Array(Declaration)
      Ordering.sort(source.declarations.values,
        ->(declaration : Declaration) { @packages.dependencies(declaration, source) },
        ->(declaration : Declaration) { fail("`#{declaration.name}` depends on itself", declaration.name) })
    end

    private def resolve_declaration(declaration : Declaration, source : PackageSource, gates : Gates) : Nil
      item = declaration.item
      unless gates.active?(item.metadata, item.name.position)
        return TypeScope.check_inactive(item.items, gates)
      end
      find = ->(path : AST::Path) { find_interface(path, source, declaration.file) }
      declaration.result = case item
                           in AST::Interface then resolve_interface(item, Interface.new(item.name.name, source.name, item.metadata), gates, find)
                           in AST::World     then resolve_world(item, source, declaration.file, gates, find)
                           end
    end

    private def find_result(path : AST::Path, source : PackageSource, file : FileScope) : Interface | World
      declaration = @packages.find(path, source, file)
      declaration.result || fail("`#{path.name}` belongs to a feature that is not active", path.name)
    end

    private def find_interface(path : AST::Path, source : PackageSource, file : FileScope) : Interface
      find_result(path, source, file).as?(Interface) || fail("`#{path.name}` is a world, not an interface", path.name)
    end

    private def resolve_interface(item : AST::Interface, interface : Interface, gates : Gates, find : AST::Path -> Interface) : Interface
      scope = TypeScope.new(interface, gates, item.items, find)
      interface.types.merge!(scope.types)
      functions = FunctionResolver.new(scope, gates)
      names = UniqueNames.new("name")
      scope.types.each_key { |name| names.add(name, item.name.position) }
      resolved = functions.active(item.items.select(AST::Function)).map { |function| functions.resolve(function) }
      (resolved + functions.methods).each do |function|
        names.add(function.name, item.name.position)
        interface.functions[function.name] = function
      end
      Accessors.check(interface.functions.keys, interface.functions)
      depth = 1 + (interface.dependencies.max_of? { |dependency| @depths[dependency] } || 0)
      fail("interface `#{item.name}` depends on others too deeply", item.name) if depth > MAX_INTERFACE_DEPTH
      @depths[interface] = depth
      interface
    end

    private def resolve_world(item : AST::World, source : PackageSource, file : FileScope, gates : Gates, find : AST::Path -> Interface) : World
      world = World.new(item.name.name, source.name, item.metadata)
      scope = TypeScope.new(world, gates, item.items, find)
      functions = FunctionResolver.new(scope, gates)
      scope.types.each { |name, type| world.imports[name] = type }
      functions.methods.each { |method| world.imports[method.name] = method }

      item.items.each do |inner|
        next unless inner.is_a?(AST::Extern)
        next TypeScope.check_inactive([inner], gates) unless gates.active?(inner.metadata, position(inner))
        name, extern = resolve_extern(inner, source, gates, functions, find)
        add_extern(world, inner, name, extern)
      end
      item.items.each do |inner|
        next unless inner.is_a?(AST::Include) && gates.active?(inner.metadata, inner.path.name.position)
        included = find_result(inner.path, source, file).as?(World) || fail("`#{inner.path.name}` is an interface, not a world", inner.path.name)
        Inclusion.new(world, included, inner).apply
        count(world)
      end
      Elaboration.new(world).apply
      count(world)
      check_names(world.imports, "import", item.name)
      check_names(world.exports, "export", item.name)
      world
    end

    private def count(world : World) : Nil
      @world_items += world.imports.size + world.exports.size
      raise ResolutionError.new("the worlds have more than #{MAX_WORLD_ITEMS} imports and exports") if @world_items > MAX_WORLD_ITEMS
    end

    private def position(extern : AST::Extern) : Position
      name = extern.name || extern.item.as(AST::Path).name
      name.position
    end

    private def resolve_extern(extern : AST::Extern, source : PackageSource, gates : Gates, functions : FunctionResolver, find : AST::Path -> Interface) : {String, World::Item}
      case item = extern.item
      in AST::Function
        function = functions.resolve(item)
        {function.name, function}
      in AST::Path
        interface = find.call(item)
        {extern.name.try(&.name) || interface.id.not_nil!, InterfaceItem.new(interface, extern.metadata)}
      in AST::Interface
        interface = Interface.new(nil, source.name, extern.metadata.copy_with(external_id: nil))
        resolve_interface(item, interface, gates, find)
        {item.name.name, InterfaceItem.new(interface, extern.metadata.copy_with(docs: nil))}
      end
    end

    private def add_extern(world : World, extern : AST::Extern, name : String, item : World::Item) : Nil
      items = extern.export ? world.exports : world.imports
      if items.has_key?(name)
        raise ResolutionError.new("#{extern.export ? "export" : "import"} `#{name}` exists already", position(extern).location)
      end
      items[name] = item
    end

    private def check_names(items : Hash(String, World::Item), what : String, world : AST::Identifier) : Nil
      names = UniqueNames.new(what)
      items.each_key { |name| names.add(name, world.position) }
      Accessors.check(items.keys, items)
    end
  end
end
