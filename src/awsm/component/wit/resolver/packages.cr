module Awsm::Component::WIT
  # An interface or world that is still to be resolved, or was.
  #
  # :nodoc:
  class Declaration
    getter item : AST::Interface | AST::World
    getter file : FileScope

    # What became of the item; nil before it is resolved and if it is gated by
    # an inactive feature.
    property result : Interface | World | Nil = nil

    def initialize(@item : AST::Interface | AST::World, @file : FileScope)
    end

    def name : AST::Identifier
      @item.name
    end

    # The paths by which the item refers to interfaces and worlds.
    getter paths : Array(AST::Path) do
      paths = [] of AST::Path
      case item = @item
      in AST::Interface then collect(item, paths)
      in AST::World
        item.items.each do |inner|
          case inner
          in AST::Use, AST::Include then paths << inner.path
          in AST::TypeDefinition    then nil
          in AST::Extern
            case extern = inner.item
            in AST::Path      then paths << extern
            in AST::Interface then collect(extern, paths)
            in AST::Function  then nil
            end
          end
        end
      end
      paths
    end

    private def collect(interface : AST::Interface, paths : Array(AST::Path)) : Nil
      interface.items.each { |inner| paths << inner.path if inner.is_a?(AST::Use) }
    end

    def_equals_and_hash object_id
  end

  # The names that `use` introduces in a file or block of a package.
  #
  # :nodoc:
  class FileScope
    getter uses = {} of String => AST::FileUse
  end

  # The unresolved content of a package.
  #
  # :nodoc:
  class PackageSource
    getter name : PackageName
    getter position : Position
    getter docs : String?
    getter declarations = {} of String => Declaration
    getter files = [] of FileScope

    def initialize(@name : PackageName, @position : Position, @docs : String?)
    end

    # Adds the items of a file or block.
    def add(items : Array(AST::PackageItem)) : Nil
      file = FileScope.new
      @files << file
      items.each do |item|
        next if item.is_a?(AST::FileUse)
        name = item.name
        fail("`#{name}` is defined twice", name.position) if @declarations.has_key?(name.name)
        @declarations[name.name] = Declaration.new(item, file)
      end
      items.each do |item|
        next unless item.is_a?(AST::FileUse)
        name = item.local
        fail("`#{name}` is defined twice in this file", name.position) if file.uses.has_key?(name.name) || @declarations[name.name]?.try(&.file.same?(file))
        file.uses[name.name] = item
      end
    end

    private def fail(message : String, position : Position) : NoReturn
      raise ResolutionError.new(message, position.location)
    end

    # The other packages that this one refers to, with a place for each.
    getter dependencies : Hash(PackageName, Position) do
      found = {} of PackageName => Position
      paths = @declarations.each_value.flat_map(&.paths).to_a
      @files.each { |file| file.uses.each_value { |item| paths << item.path } }
      paths.each do |path|
        path.package.try { |package| found.put_if_absent(package, path.name.position) }
      end
      found
    end

    def_equals_and_hash object_id
  end

  # All packages that take part in a resolution.
  #
  # :nodoc:
  class PackageSet
    getter packages = {} of PackageName => PackageSource

    # Adds a package made of the given files, and the packages nested in them.
    # Returns the former, which only needs a name if `required`.
    def add(files : Array(AST::File), what : String, required : Bool = true) : PackageSource?
      declarations = files.compact_map(&.package)
      main = declarations.first?
      if main
        declarations.each do |declaration|
          fail("package `#{declaration.name}` is among the files of package `#{main.name}`", declaration.position) unless declaration.name == main.name
        end
        docs = declarations.compact_map(&.metadata.docs)
        fail("package `#{main.name}` is documented in several files", main.position) if docs.size > 1
        package = define(main.name, main.position, docs.first?)
      elsif required || files.any?(&.items.any? { |item| !item.is_a?(AST::NestedPackage) })
        raise ResolutionError.new("#{what} does not name its package")
      end
      files.each do |file|
        own = [] of AST::PackageItem
        file.items.each do |item|
          case item
          in AST::PackageItem then own << item
          in AST::NestedPackage
            declaration = item.declaration
            define(declaration.name, declaration.position, declaration.metadata.docs).add(item.items)
          end
        end
        package.try(&.add(own))
      end
      package
    end

    private def define(name : PackageName, position : Position, docs : String?) : PackageSource
      fail("package `#{name}` is defined twice", position) if @packages.has_key?(name)
      @packages[name] = PackageSource.new(name, position, docs)
    end

    # The packages in an order in which each comes after its dependencies.
    def sorted : Array(PackageSource)
      Ordering.sort(@packages.values,
        ->(package : PackageSource) { package.dependencies.map { |name, position| @packages[name]? || unknown(name, position) } },
        ->(package : PackageSource) { fail("package `#{package.name}` depends on itself", package.position) })
    end

    private def unknown(name : PackageName, position : Position) : NoReturn
      similar = @packages.keys.select { |known| known.namespace == name.namespace && known.name == name.name }
      hint = similar.empty? ? "" : "; there is #{similar.join(", ") { |known| "`#{known}`" }}"
      fail("package `#{name}` is not known#{hint}", position)
    end

    # The declarations of a package that one of its own refers to.
    #
    # Every name must be known, except for those from other packages: these only
    # matter to what is active.
    def dependencies(declaration : Declaration, package : PackageSource) : Array(Declaration)
      declaration.paths.compact_map do |path|
        next if path.package.try { |other| other != package.name }
        other = find(path, package, declaration.file)
        other if package.declarations[other.name.name]?.same?(other)
      end
    end

    # The declaration that a path in a file of a package refers to.
    def find(path : AST::Path, package : PackageSource, file : FileScope) : Declaration
      if path.package.nil? && (use = file.uses[path.name.name]?)
        path = use.path
      end
      name = path.name
      source = path.package.try { |other| @packages[other]? || unknown(other, name.position) } || package
      source.declarations[name.name]? || fail("package `#{source.name}` has no interface or world `#{name}`", name.position)
    end

    private def fail(message : String, position : Position) : NoReturn
      raise ResolutionError.new(message, position.location)
    end
  end
end
