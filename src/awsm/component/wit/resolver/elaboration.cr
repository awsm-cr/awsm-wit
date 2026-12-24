module Awsm::Component::WIT
  # Adds the interfaces that the imports and exports of a world depend on.
  #
  # An interface that an export uses is exported too if the world says so, and
  # else imported. It cannot be both for the same export.
  #
  # :nodoc:
  class Elaboration
    # Interfaces that had to be imported for the sake of an export.
    @required = Set(Interface).new

    def initialize(@world : World)
      @imports = {} of String => World::Item
      @exports = {} of String => World::Item
    end

    def apply : Nil
      interfaces, others = @world.imports.partition { |_, item| item.is_a?(InterfaceItem) }
      interfaces.each do |key, item|
        import(key, item.as(InterfaceItem))
      end
      others.each do |key, item|
        if item.is_a?(TypeDef) && (used = item.definition).is_a?(TypeDef) && (owner = used.owner).is_a?(Interface)
          import(owner.id.not_nil!, implied(owner, item.metadata, nil))
        end
      end
      functions, interfaces = @world.exports.partition { |_, item| item.is_a?(Function) }
      functions.each { |key, item| @exports[key] = item }
      interfaces.each do |key, item|
        next if export(key, item.as(InterfaceItem))
        raise ResolutionError.new("export `#{key}` of world `#{@world.name}` uses an interface that is both imported and exported")
      end
      # Functions refer to types and types to interfaces.
      types, functions = others.partition { |_, item| item.is_a?(TypeDef) }
      @world.imports.clear.merge!(@imports)
      {types, functions}.each { |items| items.each { |key, item| @world.imports[key] = item } }
      @world.exports.clear.merge!(@exports)
    end

    # What an item with the metadata has the world import or export. This also
    # stands for what the world says about the interface further down.
    private def implied(interface : Interface, metadata : Metadata, external_id : String?) : InterfaceItem
      InterfaceItem.new(interface, metadata.copy_with(docs: nil, external_id: external_id))
    end

    private def import(key : String, item : InterfaceItem) : Nil
      return if @imports.has_key?(key)
      item.interface.dependencies.each { |dependency| import(dependency.id.not_nil!, implied(dependency, item.metadata, nil)) }
      @imports[key] = item
    end

    # Returns whether that is possible.
    private def export(key : String, item : InterfaceItem) : Bool
      return true if @exports.has_key?(key)
      possible = item.interface.dependencies.all? do |dependency|
        name = dependency.id.not_nil!
        other = implied(dependency, item.metadata, item.metadata.external_id)
        @world.exports.has_key?(name) ? export(name, other) : require_import(name, other)
      end
      return false unless possible && !(key == item.interface.id && @required.includes?(item.interface))
      @exports[key] = item
      true
    end

    private def require_import(name : String, item : InterfaceItem) : Bool
      interface = item.interface
      return false if @exports.has_key?(name)
      return true if @required.includes?(interface)
      possible = interface.dependencies.all? do |dependency|
        require_import(dependency.id.not_nil!, implied(dependency, item.metadata, item.metadata.external_id))
      end
      return false unless possible
      @required << interface
      @imports.put_if_absent(name, item)
      true
    end
  end
end
