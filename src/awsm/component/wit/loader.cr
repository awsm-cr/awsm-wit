module Awsm::Component::WIT
  # Parses and resolves a single text, which must name its package and contain
  # all packages that it refers to.
  #
  # Definitions gated by `@unstable` are left out unless `features` has their
  # feature; nil enables all. Raises a `WIT::Error` for invalid text.
  def self.parse(text : String, name : String = "input.wit", features : Enumerable(String)? = [] of String) : Resolution
    packages = PackageSet.new
    root = packages.add([Parser.parse(text, name)], name).not_nil!
    Resolver.new(packages, features.try(&.to_set)).resolve(root)
  end

  # Loads a package from a file, or from the `*.wit` files in a directory.
  #
  # The dependencies of a directory are the files and directories in its `deps`
  # directory. `dependencies` are further files and directories with a package
  # each. `features` selects definitions as in `.parse`.
  #
  # Files named `*.wasm` and `*.wat` are read as components by `Decoder`. When
  # `path` is one, the result is what the component says; the other parameters
  # do not matter then.
  #
  # Raises an `Awsm::Error::Base` for invalid input.
  def self.load(path : String | Path, dependencies : Enumerable(String | Path) = [] of String, features : Enumerable(String)? = [] of String) : Resolution
    Loader.new(features).load(Path[path], dependencies.map { |dependency| Path[dependency] }.to_a)
  end

  # Finds the files that packages are made of.
  #
  # :nodoc:
  class Loader
    private COMPONENTS = {".wasm", ".wat"}

    @packages = PackageSet.new

    # What components tell of packages that they only refer to.
    @referenced = {} of PackageName => Package

    def initialize(@features : Enumerable(String)?)
    end

    def load(path : Path, dependencies : Array(Path)) : Resolution
      return component(path) if component?(path)
      dependencies.each { |dependency| add(dependency) }
      directory = path / "deps"
      if File.directory?(directory)
        Dir.children(directory).sort!.each do |name|
          dependency = directory / name
          add(dependency) if File.directory?(dependency) || name.ends_with?(".wit") || component?(dependency)
        end
      end
      root = @packages.add(files(path), path.to_s).not_nil!
      # Packages that are there themselves say more.
      @referenced.reject! { |name, _| @packages.packages.has_key?(name) }
      @referenced.each_value { |package| @packages.add([SyntaxBuilder.file(package, "a reference to #{package.name}")], package.name.to_s) }
      Resolver.new(@packages, @features.try(&.to_set)).resolve(root)
    end

    private def component?(path : Path) : Bool
      COMPONENTS.includes?(path.extension) && !File.directory?(path)
    end

    private def component(path : Path) : Resolution
      return Decoder.decode(File.read(path).to_slice) if path.extension == ".wasm"
      Decoder.decode(Component::Text::Parser.parse(File.read(path), path.to_s))
    end

    private def files(path : Path) : Array(AST::File)
      files = File.directory?(path) ? Dir.children(path).select(&.ends_with?(".wit")).sort!.map { |name| path / name } : [path]
      files.select { |file| File.file?(file) }.map { |file| Parser.parse(File.read(file), file.to_s) }
    end

    private def add(path : Path) : Nil
      return @packages.add(files(path), "dependency #{path}", required: false) unless component?(path)
      resolution = component(path)
      @packages.add([SyntaxBuilder.file(resolution.root, path.to_s)], path.to_s)
      resolution.packages.each_value { |package| refer(package) unless package.same?(resolution.root) }
    end

    # Components mention only what they use of others, so several complete the
    # picture.
    private def refer(package : Package) : Nil
      known = @referenced[package.name]? || return @referenced[package.name] = package
      package.interfaces.each do |name, interface|
        other = known.interfaces[name]? || next known.interfaces[name] = interface
        interface.types.each { |type_name, type| other.types.put_if_absent(type_name, type) }
        interface.functions.each { |function_name, function| other.functions.put_if_absent(function_name, function) }
      end
    end
  end
end
