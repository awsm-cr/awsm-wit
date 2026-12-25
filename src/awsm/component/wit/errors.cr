module Awsm::Component::WIT
  # A problem in WIT text. The message starts with where it is.
  abstract class Error < ::Awsm::Error::Base
    # Where the problem is, if it is in one place.
    getter location : Location?

    def initialize(message : String, @location : Location? = nil)
      super(@location ? "#{@location}: #{message}" : message)
    end
  end

  # The text is not well-formed WIT.
  class ParseError < Error
  end

  # The text is well-formed but does not describe valid packages.
  class ResolutionError < Error
  end

  # A core module cannot be made into a component, since it does not fit the world
  # that it was written for.
  class ComponentizeError < Error
  end

  # A place in a text, with lines and columns counted from 1.
  record Location, source : String, line : Int32, column : Int32 do
    def to_s(io : IO) : Nil
      io << source << ':' << line << ':' << column
    end
  end
end
