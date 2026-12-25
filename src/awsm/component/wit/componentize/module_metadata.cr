module Awsm::Component::WIT
  # :nodoc:
  # The custom sections by which a core module says for which world it was
  # written, as [`wit-component`](https://github.com/bytecodealliance/wasm-tools/tree/main/crates/wit-component)
  # defines them.
  module ModuleMetadata
    # How the names of the sections start; the rest is arbitrary.
    SECTION = "component-type"

    # The section within the metadata that has a version and the string encoding.
    private ENCODING = "wit-component-encoding"
    private VERSION  = 4_u8

    # What a module says about one world.
    record Entry, world : World, string_encoding : Component::AST::StringEncoding

    # The content of a section for the world. Strings are in UTF-8.
    def self.encode(world : World) : Bytes
      component = Component::AST::Component.new
      component << Component::AST::CustomSection.new(ENCODING, Bytes[VERSION, Component::AST::StringEncoding::UTF8.value])
      Encoder.component(world).definitions.each { |definition| component << definition }
      Component::Binary::Encoder.encode(component)
    end

    def self.section?(name : String) : Bool
      name.starts_with?(SECTION)
    end

    def self.decode(bytes : Bytes) : Entry
      component = Component::Binary::Parser.parse(bytes)
      section = component.definitions.compact_map(&.as?(Component::AST::CustomSection)).find(&.name.== ENCODING)
      unless section && section.data.size == 2 && section.data[0] == VERSION
        raise ComponentizeError.new("the module has metadata of an unknown version")
      end
      encoding = Component::AST::StringEncoding.from_value?(section.data[1]) || raise ComponentizeError.new("the module has an unknown string encoding")
      worlds = Decoder.decode(component).root.worlds
      raise ComponentizeError.new("the module's metadata does not have exactly one world") unless worlds.size == 1
      Entry.new(worlds.first_value, encoding)
    end
  end
end
