require "../../../spec_helper"

private PACKAGE = <<-WIT
  /// Docs of the package.
  package a:b@1.0.0;

  /// Docs of the interface.
  @since(version = 1.0.0)
  interface types {
    /// Docs of the record.
    record point {
      /// Docs of the field.
      x: u32,
    }
    variant shape {
      circle(f32),
      dot(point),
      /// Docs of the case.
      empty,
    }
    enum color {
      red,
    }
    flags permissions {
      /// Docs of the flag.
      read,
    }
    type number = u64;
    @unstable(feature = files)
    @deprecated(version = 1.0.0)
    resource file {
      constructor(path: string);
      size: get() -> number;
      size: set(value: number);
      read: async func(limit: option<u32>) -> stream<u8>;
      open: static func() -> result<own<file>, string>;
    }
    type handle = file;
    /// Docs of the function.
    convert: func(a: map<string, list<u8, 4>>, b: borrow<file>, c: handle) -> tuple<char, future>;
    @external-id("id")
    fail: func() -> error-context;
  }

  world base {
    /// Docs of the use.
    use types.{file as document};
    record settings {
      name: string,
    }
    resource local {
      close: func();
    }
    /// Docs of the import.
    @unstable(feature = x)
    import types;
    import named: types;
    import inline: interface {
      use types.{point};
      show: func(point: point);
    }
    import log: func(document: document);
    export types;
    /// Docs of the export.
    export run: async func(settings: settings);
  }

  WIT

describe WIT::Encoder do
  it "writes packages that read as the same" do
    package = WIT.parse(PACKAGE, features: nil).root
    text = WIT::Printer.print(package)
    decoded = WIT::Decoder.decode(WIT::Encoder.encode(package))
    WIT::Printer.print(decoded.root).should eq text
    # Printing drops nothing either.
    resolved(text).should eq text
    text.should contain "/// Docs of the field."
    text.should contain "@external-id(\"id\")"
  end

  # Tools take a type for the one that has a name otherwise.
  it "does not give names to structures that are in use without" do
    package = WIT.parse("package a:b; interface i { type inner = option<result>; type outcome = result; }").root
    space = WIT::TypeSpace.new(package.interfaces["i"]) { |type, _| fail "#{type.name} is foreign" }
    package.interfaces["i"].types.each_value { |type| space.named(type) }
    bounds = space.declarations.compact_map do |declaration|
      declaration.type.as?(AST::TypeExtern).try(&.bound.index) if declaration.is_a?(AST::ExportDecl)
    end
    space.declarations.count { |declaration| declaration.is_a?(AST::TypeDef) && declaration.type.is_a?(AST::ResultDef) }.should eq 2
    bounds.should eq [1, 3]
  end

  it "gives access to the component before it is encoded" do
    component = WIT::Encoder.component(WIT.parse("package a:b; interface i { f: func(); } world w {}").root)
    component.exports.map(&.name.name).should eq ["i", "w"]
    Validator.validate(component).type.exports.size.should eq 2
  end

  it "encodes a single world" do
    world = WIT.parse(<<-WIT).world
      package a:b;
      interface other { f: func(); }
      interface log { type line = string; write: func(line: line); }
      world app { import log; export run: func(); }
      WIT
    component = WIT::Encoder.component(world)
    component.exports.map(&.name.name).should eq ["app"]
    decoded = WIT::Decoder.decode(WIT::Encoder.encode(world))
    decoded.root.interfaces.keys.should eq ["log"]
    decoded.world.exports.keys.should eq ["run"]
    expect_raises(WIT::ResolutionError, "nested namespaces") do
      WIT::Encoder.encode(WIT.parse("package a:b:c; world w {}").world)
    end
  end

  it "puts getters before setters" do
    package = WIT.parse("package a:b; interface i { p: set(value: u8); p: get() -> u8; } world w { export p: set(value: u8); export p: get() -> u8; }").root
    WIT::Decoder.decode(WIT::Encoder.encode(package)).world.exports.keys.should eq ["[get]p", "[set]p"]
  end

  it "encodes interfaces that are both imported and exported" do
    package = WIT.parse(<<-WIT).root
      package a:b;
      interface a { resource r; }
      interface b { use a.{r}; f: func() -> r; }
      world w { import b; export a; export b; }
      WIT
    decoded = WIT::Decoder.decode(WIT::Encoder.encode(package))
    WIT::Printer.print(decoded.root).should eq WIT::Printer.print(package)
  end

  it "rejects names that components do not have" do
    package = WIT.parse("package a:b:c;").root
    expect_raises(WIT::ResolutionError, "do not support nested namespaces") { WIT::Encoder.encode(package) }
  end
end

describe WIT::Decoder do
  it "reads the world of a component" do
    component = Text::Parser.parse(<<-WAT, "test.wat")
      (component
        (import "a:b/c@1.0.0" (instance $c
          (export "r" (type $r (sub resource)))
          (export "f" (func (param "x" (own $r))))))
        (alias export $c "r" (type $r))
        (import "g" (func (param "x" (borrow $r))))
        (export "h" (func 0)))
      WAT
    resolution = WIT::Decoder.decode(component)
    resolution.packages.keys.map(&.to_s).should eq ["a:b@1.0.0", "root:component"]
    r = resolution.packages.first_value.interfaces["c"].types["r"]
    world = resolution.world
    world.id.should eq "root:component/root"
    world.imports.keys.should eq ["a:b/c@1.0.0", "g"]
    world.exports["h"].as(WIT::Function).params.should eq [WIT::Param.new("x", WIT::BorrowType.new(r))]
  end

  it "reads the older form of packages" do
    component = Text::Parser.parse(<<-WAT, "test.wat")
      (component
        (type (component
          (type (component (export "a:b/i" (instance (export "f" (func))))))
          (export "i" (component (type 0)))))
        (export "w" (type 0)))
      WAT
    expect_raises(WIT::ResolutionError, "not a full name") { WIT::Decoder.decode(component) }
    component = Text::Parser.parse(<<-WAT, "test.wat")
      (component
        (type (component
          (type (instance (export "f" (func))))
          (export "a:b/i" (instance (type 0)))
          (type (component (import "a:b/i" (instance (export "f" (func))))))
          (export "a:b/w" (component (type 1)))))
        (export "a:b/wit" (type 0)))
      WAT
    WIT::Printer.print(WIT::Decoder.decode(component)).should eq "package a:b;\n\ninterface i {\n  f: func();\n}\n\nworld w {\n  import i;\n}\n"
  end

  it "rejects what WIT cannot express" do
    {
      "is not an instance, function or type" => %((component (import "m" (core module)))),
      "is not an instance or function"       => %((component (component $c) (export "c" (component $c)))),
      "has no name"                          => %((component (import "i" (instance (type $r (record (field "a" u8))) (export "t" (type (eq $r))) (export "j" (instance)))))),
    }.each do |message, text|
      expect_raises(Awsm::Error::Base) { WIT::Decoder.decode(Text::Parser.parse(text, "test.wat")) }
    end
  end

  it "rejects malformed documentation" do
    section = ->(data : Bytes) do
      component = WIT::Encoder.component(WIT.parse("package a:b; interface i { f: func(); }").root)
      definitions = component.definitions.reject(AST::CustomSection)
      copy = AST::Component.new
      definitions.each { |definition| copy << definition }
      copy << AST::CustomSection.new("package-docs", data)
      copy
    end
    json = ->(text : String) { section.call(Bytes[1] + text.to_slice) }
    WIT::Decoder.decode(json.call(%({"docs": "d", "interfaces": {"i": {"funcs": {"f": "old form"}}, "unknown": 1}}))).root.docs.should eq "d"
    {
      "unknown version"        => section.call(Bytes[2]),
      "malformed"              => json.call("{"),
      "not valid UTF-8"        => section.call(Bytes[1, 0xff]),
      "gate without a version" => json.call(%({"interfaces": {"i": {"stability": {"stable": {}}}}})),
      "invalid version"        => json.call(%({"interfaces": {"i": {"stability": {"stable": {"since": "1"}}}}})),
      "invalid feature"        => json.call(%({"interfaces": {"i": {"stability": {"unstable": {"feature": "\\n"}}}}})),
    }.each do |message, component|
      expect_raises(WIT::ParseError, message) { WIT::Decoder.decode(component) }
    end
    expect_raises(WIT::ParseError, "unknown version") { WIT::Decoder.decode(section.call(Bytes.empty)) }
  end

  it "rejects malformed components" do
    expect_raises(Awsm::Error::Base) { WIT::Decoder.decode("\0asm".to_slice) }
  end
end
