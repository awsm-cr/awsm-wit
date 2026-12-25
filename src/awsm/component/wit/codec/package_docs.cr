require "json"

module Awsm::Component::WIT
  # The custom section that has what types cannot express: documentation and
  # feature gates.
  #
  # The content is a version number and a JSON object that mirrors the package.
  #
  # :nodoc:
  module PackageDocs
    SECTION = "package-docs"
    VERSION = 1_u8

    alias Entries = Hash(String, JSON::Any)

    def self.encode(package : Package) : Bytes
      io = IO::Memory.new
      io.write_byte(VERSION)
      object({
        "docs"       => text(package.docs),
        "worlds"     => each(package.worlds) { |world| world(world) },
        "interfaces" => each(package.interfaces) { |interface| interface(interface) },
      }).to_json(io)
      io.to_slice
    end

    # An object without the entries that say nothing.
    private def self.object(entries : Hash(String, JSON::Any?)) : JSON::Any
      result = Entries.new
      entries.each { |name, value| result[name] = value if value && value.as_h?.try(&.empty?) != true }
      JSON::Any.new(result)
    end

    private def self.each(items : Hash(String, T), & : T -> JSON::Any?) : JSON::Any forall T
      entries = {} of String => JSON::Any?
      items.each { |name, item| entries[name] = yield item }
      object(entries)
    end

    private def self.text(text : String?) : JSON::Any?
      text.try { |text| JSON::Any.new(text) }
    end

    private def self.stability(metadata : Metadata) : JSON::Any?
      deprecated = text(metadata.deprecated)
      if since = metadata.since
        object({"stable" => object({"since" => text(since), "deprecated" => deprecated})})
      elsif feature = metadata.unstable
        object({"unstable" => object({"feature" => text(feature), "deprecated" => deprecated})})
      end
    end

    private def self.item(metadata : Metadata, more = {} of String => JSON::Any?) : JSON::Any
      entries = {"docs" => text(metadata.docs), "stability" => stability(metadata)} of String => JSON::Any?
      object(entries.merge(more))
    end

    private def self.interface(interface : Interface) : JSON::Any
      item(interface.metadata, {
        "funcs" => each(interface.functions) { |function| item(function.metadata) },
        "types" => each(interface.types) { |type| type(type) },
      } of String => JSON::Any?)
    end

    private def self.type(type : TypeDef) : JSON::Any
      members = case definition = type.definition
                when RecordType  then definition.fields.to_h { |field| {field.name, text(field.docs)} }
                when VariantType then definition.cases.to_h { |item| {item.name, text(item.docs)} }
                when UnionType   then definition.cases.to_h { |item| {item.name, text(item.docs)} }
                when EnumType    then definition.cases.to_h { |label| {label.name, text(label.docs)} }
                when FlagsType   then definition.flags.to_h { |label| {label.name, text(label.docs)} }
                else                  {} of String => JSON::Any?
                end
      item(type.metadata, {"items" => object(members)} of String => JSON::Any?)
    end

    private def self.world(world : World) : JSON::Any
      entries = {} of String => JSON::Any?
      entries["types"] = each(world.imports) { |item| type(item) if item.is_a?(TypeDef) }
      { {world.imports, "interfaces", "funcs", "interface_import"},
       {world.exports, "interface_exports", "func_exports", "interface_export"} }.each do |items, interfaces, functions, prefix|
        entries[interfaces] = each(items) { |item| interface(item.interface) if item.is_a?(InterfaceItem) && item.interface.name.nil? }
        entries[functions] = each(items) { |item| item(item.metadata) if item.is_a?(Function) }
        named = items.select { |_, item| item.is_a?(InterfaceItem) && item.interface.name }
        entries["#{prefix}_stability"] = each(named) { |item| stability(item.metadata) }
        entries["#{prefix}_docs"] = each(named) { |item| text(item.metadata.docs) }
      end
      item(world.metadata, entries)
    end

    # Reads what the section says about one thing, which can be nothing.
    #
    # What does not match the package is ignored, as it has no influence on what
    # the package means.
    struct Entry
      # The content of a `package-docs` section. Raises `ParseError` if it is
      # malformed.
      def self.decode(data : Bytes) : Entry
        raise ParseError.new("unknown version of the `#{SECTION}` section") unless data[0]?.try { |version| version <= VERSION }
        text = String.new(data[1..])
        raise ParseError.new("the `#{SECTION}` section is not valid UTF-8") unless text.valid_encoding?
        new(JSON.parse(text))
      rescue error : JSON::ParseException
        raise ParseError.new("malformed `#{SECTION}` section: #{error.message}")
      end

      def initialize(@json : JSON::Any? = nil)
      end

      # What a group of entries says about a name.
      def [](group : String, name : String) : Entry
        Entry.new(@json.try(&.as_h?).try(&.[group]?).try(&.as_h?).try(&.[name]?))
      end

      def docs : String?
        # Functions without gates can have just their documentation here.
        @json.try { |json| json.as_s? || json.as_h?.try(&.["docs"]?).try(&.as_s?) }
      end

      def metadata(external_id : String? = nil) : Metadata
        gates = @json.try(&.as_h?).try(&.["stability"]?)
        Entry.gates(gates).copy_with(docs: docs, external_id: external_id)
      end

      # What is said about the interface *name* as an import or export.
      def item(prefix : String, name : String, external_id : String?) : Metadata
        entries = @json.try(&.as_h?)
        gates = entries.try(&.["#{prefix}_stability"]?).try(&.as_h?).try(&.[name]?)
        docs = entries.try(&.["#{prefix}_docs"]?).try(&.as_h?).try(&.[name]?).try(&.as_s?)
        Entry.gates(gates).copy_with(docs: docs, external_id: external_id)
      end

      protected def self.gates(json : JSON::Any?) : Metadata
        entries = json.try(&.as_h?) || return Metadata.new
        if stable = entries["stable"]?.try(&.as_h?)
          since = version(stable["since"]?) || raise ParseError.new("`#{SECTION}` section has a gate without a version")
          Metadata.new(since: since, deprecated: version(stable["deprecated"]?))
        elsif unstable = entries["unstable"]?.try(&.as_h?)
          feature = unstable["feature"]?.try(&.as_s?)
          raise ParseError.new("`#{SECTION}` section has an invalid feature") unless feature && Names.label?(feature)
          Metadata.new(unstable: feature, deprecated: version(unstable["deprecated"]?))
        else
          Metadata.new
        end
      end

      private def self.version(json : JSON::Any?) : String?
        return nil unless json && json.raw
        text = json.as_s?
        raise ParseError.new("`#{SECTION}` section has an invalid version") unless text && Semver.valid?(text)
        text
      end
    end
  end
end
