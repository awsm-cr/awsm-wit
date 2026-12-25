require "../../../spec_helper"

# Has everything that the grammar offers, in the form that the printer gives it.
EVERYTHING = <<-'WIT'
  /// Docs of the package.
  package example:everything@1.2.3-rc.1+build;

  use other:kit/tools@0.1.0 as t;

  /// Several
  ///
  /// lines.
  @since(version = 1.0.0)
  @deprecated(version = 1.2.0)
  interface types {
    use t.{a, b as c};
    type primitives = tuple<bool, u8, u16, u32, u64, s8, s16, s32, s64, f32, f64, char, string, error-context>;
    /// Docs of a record.
    record point {
      /// Docs of a field.
      x: u32,
      %record: list<u8, 4>,
    }
    variant shape {
      circle(f32),
      empty,
    }
    union number {
      whole(u32),
      text(string),
    }
    enum color {
      red,
      GREEN,
    }
    flags permissions {
      read,
      write,
    }
    @unstable(feature = files)
    resource file {
      constructor(path: string) -> result<file, string>;
      read: async func(size: u64) -> stream<u8>;
      open: static func() -> own<file>;
      static-async: static async func();
      size: get() -> u64;
      size: set(value: u64) -> result<_, string>;
      limit: static get() -> u32;
    }
    resource empty;
    compare: func(a: borrow<file>, b: borrow<file>) -> bool;
    @external-id("tab\u{9}, \"quote\"")
    wait: async func(a: future, b: future<u8>, c: stream) -> result<option<u8>, map<string, u8>>;
    none: func() -> result;
    some: func() -> result<u8>;
  }

  interface nothing {}

  world everything {
    include base;
    include example:other/base@1.0.0 with {
      a as b,
      c as d,
    }
    use types.{file};
    type name = string;
    import types;
    import named: types;
    import other:kit/tools@0.1.0;
    import log: async func(line: string);
    export run: func() -> name;
    export inline: interface {
      now: func();
    }
  }

  package nested:one {
    interface a {}

    world b {}
  }

  package nested:spaces:two/three@1.0.0 {
    interface %interface {}
  }

  WIT

describe WIT::Parser do
  it "allows space before a version" do
    WIT.parse("package a:b@ // newest\n  1.0.0; interface c {}").packages.keys.map(&.to_s).should contain("a:b@1.0.0")
  end

  it "reads the whole grammar" do
    file = WIT::Parser.parse(EVERYTHING)
    file.package.not_nil!.name.to_s.should eq "example:everything@1.2.3-rc.1+build"
    WIT::Printer.print(file).should eq EVERYTHING
  end

  it "ignores comments and layout" do
    file = WIT::Parser.parse("package/* a /* nested */ */a : b;world// w\nw{export\tf:func( a:u8 , )\r\n;}")
    WIT::Printer.print(file).should eq "package a:b;\n\nworld w {\n  export f: func(a: u8);\n}\n"
  end

  it "takes block comments as documentation" do
    file = WIT::Parser.parse("package a:b;\n/** One\n two */\ninterface i {}")
    file.items.first.as(WIT::AST::Interface).metadata.docs.should eq "One\n two"
  end

  it "tells names from paths by spaces" do
    path = ->(text : String) do
      file = WIT::Parser.parse("world w { import #{text}; }")
      extern = file.items.first.as(WIT::AST::World).items.first.as(WIT::AST::Extern)
      {extern.name.try(&.name), extern.item.as(WIT::AST::Path)}
    end
    name, target = path.call("a:b/c")
    name.should be_nil
    target.package.should eq WIT::PackageName.new("a", "b")
    name, target = path.call("a: b:c/d@1.0.0")
    name.should eq "a"
    target.package.should eq WIT::PackageName.new("b", "c", "1.0.0")
    target.name.name.should eq "d"
    name, target = path.call("a: b")
    name.should eq "a"
    target.package.should be_nil
    # Without spaces this is still a name and a path, as in other tools.
    name, target = path.call("a:b:c/d")
    name.should eq "a"
    target.package.should eq WIT::PackageName.new("b", "c")
    name, target = path.call("a:b:c:d/e")
    name.should be_nil
    target.package.should eq WIT::PackageName.new("a:b:c", "d")
    name, target = path.call("a: b:c:d/e")
    name.should eq "a"
    target.package.should eq WIT::PackageName.new("b:c", "d")
  end

  it "says where the text is wrong" do
    error = expect_raises(WIT::ParseError, "test.wit:2:13: ") { WIT::Parser.parse("package a:b;\ninterface i [", "test.wit") }
    error.location.should eq WIT::Location.new("test.wit", 2, 13)
  end

  {
    "characters that hide text"      => "package a:b; // \u{202e}",
    "control characters"             => "package a:b;\u{0}",
    "unterminated comments"          => "/* /* */",
    "keywords as names"              => "package a:b; interface type {}",
    "malformed names"                => "package a:b; interface a--b {}",
    "names of mixed case"            => "package a:b; interface aB {}",
    "malformed versions"             => "package a:b@1.0;",
    "a result with nothing"          => "package a:b; interface i { type t = result<_>; }",
    "lists that are too long"        => "package a:b; interface i { type t = list<u8, 4294967296>; }",
    "map keys that are not basic"    => "package a:b; interface i { type t = map<list<u8>, u8>; }",
    "unknown attributes"             => "package a:b; @new interface i {}",
    "repeated attributes"            => "package a:b@1.0.0; @since(version = 1.0.0) @since(version = 1.0.0) interface i {}",
    "missing semicolons"             => "package a:b; interface i { f: func() }",
    "things in the wrong place"      => "package a:b; interface i { import f: func(); }",
    "packages nested in others"      => "package a:b { package a:c {} }",
    "types that are nested too deep" => "package a:b; interface i { type t = #{"list<" * 100_000}",
  }.each do |what, text|
    it "rejects #{what}" do
      expect_raises(WIT::ParseError) { WIT::Parser.parse(text) }
    end
  end
end

describe WIT::Printer do
  it "writes to an IO" do
    io = IO::Memory.new
    WIT::Printer.print(WIT::Parser.parse("package a:b;"), io)
    io.to_s.should eq "package a:b;\n"
  end

  it "escapes invisible characters in strings" do
    text = "package a:b;\n\ninterface i {\n  @external-id(\"\\u{202e}\")\n  f: func();\n}\n"
    WIT::Printer.print(WIT::Parser.parse(text)).should eq text
  end
end

describe WIT::PackageName do
  it "parses names" do
    WIT::PackageName.parse("wasi:http@0.2.0").should eq WIT::PackageName.new("wasi", "http", "0.2.0")
    WIT::PackageName.parse("a:b:c/d").should eq WIT::PackageName.new("a:b", "c/d")
    ["", "a", "a:", ":b", "a:b@", "a:b@1", "a:B-c-", "a::b", "a:b//c"].each { |text| WIT::PackageName.parse(text).should be_nil }
  end

  it "names members" do
    WIT::PackageName.new("wasi", "http", "0.2.0").member("types").should eq "wasi:http/types@0.2.0"
    WIT::PackageName.new("a", "b").member("c").should eq "a:b/c"
  end
end
