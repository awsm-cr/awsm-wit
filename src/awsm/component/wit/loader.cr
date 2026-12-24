module Awsm::Component::WIT
  # Parses and resolves a single text, which must name its package and contain
  # all packages that it refers to.
  #
  # Definitions gated by `@unstable` are left out unless `features` has their
  # feature; nil enables all. Raises a `WIT::Error` for invalid text.
  def self.parse(text : String, name : String = "input.wit", features : Enumerable(String)? = [] of String) : Resolution
    resolve([Parser.parse(text, name)], name, [] of Array(AST::File), features)
  end

  # Loads a package from a file, or from the `*.wit` files in a directory.
  #
  # The dependencies of a directory are the files and directories in its `deps`
  # directory. `dependencies` are further files and directories with a package
  # each. Dependencies in the form of a component binary are not supported and
  # raise `ResolutionError`.
  def self.load(path : String | Path, dependencies : Enumerable(String | Path) = [] of String, features : Enumerable(String)? = [] of String) : Resolution
    path = Path[path]
    others = dependencies.map { |dependency| read(Path[dependency]) }.to_a
    directory = path / "deps"
    if File.directory?(directory)
      Dir.children(directory).sort!.each do |name|
        dependency = directory / name
        if name.ends_with?(".wasm") || name.ends_with?(".wat")
          raise ResolutionError.new("#{dependency}: packages in binary form are not supported")
        end
        others << read(dependency) if File.directory?(dependency) || name.ends_with?(".wit")
      end
    end
    resolve(read(path), path.to_s, others, features)
  end

  private def self.read(path : Path) : Array(AST::File)
    files = File.directory?(path) ? Dir.children(path).select(&.ends_with?(".wit")).sort!.map { |name| path / name } : [path]
    files.select { |file| File.file?(file) }.map { |file| Parser.parse(File.read(file), file.to_s) }
  end

  private def self.resolve(files : Array(AST::File), name : String, dependencies : Array(Array(AST::File)), features : Enumerable(String)?) : Resolution
    packages = PackageSet.new
    dependencies.each { |dependency| packages.add(dependency, "a dependency of #{name}", required: false) }
    root = packages.add(files, name).not_nil!
    Resolver.new(packages, features.try(&.to_set)).resolve(root)
  end
end
