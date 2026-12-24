module Awsm::Component::WIT
  # Packages whose references to each other are resolved.
  #
  # ```
  # resolution = Awsm::Component::WIT.parse(<<-WIT)
  #   package example:app;
  #   interface log { write: func(line: string); }
  #   world app { import log; export run: func(); }
  #   WIT
  # resolution.world.imports.keys # => ["example:app/log"]
  # resolution.world.exports.keys # => ["run"]
  # ```
  class Resolution
    # All packages by name, each after those that it depends on.
    getter packages : Hash(PackageName, Package)

    # The package that was asked for, as opposed to its dependencies.
    getter root : Package

    # :nodoc:
    def initialize(@packages : Hash(PackageName, Package), @root : Package)
    end

    # Selects a world: by its name in the root package, by a full name such as
    # `wasi:cli/command@0.2.0`, or the only world of the root package.
    #
    # Raises `ResolutionError` if there is none.
    def world(name : String? = nil) : World
      return find_world(name) if name
      return @root.worlds.first_value if @root.worlds.size == 1
      raise ResolutionError.new("package `#{@root.name}` has no world") if @root.worlds.empty?
      raise ResolutionError.new("package `#{@root.name}` has several worlds: #{@root.worlds.keys.join(", ")}")
    end

    private def find_world(name : String) : World
      path, slash, rest = name.partition('/')
      return @root.worlds[name]? || raise(ResolutionError.new("package `#{@root.name}` has no world `#{name}`")) if slash.empty?
      member, at, version = rest.partition('@')
      package = PackageName.parse("#{path}#{at}#{version}")
      package.try { |package| @packages[package]? }.try(&.worlds[member]?) || raise ResolutionError.new("there is no world `#{name}`")
    end
  end
end
