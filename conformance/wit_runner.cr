require "json"
require "../src/awsm-wit"

# Runs jobs given as lines of JSON, `{"path": ..., "features": [...] | null}`,
# and answers each with a line: `{"packages": ...}` or `{"error": ...}`. With
# `{"print": path}` it answers `{"text": ...}`, the file printed again.
#
# See README.md for the form of the packages.
include Awsm::Component::WIT

class Dump
  def initialize(@json : JSON::Builder)
  end

  def packages(resolution : Resolution) : Nil
    object(resolution.packages.map { |name, package| {name.to_s, package} }) do |package|
      @json.object do
        @json.field("docs", package.docs)
        @json.field("interfaces") { object(package.interfaces) { |interface| interface(interface) } }
        @json.field("worlds") do
          object(package.worlds) do |world|
            @json.object do
              metadata(world.metadata)
              @json.field("imports") { object(world.imports) { |item| item(item) } }
              @json.field("exports") { object(world.exports) { |item| item(item) } }
            end
          end
        end
      end
    end
  end

  private def object(entries, &) : Nil
    @json.object { entries.each { |name, value| @json.field(name) { yield value } } }
  end

  private def metadata(metadata : Metadata) : Nil
    @json.field("docs", metadata.docs)
    @json.field("since", metadata.since)
    @json.field("unstable", metadata.unstable)
    @json.field("deprecated", metadata.deprecated)
    @json.field("external_id", metadata.external_id)
  end

  private def item(item : World::Item) : Nil
    case item
    in Function then function(item)
    in TypeDef  then definition(item)
    in InterfaceItem
      @json.object do
        metadata(item.metadata)
        @json.field("interface") { (id = item.interface.id) ? @json.string(id) : interface(item.interface) }
      end
    end
  end

  private def interface(interface : Interface) : Nil
    @json.object do
      metadata(interface.metadata)
      @json.field("types") { object(interface.types) { |type| definition(type) } }
      @json.field("functions") { object(interface.functions) { |function| function(function) } }
    end
  end

  private def function(function : Function) : Nil
    @json.object do
      metadata(function.metadata)
      kind = [function.kind.to_s.downcase]
      kind << "async" if function.async?
      kind << function.accessor.to_s.downcase unless function.accessor.none?
      @json.field("kind", kind.join('-'))
      @json.field("resource") { (resource = function.resource) ? type(resource) : @json.null }
      @json.field("params") { @json.array { function.params.each { |param| @json.array { @json.string(param.name); type(param.type) } } } }
      @json.field("result") { type(function.result) }
    end
  end

  private def definition(type : TypeDef) : Nil
    @json.object do
      metadata(type.metadata)
      @json.field("definition") do
        case definition = type.definition
        in Type         then type(definition)
        in ResourceType then @json.string("resource")
        in RecordType   then form("record") { definition.fields.each { |field| member(field.name, field.docs, field.type) } }
        in VariantType  then form("variant") { definition.cases.each { |item| member(item.name, item.docs, item.type) } }
        in UnionType    then form("union") { definition.cases.each { |item| member(item.name, item.docs, item.type) } }
        in EnumType     then form("enum") { definition.cases.each { |label| member(label.name, label.docs, nil) } }
        in FlagsType    then form("flags") { definition.flags.each { |label| member(label.name, label.docs, nil) } }
        end
      end
    end
  end

  private def member(name : String, docs : String?, type : Type?) : Nil
    @json.array { @json.string(name); @json.scalar(docs); type(type) }
  end

  private def form(name : String, & : ->) : Nil
    @json.array { @json.string(name); yield }
  end

  private def type(type : Nil) : Nil
    @json.null
  end

  private def type(type : Type) : Nil
    case type
    in AST::Primitive then @json.string(type.label)
    in OwnType        then form("own") { type(type.resource) }
    in BorrowType     then form("borrow") { type(type.resource) }
    in ListType       then form("list") { type(type.element); @json.scalar(type.length) }
    in MapType        then form("map") { @json.string(type.key.label); type(type.value) }
    in OptionType     then form("option") { type(type.payload) }
    in ResultType     then form("result") { type(type.ok); type(type.error) }
    in TupleType      then form("tuple") { type.types.each { |item| type(item) } }
    in StreamType     then form("stream") { type(type.element) }
    in FutureType     then form("future") { type(type.element) }
    in TypeDef
      owner = type.owner
      form("name") { @json.string(owner.id || "inline"); @json.string(type.name) }
    end
  end
end

STDIN.each_line do |line|
  job = JSON.parse(line)
  answer = JSON.build do |json|
    json.object do
      if path = job["print"]?.try(&.as_s)
        json.field("text", Printer.print(Parser.parse(File.read(path), path)))
      else
        path = job["path"].as_s
        features = job["features"].as_a?.try(&.map(&.as_s))
        resolution = Awsm::Component::WIT.load(path, features: features)
        if target = job["encode"]?.try(&.as_s)
          bytes = Encoder.encode(resolution.root)
          File.write(target, bytes)
          json.field("decoded") { Dump.new(json).packages(Decoder.decode(bytes)) }
        end
        if target = job["write"]?.try(&.as_s)
          File.write(target, Printer.print(resolution))
        end
        json.field("packages") { Dump.new(json).packages(resolution) }
      end
    end
  end
  puts answer
rescue error : Awsm::Error::Base
  puts({error: error.message}.to_json)
rescue error
  puts({crash: "#{error.class}: #{error.message}"}.to_json)
end
