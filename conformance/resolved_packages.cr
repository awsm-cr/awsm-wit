require "json"

# Brings the JSON that wasm-tools has for resolved packages into the form that
# wit_runner.cr answers with.
class ResolvedPackages
  # What *json*, an output of `wasm-tools component wit --json`, says about packages.
  def self.packages(json : JSON::Any) : JSON::Any
    new(json).packages
  end

  @interfaces : Array(JSON::Any)
  # Of each interface. Those without a name are called `inline`.
  @names : Array(String)

  private def initialize(@data : JSON::Any)
    @interfaces = @data["interfaces"].as_a
    @names = @interfaces.map { |interface| interface["name"].as_s? ? member(interface) : "inline" }
  end

  def packages : JSON::Any
    any(@data["packages"].as_a.to_h do |package|
      {package["name"].as_s, any({
        "docs"       => docs(package),
        "interfaces" => each(package["interfaces"]) { |index| interface(index.as_i) },
        "worlds"     => each(package["worlds"]) { |index| world(@data["worlds"][index.as_i]) },
      })}
    end)
  end

  private def world(world : JSON::Any) : JSON::Any
    any(metadata(world).merge({"imports" => items(world["imports"]), "exports" => items(world["exports"])}))
  end

  private def items(items : JSON::Any) : JSON::Any
    any(items.as_h.to_h do |key, item|
      # Interfaces are listed by number, functions and types by name.
      index = key.lchop?("interface-").try(&.to_i?)
      {index ? @names[index] : key, item(item)}
    end)
  end

  private def item(item : JSON::Any) : JSON::Any
    form, content = item.as_h.first
    case form
    when "function" then function(content)
    when "type"     then definition(content.as_i)
    else
      index = content["id"].as_i
      named = @interfaces[index]["name"].as_s?
      any(metadata(content).merge({"interface" => named ? any(@names[index]) : interface(index)}))
    end
  end

  private def interface(index : Int32) : JSON::Any
    interface = @interfaces[index]
    any(metadata(interface).merge({
      "types"     => each(interface["types"]) { |type| definition(type.as_i) },
      "functions" => each(interface["functions"]) { |function| function(function) },
    }))
  end

  private def function(function : JSON::Any) : JSON::Any
    kind, resource = function["kind"].as_s?, nil
    kind, resource = function["kind"].as_h.first unless kind
    any(metadata(function).merge({
      "kind"     => any(kind(kind)),
      "resource" => type(resource),
      "params"   => any(function["params"].as_a.map { |param| any([param["name"], type(param["type"])]) }),
      "result"   => type(function["result"]?),
    }))
  end

  # Such as `method-async` for `async-method`, and `freestanding-get` for `getter`.
  private def kind(kind : String) : String
    words = kind.split('-')
    words.unshift("freestanding") if words.in?(["getter"], ["setter"])
    async = words.delete("async")
    words.insert(1, "async") if async
    words.map { |word| {"getter" => "get", "setter" => "set"}.fetch(word, word) }.join('-')
  end

  private def definition(index : Int32) : JSON::Any
    type = @data["types"][index]
    kind = type["kind"]
    any(metadata(type).merge({"definition" => kind.as_s? ? kind : structure(kind)}))
  end

  # A reference to a type: the name of a primitive one, or a number.
  private def type(reference : JSON::Any?) : JSON::Any
    return reference || any(nil) unless index = reference.try(&.as_i?)
    type = @data["types"][index]
    return structure(type["kind"]) unless type["name"].as_s?
    interface = type["owner"]["interface"]?
    owner = interface ? @names[interface.as_i] : member(@data["worlds"][type["owner"]["world"].as_i])
    any([any("name"), any(owner), type["name"]])
  end

  private def structure(kind : JSON::Any) : JSON::Any
    form, content = kind.as_h.first
    return type(content) if form == "type"
    form, content = content.as_h.first if form == "handle"
    parts = case form
            when "list"              then [type(content), any(nil)]
            when "fixed-length-list" then [type(content[0]), content[1]]
            when "map"               then content.as_a.map { |part| type(part) }
            when "result"            then [type(content["ok"]), type(content["err"])]
            when "tuple"             then content["types"].as_a.map { |part| type(part) }
            when "own", "borrow", "option", "stream", "future"
              [type(content)]
            else # Has members, whatever they are called.
              content.as_h.first_value.as_a.map { |member| any([member["name"], docs(member), type(member["type"]?)]) }
            end
    any([any(form.lchop("fixed-length-"))] + parts)
  end

  private def metadata(item : JSON::Any) : Hash(String, JSON::Any)
    stability = item["stability"]?.try(&.as_h?)
    level = stability.try { |stability| stability["stable"]? || stability["unstable"]? }
    level = level.try(&.as_h?) || {} of String => JSON::Any
    {
      "docs"        => docs(item),
      "since"       => level["since"]? || any(nil),
      "unstable"    => level["feature"]? || any(nil),
      "deprecated"  => level["deprecated"]? || any(nil),
      "external_id" => item["external_id"]? || any(nil),
    }
  end

  private def docs(item : JSON::Any) : JSON::Any
    item["docs"]?.try(&.as_h?).try(&.["contents"]?) || any(nil)
  end

  # The name of something in a package, such as `wasi:io/streams@0.2.0`.
  private def member(item : JSON::Any) : String
    path, at, version = @data["packages"][item["package"].as_i]["name"].as_s.partition('@')
    "#{path}/#{item["name"]}#{at}#{version}"
  end

  private def each(items : JSON::Any, & : JSON::Any -> JSON::Any) : JSON::Any
    any(items.as_h.transform_values { |item| yield item })
  end

  private def any(value) : JSON::Any
    JSON::Any.new(value)
  end
end

module Difference
  # Describes the first difference between two values. Nil if they are equal.
  def self.find(actual : JSON::Any, expected : JSON::Any, path : String = "") : String?
    return if actual == expected
    if (left = actual.as_h?) && (right = expected.as_h?)
      right.each_key { |key| return "#{path}/#{key}: missing" unless left.has_key?(key) }
      left.each do |key, value|
        return "#{path}/#{key}: unexpected" unless other = right[key]?
        find(value, other, "#{path}/#{key}").try { |difference| return difference }
      end
    end
    "#{path}: #{actual.to_json[0, 200]} instead of #{expected.to_json[0, 200]}"
  end
end
