require "../../../spec_helper"

describe WIT::Resolution do
  it "links names to what they refer to" do
    resolution = WIT.parse(<<-WIT)
      package a:b@1.0.0;
      interface files {
        /// A file.
        resource file { constructor(path: string); read: func() -> list<u8>; open: static func() -> file; }
        type handle = file;
        use other:pkg/errors.{code as error};
        copy: func(source: borrow<file>, target: handle) -> result<_, error>;
      }
      world app { import files; export run: async func(); }
      package other:pkg { interface errors { enum code { failed } } }
      WIT
    resolution.packages.keys.map(&.to_s).should eq ["other:pkg", "a:b@1.0.0"]
    resolution.root.name.to_s.should eq "a:b@1.0.0"

    files = resolution.root.interfaces["files"]
    files.id.should eq "a:b/files@1.0.0"
    files.functions.keys.should eq ["copy", "[constructor]file", "[method]file.read", "[static]file.open"]
    file, handle, error = files.types["file"], files.types["handle"], files.types["error"]
    {file.owner, file.metadata.docs, file.resource?}.should eq({files, "A file.", true})
    {handle.definition, handle.original, handle.resource?}.should eq({file, file, true})
    code = resolution.packages[WIT::PackageName.new("other", "pkg")].interfaces["errors"].types["code"]
    {error.definition, error.original, error.resource?}.should eq({code, code, false})
    files.dependencies.should eq [code.owner]

    copy = files.functions["copy"]
    copy.params.map(&.type).should eq [WIT::BorrowType.new(file), WIT::OwnType.new(handle)]
    copy.result.should eq WIT::ResultType.new(nil, error)
    types = [] of WIT::Type
    copy.each_type { |type| types << type }
    types.should eq copy.params.map(&.type) + [copy.result]
    read = files.functions["[method]file.read"]
    {read.label, read.kind, read.resource, read.async?}.should eq({"read", WIT::Function::Kind::Method, file, false})
    read.params.should eq [WIT::Param.new("self", WIT::BorrowType.new(file))]
    files.functions["[constructor]file"].result.should eq WIT::OwnType.new(file)

    world = resolution.world
    world.id.should eq "a:b/app@1.0.0"
    world.imports.keys.should eq ["other:pkg/errors", "a:b/files@1.0.0"]
    world.exports["run"].as(WIT::Function).async?.should be_true
  end

  it "selects worlds" do
    resolution = WIT.parse("package a:b; world x {} world y {} package c:d@1.0.0 { world z {} }")
    resolution.world("y").name.should eq "y"
    resolution.world("c:d/z@1.0.0").name.should eq "z"
    ["z", "c:d/z", "c:d/x@1.0.0", "/", "c:d/@"].each do |name|
      expect_raises(WIT::ResolutionError, "no world") { resolution.world(name) }
    end
    expect_raises(WIT::ResolutionError, "several worlds: x, y") { resolution.world }
    expect_raises(WIT::ResolutionError, "has no world") { WIT.parse("package a:b;").world }
  end

  it "knows which types hold borrowed handles" do
    types = WIT.parse("package a:b; interface i { resource r; type b = borrow<r>; record c { d: list<b> } type o = own<r>; }").root.interfaces["i"].types
    types.values.map(&.borrows?).should eq [false, true, true, false]
  end

  it "adds what a world needs" do
    resolved(<<-WIT).should contain "world w {\n  import a;\n  import b;\n  export c;\n}"
      package a:b;
      interface a { type t = u8; }
      interface b { use a.{t}; }
      interface c { use b.{t}; }
      world w { export c; }
      WIT
  end

  it "includes worlds" do
    resolved(<<-WIT).should contain "world w {\n  import a;\n  import renamed: func();\n  export e: func();\n}"
      package a:b;
      interface a {}
      world base { import a; import f: func(); export e: func(); }
      world w { import a; include base with { f as renamed } }
      WIT
    expect_error "import `f` exists already", "package a:b; world base { import f: func(); } world w { import f: func(); include base; }"
    expect_error "no import or export `g`", "package a:b; world base {} world w { include base with { g as h } }"
  end

  it "leaves out what is gated by features that are not enabled" do
    text = "package a:b@1.0.0; interface i { @unstable(feature = x) f: func(); @unstable(feature = y) g: func(); @since(version = 1.0.0) h: func(); }"
    functions = ->(features : Array(String)?) { WIT.parse(text, features: features).root.interfaces["i"].functions }
    functions.call([] of String).keys.should eq ["h"]
    functions.call(["y"]).keys.should eq ["g", "h"]
    functions.call(nil).keys.should eq ["f", "g", "h"]
    functions.call(nil).values.map(&.metadata.gated?).should eq [true, true, true]
    functions.call(nil)["g"].metadata.unstable.should eq "y"
    WIT::Metadata.new.gated?.should be_false
  end

  it "takes time in proportion to the number of union cases, and counts it as work" do
    text = String.build do |text|
      text << "package a:b; interface i {"
      8000.times { |index| text << " resource r#{index};" }
      text << " union u { "
      8000.times { |index| text << "c#{index}(own<r#{index}>), " }
      text << "} }"
    end
    limit = Awsm::WorkLimit.new
    before = Process.times.utime
    limit.apply { resolved(text) }
    (Process.times.utime - before).should be < 8
    limit.used.should be > 50_000
    expect_raises(Awsm::Error::WorkLimitExceeded) { Awsm::WorkLimit.new(10_000_u64).apply { resolved(text) } }
  end

  it "supports unions" do
    resolved("package a:b; interface i { union u { a(u8), b(string), c(list<u8>) } }").should contain "union u {\n    a(u8),"
    expect_error "", "package a:b; interface i { union u { a(u8), b(u16) } }"
  end

  it "supports nested namespaces and packages" do
    resolution = WIT.parse("package a:b:c/d@1.0.0; interface i { use e:f:g/h/j.{t}; } package e:f:g/h { interface j { type t = u8; } }")
    resolution.root.interfaces["i"].id.should eq "a:b:c/d/i@1.0.0"
    resolution.packages.keys.map(&.to_s).should eq ["e:f:g/h", "a:b:c/d@1.0.0"]
  end

  {
    "unknown types"                  => {"type `t` is not known", "interface i { f: func(a: t); }"},
    "unknown interfaces"             => {"no interface or world `j`", "interface i { use j.{t}; }"},
    "unknown packages"               => {"package `c:d` is not known", "interface i { use c:d/e.{t}; }"},
    "unknown types of interfaces"    => {"has no type `t`", "interface j {} interface i { use j.{t}; }"},
    "duplicate types"                => {"`t` is defined twice", "interface i { type t = u8; type t = u8; }"},
    "duplicate functions"            => {"function `f` is defined twice", "interface i { f: func(); f: func(); }"},
    "duplicates that are not active" => {"function `f` is defined twice", "interface i { @unstable(feature = x) f: func(); f: func(); }"},
    "duplicate methods in worlds"    => {"function `m` is defined twice", "world w { resource r { m: func(); m: func(); } }"},
    "several constructors"           => {"several constructors", "world w { resource r { constructor(); constructor(a: u8); } }"},
    "types and functions of a name"  => {"both a type and a function", "interface i { type f = u8; f: func(); }"},
    "names that differ by case only" => {"conflicts with", "interface i { a-b: func(); A-B: func(); }"},
    "duplicate fields"               => {"conflicts with", "interface i { record r { a: u8, a: u8 } }"},
    "empty records"                  => {"cannot be empty", "interface i { record r {} }"},
    "recursive types"                => {"depends on itself", "interface i { type a = list<b>; type b = list<a>; }"},
    "recursive interfaces"           => {"depends on itself", "interface i { use j.{t}; } interface j { use i.{t}; }"},
    "recursive packages"             => {"depends on itself", "interface i { use c:d/i.{t}; } package c:d { interface i { use a:b/i.{t}; } }"},
    "handles of other types"         => {"is not a resource", "interface i { type t = u8; f: func(a: borrow<t>); }"},
    "streams of borrows"             => {"a `stream` cannot contain a borrowed handle", "interface i { resource r; f: func(s: stream<option<borrow<r>>>); }"},
    "futures of borrows"             => {"a `future` cannot contain a borrowed handle", "interface i { resource r; type b = borrow<r>; f: func() -> future<b>; }"},
    "borrowed results"               => {"cannot return a borrowed handle", "interface i { resource r; f: func() -> borrow<r>; }"},
    "setters without getters"        => {"has no getter", "interface i { p: set(value: u8); }"},
    "gates of the future"            => {"needs a version", "@since(version = 1.0.0) interface i {}"},
    "worlds as interfaces"           => {"is a world", "world v {} world w { import v; }"},
    "interfaces as worlds"           => {"is an interface", "interface i {} world w { include i; }"},
    "imports in the way of exports"  => {"both imported and exported", "interface a { type t = u8; } interface b { use a.{t}; } interface c { use a.{t}; use b.{t as u}; } world w { export a; export c; }"},
  }.each do |what, (message, text)|
    it "rejects #{what}" do
      expect_error message, "package a:b; #{text}", features: [] of String
    end
  end

  it "bounds what small texts can grow to" do
    chain = (1..200).join { |i| "type t#{i} = tuple<t#{i - 1}, t#{i - 1}>;" }
    expect_error "nested too deeply", "package a:b; interface i { type t0 = u8; #{chain} }"
    tower = (1..2000).join { |i| "world w#{i} { include w#{i - 1}; import item#{i}: func(); }" }
    expect_error "the worlds have more than", "package a:b; world w0 {} #{tower}"
  end
end
