require "../../../spec_helper"

describe "WIT.load" do
  it "loads files" do
    with_files({"a.wit" => "package a:b; world w {}"}) do |directory|
      WIT.load(directory / "a.wit").world.name.should eq "w"
      WIT.load((directory / "a.wit").to_s).world.name.should eq "w"
    end
  end

  it "loads directories with their dependencies in all forms" do
    encoded = ->(text : String) { WIT::Encoder.encode(WIT.parse(text).root) }
    files = Hash(String, String | Bytes){
      "a.wit"              => "package a:b; interface one { use x:dir/i.{t}; }",
      "b.wit"              => "interface two { use one.{t}; use x:file/i.{t as u}; use x:wasm/i.{t as v}; use x:wat/i.{t as w}; }",
      "notes.txt"          => "not WIT",
      "deps/dir/a.wit"     => "package x:dir; interface i { type t = u8; }",
      "deps/dir/b.wit"     => "interface j {}",
      "deps/file.wit"      => "package x:file; interface i { type t = u8; }",
      "deps/x.wasm"        => encoded.call("package x:wasm; interface i { use x:other/i.{t}; } package x:other { interface i { type t = u8; type s = u8; } }"),
      "deps/y.wat"         => %((component (type (component (export "x:wat/i" (instance (export "t" (type (sub resource))))))) (export "i" (type 0)))),
      "deps/z.wasm"        => encoded.call("package x:more; interface i { use x:other/i.{s}; } package x:other { interface i { type t = u8; type s = u8; } }"),
      "elsewhere/more.wit" => "package y:more; interface i {}",
    }
    with_files(files) do |directory|
      resolution = WIT.load(directory, [directory / "elsewhere"])
      resolution.packages.keys.map(&.to_s).sort!.should eq %w(a:b x:dir x:file x:more x:other x:wasm x:wat y:more)
      resolution.root.interfaces["two"].types["w"].resource?.should be_true
      resolution.packages[WIT::PackageName.new("x", "other")].interfaces["i"].types.keys.sort!.should eq ["s", "t"]
      WIT.load(directory / "deps" / "x.wasm").root.name.to_s.should eq "x:wasm"
      WIT.load(directory / "deps" / "y.wat").root.interfaces.keys.should eq ["i"]
    end
  end

  it "applies features" do
    with_files({"a.wit" => "package a:b; interface i { @unstable(feature = x) f: func(); }"}) do |directory|
      WIT.load(directory).root.interfaces["i"].functions.should be_empty
      WIT.load(directory, features: ["x"]).root.interfaces["i"].functions.size.should eq 1
    end
  end

  it "rejects inconsistent directories" do
    with_files({"a.wit" => "interface i {}"}) do |directory|
      expect_raises(WIT::ResolutionError, "does not name its package") { WIT.load(directory) }
    end
    with_files({"a.wit" => "package a:b;", "b.wit" => "package a:c;"}) do |directory|
      expect_raises(WIT::ResolutionError, "is among the files of") { WIT.load(directory) }
    end
    with_files({"a.wit" => "package a:b;", "deps/c.wit" => "package a:b;"}) do |directory|
      expect_raises(WIT::ResolutionError, "is defined twice") { WIT.load(directory) }
    end
  end
end
