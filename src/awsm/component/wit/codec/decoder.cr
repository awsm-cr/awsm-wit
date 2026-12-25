module Awsm::Component::WIT
  # Reads packages from components.
  #
  # ```
  # resolution = Awsm::Component::WIT::Decoder.decode(File.read("app.wasm").to_slice)
  # puts Awsm::Component::WIT::Printer.print(resolution)
  # ```
  class Decoder
    # Decodes a component in the binary format.
    #
    # If it is an encoded package, that becomes the root of the result.
    # Otherwise the root is a package `root:component` with a world `root` that
    # has the imports and exports of the component.
    #
    # Raises an `Awsm::Error::Base` if the component is malformed, invalid, or
    # uses something that WIT cannot express.
    def self.decode(bytes : Bytes) : Resolution
      decode(Component::Binary::Parser.parse(bytes))
    end

    # :ditto:
    def self.decode(component : Component::AST::Component) : Resolution
      info = Component::Validator.validate(component)
      section = component.definitions.find { |definition| definition.is_a?(Component::AST::CustomSection) && definition.name == PackageDocs::SECTION }
      docs = section.is_a?(Component::AST::CustomSection) ? PackageDocs::Entry.decode(section.data) : PackageDocs::Entry.new
      new(docs).resolution(info.type)
    end

    # The package that the component is or belongs to.
    @root : Package?

    # Packages that are only known by what others import from them.
    @foreign = {} of PackageName => Package

    # Interfaces of the root package by their full names.
    @own = {} of String => Interface

    @types = TypeDecoder.new

    protected def initialize(@docs : PackageDocs::Entry)
    end

    private def fail(message : String) : NoReturn
      raise ResolutionError.new("this component cannot be expressed in WIT: #{message}")
    end

    protected def resolution(type : Types::ComponentType) : Resolution
      if package?(type)
        type.exports.each { |name, entity| decode_export(name, entity.as(Types::TypeEntity).type.as(Types::ComponentType)) }
      else
        root = define(PackageName.new("root", "component"))
        root.worlds["root"] = world("root", root, type)
      end
      root = @root.not_nil!
      packages = @foreign.dup
      # A world that was encoded alone refers to interfaces of its own package.
      packages.delete(root.name).try &.interfaces.each do |name, interface|
        fail("`#{interface.id}` is used before it is defined") if root.interfaces.has_key?(name)
        root.interfaces[name] = interface
      end
      packages[root.name] = root
      Resolution.new(sort(packages), root)
    end

    # Whether the component is an encoded package rather than an actual component.
    private def package?(type : Types::ComponentType) : Bool
      return false unless type.imports.empty? && !type.exports.empty?
      return false unless type.exports.each_value.all? { |entity| entity.is_a?(Types::TypeEntity) && entity.type.is_a?(Types::ComponentType) }
      name = Names.parse(type.exports.first_key)
      name.is_a?(Names::PlainName) ? !name.annotated? : legacy?(name)
    end

    # Packages used to be a single type named like an interface `wit`.
    private def legacy?(name : Names::Name?) : Bool
      name.is_a?(Names::InterfaceName) && name.path.ends_with?("/wit")
    end

    private def decode_export(name : String, type : Types::ComponentType) : Nil
      type.imports.each { |key, entity| use(key, type.import_names[key]?, instance(key, entity)) }
      legacy = legacy?(Names.parse(name))
      define(package_name(name, nil)[0]) if legacy
      fail("the type `#{name}` does not have exactly one export") unless legacy || type.exports.size == 1
      type.exports.each do |key, entity|
        package, member = package_name(key, type.export_names[key]?)
        root = define(package)
        fail("`#{package.member(member)}` is defined twice") if root.interfaces.has_key?(member) || root.worlds.has_key?(member)
        case entity
        when Types::ComponentType
          root.worlds[member] = world(member, root, entity)
        when Types::InstanceType
          interface = Interface.new(member, package, @docs["interfaces", member].metadata)
          fill(interface, entity, @docs["interfaces", member])
          root.interfaces[member] = @own[interface.id.not_nil!] = interface
        else fail("`#{key}` is neither an interface nor a world")
        end
      end
    end

    # The root package, which must have the given name.
    private def define(name : PackageName) : Package
      root = @root ||= Package.new(name, @docs.docs)
      fail("it has interfaces and worlds of both `#{root.name}` and `#{name}`") unless root.name == name
      root
    end

    # Splits the name of an interface or world.
    private def package_name(text : String, name : Component::AST::ExternName?) : {PackageName, String}
      parsed = Names.parse(text).as?(Names::InterfaceName) || fail("`#{text}` is not a full name")
      path, _, member = parsed.path.rpartition('/')
      namespace, _, package = path.partition(':')
      version = parsed.version.try { |version| "#{version}#{name.try(&.version_suffix)}" }
      fail("`#{text}` does not have a full version") if version && !Semver.valid?(version)
      {PackageName.new(namespace, package, version), member}
    end

    private def instance(name : String, entity : Types::Entity) : Types::InstanceType
      entity.as?(Types::InstanceType) || fail("`#{name}` is not an instance")
    end

    private def world(name : String, package : Package, type : Types::ComponentType) : World
      docs = @docs["worlds", name]
      world = World.new(name, package.name, docs.metadata)
      type.imports.each do |key, entity|
        full_name = type.import_names[key]?
        case entity
        when Types::TypeEntity
          world.imports[key] = @types.define(key, entity.type, world, docs["types", key], full_name.try(&.external_id))
        when Types::FuncType
          world.imports[key] = function(key, entity, world, docs["funcs", key], full_name)
        when Types::InstanceType
          name, item = item(key, entity, package, docs, "interfaces", "interface_import", full_name)
          world.imports[name] = item
        else fail("import `#{key}` is not an instance, function or type")
        end
      end
      type.exports.each do |key, entity|
        full_name = type.export_names[key]?
        case entity
        when Types::FuncType
          world.exports[key] = function(key, entity, world, docs["func_exports", key], full_name)
        when Types::InstanceType
          name, item = item(key, entity, package, docs, "interface_exports", "interface_export", full_name)
          world.exports[name] = item
        else fail("export `#{key}` is not an instance or function")
        end
      end
      world
    end

    private def item(key : String, type : Types::InstanceType, package : Package, docs : PackageDocs::Entry, inline : String, prefix : String, full_name : Component::AST::ExternName?) : {String, InterfaceItem}
      external_id = full_name.try(&.external_id)
      if implements = full_name.try(&.implements)
        return {key, InterfaceItem.new(use(implements, full_name, type), docs.item(prefix, key, external_id))}
      end
      if Names.parse(key).is_a?(Names::InterfaceName)
        interface = use(key, full_name, type)
        id = interface.id.not_nil!
        return {id, InterfaceItem.new(interface, docs.item(prefix, id, external_id))}
      end
      docs = docs[inline, key]
      metadata = docs.metadata
      interface = Interface.new(nil, package.name, metadata)
      fill(interface, type, docs)
      {key, InterfaceItem.new(interface, metadata.copy_with(docs: nil, external_id: external_id))}
    end

    private def function(name : String, type : Types::FuncType, owner : Interface | World, docs : PackageDocs::Entry, full_name : Component::AST::ExternName?) : Function
      @types.function(name, type, owner, docs.metadata(full_name.try(&.external_id)))
    end

    # Decodes the content of an interface.
    private def fill(interface : Interface, type : Types::InstanceType, docs : PackageDocs::Entry) : Nil
      type.exports.each { |name, entity| add(interface, name, entity, type.export_names[name]?, docs) }
    end

    private def add(interface : Interface, name : String, entity : Types::Entity, full_name : Component::AST::ExternName?, docs : PackageDocs::Entry = PackageDocs::Entry.new) : Nil
      case entity
      when Types::TypeEntity
        interface.types[name] = @types.define(name, entity.type, interface, docs["types", name], full_name.try(&.external_id))
      when Types::FuncType
        interface.functions[name] = function(name, entity, interface, docs["funcs", name], full_name)
      else fail("`#{name}` in interface `#{interface.id}` is not a type or function")
      end
    end

    # Finds the interface that an instance type stands for, of which the type may
    # tell only a part, and adds what was not known about it.
    private def use(name : String, full_name : Component::AST::ExternName?, type : Types::InstanceType) : Interface
      package, member = package_name(name, full_name)
      own = @own[package.member(member)]?
      interface = own || foreign(package, member)
      type.exports.each do |key, entity|
        if entity.is_a?(Types::TypeEntity) && (known = interface.types[key]?)
          @types.identify(entity.type, known, interface)
        elsif !interface.functions.has_key?(key)
          fail("interface `#{interface.id}` has no `#{key}`") if own
          add(interface, key, entity, type.export_names[key]?)
        end
      end
      interface
    end

    private def foreign(name : PackageName, member : String) : Interface
      package = @foreign[name] ||= Package.new(name, nil)
      package.interfaces[member] ||= Interface.new(member, name, Metadata.new)
    end

    # Orders packages by their dependencies.
    private def sort(packages : Hash(PackageName, Package)) : Hash(PackageName, Package)
      dependencies = ->(package : Package) do
        used = package.interfaces.each_value.flat_map(&.dependencies.each).to_a
        package.worlds.each_value do |world|
          {world.imports, world.exports}.each &.each_value do |item|
            next unless item.is_a?(InterfaceItem)
            used << item.interface
            used.concat(item.interface.dependencies)
          end
        end
        used.map(&.package).uniq!.reject(package.name).map { |name| packages[name] }
      end
      sorted = Ordering.sort(packages.values, dependencies, ->(package : Package) { fail("package `#{package.name}` depends on itself") })
      sorted.to_h { |package| {package.name, package} }
    end
  end
end
