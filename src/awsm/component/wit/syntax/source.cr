module Awsm::Component::WIT
  # :nodoc:
  # A named text.
  class Source
    getter name : String
    getter text : String

    def initialize(@name : String, @text : String)
    end

    def location(offset : Int32) : Location
      before = @text.byte_slice(0, offset)
      line_start = before.rindex('\n').try(&.succ) || 0
      Location.new(@name, before.count('\n') + 1, before.size - line_start + 1)
    end
  end

  # :nodoc:
  # A byte offset in a text.
  record Position, source : Source, offset : Int32 do
    def location : Location
      @source.location(@offset)
    end
  end
end
