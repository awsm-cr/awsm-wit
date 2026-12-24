module Awsm::Component::WIT
  # Adds what one world contains to another.
  #
  # :nodoc:
  class Inclusion
    @renames : Hash(String, String)

    def initialize(@world : World, @included : World, @include : AST::Include)
      @renames = @include.names.to_h { |name, other| {name.name, other.name} }
      # The included world's types, by their copies in this one.
      @types = {} of TypeDef => TypeDef
      @used = Set(String).new
    end

    def apply : Nil
      add(@included.imports, @world.imports, "import")
      add(@included.exports, @world.exports, "export")
      @include.names.each do |name, _|
        fail("world `#{@included.name}` has no import or export `#{name}` that could be renamed", name) unless @used.includes?(name.name)
      end
    end

    private def fail(message : String, name : AST::Identifier = @include.path.name) : NoReturn
      raise ResolutionError.new(message, name.position.location)
    end

    private def rename(name : String) : String
      other = @renames[name]? || return name
      @used << name
      other
    end

    private def add(items : Hash(String, World::Item), target : Hash(String, World::Item), what : String) : Nil
      # Functions refer to types.
      types, others = items.partition { |_, item| item.is_a?(TypeDef) }
      {types, others}.each &.each do |key, item|
        case item
        in TypeDef
          name = rename(item.name)
          copy = TypeDef.new(name, item.metadata, @world, TypeWalk.replace_in(item.definition, @types))
          @types[item] = copy
          insert(target, name, copy, what)
        in Function
          label = item.label
          copy = item.with(label && item.resource.nil? ? rename(label) : label, @types)
          insert(target, copy.name, copy, what)
        in InterfaceItem
          next insert(target, rename(key), item, what) unless key == item.interface.id
          target[key] = merge(target.fetch(key, item).as(InterfaceItem), item)
        end
      end
    end

    private def insert(target : Hash(String, World::Item), name : String, item : World::Item, what : String) : Nil
      fail("#{what} `#{name}` exists already") if target.has_key?(name)
      target[name] = item
    end

    # What the versions of another package promise says nothing about this one.
    private def merge(item : InterfaceItem, included : InterfaceItem) : InterfaceItem
      own, other = item.metadata, included.metadata
      if other.since && @world.package != @included.package
        return with_gates(item, Metadata.new)
      end
      gates, other_gates = {own, other}.map { |metadata| {metadata.since, metadata.unstable, metadata.deprecated} }
      return item if gates == other_gates || !other.gated?
      return with_gates(item, other) unless own.gated?
      fail("`#{item.interface.id}` has different feature gates in world `#{@included.name}`")
    end

    private def with_gates(item : InterfaceItem, gates : Metadata) : InterfaceItem
      metadata = item.metadata.copy_with(since: gates.since, unstable: gates.unstable, deprecated: gates.deprecated)
      InterfaceItem.new(item.interface, metadata)
    end
  end
end
