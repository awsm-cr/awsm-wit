module Awsm::Component::WIT
  # Names that must be unique even if case and hyphens are ignored.
  #
  # :nodoc:
  class UniqueNames
    @names = {} of String => String

    # `what` describes the names in error messages.
    def initialize(@what : String)
    end

    def add(name : String, position : Position? = nil) : Nil
      canonical = Names.parse(name).try(&.canonical) || name
      if previous = @names[canonical]?
        raise ResolutionError.new("#{@what} `#{name}` conflicts with the previous `#{previous}`", position.try(&.location))
      end
      @names[canonical] = name
    end

    def add(name : AST::Identifier) : Nil
      add(name.name, name.position)
    end
  end

  # Rules for the functions of an interface, or the imports or exports of a
  # world, taken together.
  #
  # :nodoc:
  module Accessors
    # Checks that every setter has a getter.
    def self.check(names : Enumerable(String), present : Hash(String, _)) : Nil
      names.each do |name|
        next unless name.includes?("[set]")
        getter = name.sub("[set]", "[get]")
        raise ResolutionError.new("setter `#{name}` has no getter `#{getter}`") unless present.has_key?(getter)
      end
    end
  end
end
