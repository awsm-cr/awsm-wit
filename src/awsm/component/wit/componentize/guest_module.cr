module Awsm::Component::WIT
  # :nodoc:
  # A core module that was written for the canonical ABI, with the worlds that it
  # says it was written for.
  class GuestModule
    # What modules export whose tasks need preparation, before anything else runs.
    private TASK_HOOK = "__wasm_task_hook"

    getter bytes : Bytes
    getter module : ::Awsm::AST::Module
    getter worlds : Array(World)
    getter string_encoding : Component::AST::StringEncoding

    @exports : Hash(String, ::Awsm::AST::Export)

    # Reads a module and takes the metadata out of it.
    def self.parse(bytes : Bytes) : self
      mod = ::Awsm::Binary::Parser.parse(bytes)
      sections = mod.custom_sections.select { |section| ModuleMetadata.section?(section.name) }
      entries = sections.map { |section| ModuleMetadata.decode(section.data) }
      encodings = entries.map(&.string_encoding).uniq!
      raise ComponentizeError.new("the module's metadata has different string encodings") if encodings.size > 1
      mod.custom_sections.reject! { |section| ModuleMetadata.section?(section.name) }
      SymbolNames.restore(mod)
      check(mod)
      bytes = ModuleBytes.replace(bytes, mod) { |name| ModuleMetadata.section?(name) }
      new(bytes, mod, entries.map(&.world), encodings.first? || Component::AST::StringEncoding::UTF8)
    end

    # Rejects what other tools support but this one does not.
    private def self.check(mod : ::Awsm::AST::Module) : Nil
      raise ComponentizeError.new("modules with a 64-bit memory are not supported") if ::Awsm::AST::IndexSpaces.new(mod).memories.any?(&.memory64?)
      if mod.exports.any?(&.name.== TASK_HOOK)
        raise ComponentizeError.new("the module exports `#{TASK_HOOK}`: threads are not supported")
      end
      names = mod.imports.map(&.module_name) + mod.exports.map(&.name)
      return unless name = names.find { |name| name.starts_with?("cm32p2") || name.starts_with?("cm64p2") }
      raise ComponentizeError.new("the module uses `#{name}`, a style of names that is not supported")
    end

    def initialize(@bytes : Bytes, @module : ::Awsm::AST::Module, @worlds : Array(World), @string_encoding : Component::AST::StringEncoding)
      @exports = @module.exports.to_h { |export| {export.name, export} }
    end

    def core_module : Component::AST::CoreModule
      Component::AST::CoreModule.new(@bytes, @module)
    end

    def exports?(name : String, kind : ::Awsm::Types::ExternalKind = :function) : Bool
      @exports[name]?.try(&.kind) == kind
    end

    # The imported functions with their types.
    def function_imports : Array({::Awsm::AST::Import, ::Awsm::Types::FuncType})
      @module.imports.compact_map do |import|
        descriptor = import.descriptor
        {import, @module.types.func_type(descriptor.type_idx)} if descriptor.is_a?(::Awsm::AST::Import::FunctionImport)
      end
    end

    # The name of the interface in a world that a core import's module name stands
    # for. That may have another version, as long as it is compatible.
    def import(name : String) : String?
      find(name, @worlds.map(&.imports))
    end

    # :ditto:
    def export(name : String) : String?
      find(name, @worlds.map(&.exports))
    end

    private def find(name : String, scopes : Array(Hash(String, World::Item))) : String?
      candidates = {} of String => String
      scopes.each &.each { |key, item| candidates[key] = key if item.is_a?(InterfaceItem) }
      candidates[name]? || Names.find_compatible(candidates, name)
    end
  end

  # :nodoc:
  # Names of imports and exports that had to differ from those of the canonical
  # ABI.
  #
  # In Crystal the name by which a function is linked is also the one by which it
  # is imported or exported. To keep functions of several interfaces apart, and
  # away from those of the C library, names of imports start with their module and
  # `!`. Exports of interfaces have a prefix in any case, and those of the world
  # itself get `$root#`. As the prefixes end differently, an interface can be
  # both imported and exported.
  module SymbolNames
    ROOT = "$root"

    def self.restore(mod : ::Awsm::AST::Module) : Nil
      mod.imports.map! do |import|
        ::Awsm::AST::Import.new(import.module_name, import.name.lchop("#{import.module_name}!"), import.descriptor)
      end
      mod.exports.map! do |export|
        ::Awsm::AST::Export.new(restore_export(export.name), export.kind, export.index)
      end
    end

    # The root may come after prefixes, as in `cabi_post_$root#run`.
    private def self.restore_export(name : String) : String
      prefix, root, rest = name.partition("#{ROOT}#")
      root.empty? || prefix.includes?('#') ? name : prefix + rest
    end
  end

  # :nodoc:
  # Changes the names in a module without touching anything else, so that
  # debugging information stays correct.
  module ModuleBytes
    # Takes the imports and exports from `mod`, and leaves out the custom sections
    # for whose name the block returns true.
    def self.replace(bytes : Bytes, mod : ::Awsm::AST::Module, & : String -> Bool) : Bytes
      replaced = {::Awsm::AST::SectionKind::Import, ::Awsm::AST::SectionKind::Export}.to_h { |kind| {kind.id, nil.as(Bytes?)} }
      each_section(::Awsm::Binary::Encoder.encode(mod)) { |id, content| replaced[id] = content if replaced.has_key?(id) }
      output = IO::Memory.new(bytes.size)
      output.write(bytes[0, 8])
      each_section(bytes) do |id, content|
        next if id == 0 && yield custom_name(content)
        content = replaced[id]? || content
        output.write_byte(id)
        ::Awsm::LEB128.write_u32(output, content.size.to_u32)
        output.write(content)
      end
      output.to_slice
    end

    # Only for modules that were parsed before.
    private def self.each_section(bytes : Bytes, & : UInt8, Bytes ->) : Nil
      input = IO::Memory.new(bytes)
      input.pos = 8
      while id = input.read_byte
        size = ::Awsm::LEB128.read_u32(input)
        yield id, bytes[input.pos, size]
        input.pos += size
      end
    end

    private def self.custom_name(content : Bytes) : String
      input = IO::Memory.new(content)
      input.read_string(::Awsm::LEB128.read_u32(input))
    end
  end
end
