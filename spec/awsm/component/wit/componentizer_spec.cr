require "../../../spec_helper"

# A core module that says that it was written for the only world of `wit`.
private def core_module(wit : String, text : String) : Bytes
  mod = Awsm::Text::Parser.parse(text)
  metadata = WIT::ModuleMetadata.encode(WIT.parse(wit).world)
  mod.custom_sections << Awsm::AST::CustomSection.new("component-type:spec", metadata)
  Awsm::Binary::Encoder.encode(mod)
end

private def componentize(wit : String, text : String, adapters = {} of String => Bytes) : Awsm::Component::AST::Component
  bytes = WIT::Componentizer.componentize(core_module(wit, text), adapters)
  component = Awsm::Component::Binary::Parser.parse(bytes)
  Awsm::Component::Validator.validate(component)
  component
end

# The imports and exports of a component, as text.
private def world_of(component : Awsm::Component::AST::Component) : String
  WIT::Printer.print(WIT::Decoder.decode(component))
end

private def expect_misfit(message : String | Regex, wit : String, text : String, adapters = {} of String => Bytes) : Nil
  expect_raises(WIT::ComponentizeError, message) { componentize(wit, text, adapters) }
end

private MEMORY = <<-WAT
  (memory (export "memory") 1)
  (func (export "cabi_realloc") (param i32 i32 i32 i32) (result i32) unreachable)
  WAT

describe WIT::Componentizer do
  it "gives a component the exports of the world" do
    component = componentize(<<-WIT, <<-WAT)
      package a:b;
      interface greeter { record person { name: string } greet: func(who: person) -> string; }
      world w { export greeter; export run: func(count: u32) -> u64; }
      WIT
      (module
        (func (export "a:b/greeter#greet") (param i32 i32) (result i32) unreachable)
        (func (export "cabi_post_a:b/greeter#greet") (param i32) unreachable)
        (func (export "run") (param i32) (result i64) unreachable)
        #{MEMORY})
      WAT
    lifts = component.definitions.select(Awsm::Component::AST::CanonLift)
    lifts.count(&.options.post_return).should eq 1
    world = world_of(component)
    world.should contain "greet: func(who: person) -> string"
    world.should contain "export run: func(count: u32) -> u64"
  end

  it "imports only what the module uses" do
    component = componentize(<<-WIT, <<-WAT)
      package a:b;
      interface log { enum level { info, error } write: func(level: level, line: string); flush: func(); }
      interface other { f: func(); }
      world w { import log; import other; }
      WIT
      (module (import "a:b/log" "write" (func (param i32 i32 i32))) #{MEMORY})
      WAT
    world = world_of(component)
    world.should contain "write: func(level: level, line: string)"
    world.should_not contain "flush"
    world.should_not contain "other"
  end

  it "handles resources on both sides" do
    component = componentize(<<-WIT, <<-WAT)
      package a:b;
      interface files { resource file { constructor(); size: func() -> u32; } }
      world w { import files; export files; }
      WIT
      (module
        (import "a:b/files" "[constructor]file" (func (result i32)))
        (import "a:b/files" "[resource-drop]file" (func (param i32)))
        (import "[export]a:b/files" "[resource-new]file" (func (param i32) (result i32)))
        (import "[export]a:b/files" "[resource-rep]file" (func (param i32) (result i32)))
        (func (export "a:b/files#[constructor]file") (result i32) unreachable)
        (func (export "a:b/files#[method]file.size") (param i32) (result i32) unreachable)
        (func (export "a:b/files#[dtor]file") (param i32))
        #{MEMORY})
      WAT
    component.definitions.select(Awsm::Component::AST::CanonTyped).map(&.builtin.to_s).sort!
      .should eq ["ResourceDrop", "ResourceNew", "ResourceRep"]
    component.definitions.compact_map(&.as?(Awsm::Component::AST::TypeDef).try(&.type.as?(Awsm::Component::AST::ResourceTypeDef)))
      .map(&.destructor.nil?).should eq [false]
  end

  it "supports the asynchronous ABI" do
    component = componentize(<<-WIT, <<-WAT)
      package a:b;
      world w { import get: async func() -> string; export run: async func(data: stream<u8>) -> u32; }
      WIT
      (module
        (import "$root" "[async-lower]get" (func (param i32) (result i32)))
        (import "$root" "[waitable-set-wait]" (func (param i32 i32) (result i32)))
        (import "[export]$root" "[task-return]run" (func (param i32)))
        (import "[export]$root" "[stream-read-0]run" (func (param i32 i32 i32) (result i32)))
        (func (export "[async-lift]run") (param i32) (result i32) unreachable)
        (func (export "[callback][async-lift]run") (param i32 i32 i32) (result i32) unreachable)
        #{MEMORY})
      WAT
    options = component.definitions.select(Awsm::Component::AST::CanonLift).first.options
    options.async.should be_true
    options.callback.should_not be_nil
    component.definitions.select(Awsm::Component::AST::CanonLower).map(&.options.async).should eq [true]
  end

  it "counts streams and futures that have a name" do
    component = componentize(<<-WIT, <<-WAT)
      package a:b;
      interface i {
        type numbers = stream<f64>;
        type later = future<numbers>;
        f: func(a: later, b: stream<u8>);
      }
      world w { import i; }
      WIT
      (module
        (import "a:b/i" "[stream-new-0]f" (func (result i64)))
        (import "a:b/i" "[future-new-1]f" (func (result i64)))
        (import "a:b/i" "[stream-new-2]f" (func (result i64)))
        #{MEMORY})
      WAT
    types = component.definitions.compact_map(&.as?(Awsm::Component::AST::TypeDef).try(&.type.as?(Awsm::Component::AST::StreamDef)))
    types.map(&.element.to_s).should eq ["F64", "U8"]
  end

  it "removes the prefixes by which names were kept apart" do
    component = componentize("package a:b; world w { import get: func() -> u32; export run: func(); }", <<-WAT)
      (module (import "$root" "$root!get" (func (result i32))) (func (export "$root#run")))
      WAT
    component.definitions.select(Awsm::Component::AST::CoreModule).size.should eq 1
    world_of(component).should contain "import get: func() -> u32"
  end

  it "imports the latest of compatible versions" do
    bytes = with_files({
      "w.wit"        => "package a:b; world w { import c:d/e@1.0.0; import c:d/e@1.2.0; }",
      "deps/old.wit" => "package c:d@1.0.0; interface e { f: func(); }",
      "deps/new.wit" => "package c:d@1.2.0; interface e { f: func(); g: func(); }",
    }) do |directory|
      mod = Awsm::Text::Parser.parse(%((module (import "c:d/e@1.0.0" "f" (func)) (import "c:d/e@1.2.0" "g" (func)))))
      mod.custom_sections << Awsm::AST::CustomSection.new("component-type", WIT::ModuleMetadata.encode(WIT.load(directory).world))
      break WIT::Componentizer.componentize(Awsm::Binary::Encoder.encode(mod))
    end
    imports = Awsm::Component::Binary::Parser.parse(bytes.not_nil!).definitions.select(Awsm::Component::AST::Import)
    imports.map(&.name.name).should eq ["c:d/e@1.2.0"]
  end

  it "runs _initialize after everything else is there" do
    initialized = componentize("package a:b; world w {}", %((module (func (export "_initialize")))))
    plain = componentize("package a:b; world w {}", "(module)")
    initialized.definitions.count(&.is_a?(Awsm::Component::AST::CoreInstantiate)).should eq 2
    plain.definitions.count(&.is_a?(Awsm::Component::AST::CoreInstantiate)).should eq 1
  end

  describe "with adapters" do
    adapter = core_module("package old:api; world w { import new: func(x: string); }", <<-WAT)
      (module
        (import "env" "memory" (memory 0))
        (import "$root" "new" (func $new (param i32 i32)))
        (func (export "write") (param i32 i32) (call $new (local.get 0) (local.get 1)))
        (func (export "unused")))
      WAT

    it "takes the functions that the world does not have from them" do
      component = componentize("package a:b; world w {}", <<-WAT, {"old" => adapter})
        (module (import "old" "write" (func (param i32 i32))) #{MEMORY})
        WAT
      world_of(component).should contain "import new: func(x: string)"
    end

    it "leaves out those that are not needed" do
      component = componentize("package a:b; world w {}", "(module)", {"old" => adapter})
      component.definitions.select(Awsm::Component::AST::CoreModule).size.should eq 1
      world_of(component).should_not contain "new"
    end

    it "rejects functions that they do not have" do
      expect_misfit "adapter `old` does not export `read`", "package a:b; world w {}",
        %((module (import "old" "read" (func)) #{MEMORY})), {"old" => adapter}
    end

    it "requires a memory for them" do
      expect_misfit "does not export its memory", "package a:b; world w {}",
        %((module (import "old" "write" (func (param i32 i32))))), {"old" => adapter}
    end
  end

  describe "with modules that do not fit" do
    it "rejects missing exports" do
      expect_misfit "does not export `run`", "package a:b; world w { export run: func(); }", "(module)"
    end

    it "rejects imports that the world does not have" do
      expect_misfit "imports `f` from `env`, which is neither in its world nor an adapter", "package a:b; world w {}",
        %((module (import "env" "f" (func))))
      expect_misfit "where the world has no such function", "package a:b; world w {}", %((module (import "$root" "f" (func))))
    end

    it "rejects functions of another type" do
      expect_misfit "does not fit its world", "package a:b; world w { export run: func() -> u64; }",
        %((module (func (export "run") (result i32) unreachable)))
    end

    it "rejects builtins for exported resources in imports" do
      expect_misfit "only for resources that the component exports",
        "package a:b; interface i { resource r; } world w { import i; }",
        %((module (import "a:b/i" "[resource-rep]r" (func (param i32) (result i32)))))
    end

    it "rejects callbacks that are missing" do
      expect_misfit "without a callback", "package a:b; world w { export run: async func(); }",
        %((module (func (export "[async-lift]run") (result i32) unreachable)))
    end

    it "rejects modules without metadata" do
      expect_raises(WIT::ComponentizeError, "does not say for which world") do
        WIT::Componentizer.componentize(Awsm::Binary::Encoder.encode(Awsm::Text::Parser.parse("(module)")))
      end
    end

    it "rejects malformed metadata" do
      mod = Awsm::Text::Parser.parse("(module)")
      mod.custom_sections << Awsm::AST::CustomSection.new("component-type", WIT::Encoder.encode(WIT.parse("package a:b; world w {}").world))
      expect_raises(WIT::ComponentizeError, "metadata of an unknown version") { WIT::Componentizer.componentize(Awsm::Binary::Encoder.encode(mod)) }
    end

    it "says what is not supported" do
      world = "package a:b; world w {}"
      expect_misfit "64-bit memory", world, "(module (memory i64 1))"
      expect_misfit "threads are not supported", world, %((module (func (export "__wasm_task_hook") (param i32))))
      expect_misfit "a style of names that is not supported", world, %((module (func (export "cm32p2|a:b/c|f"))))
      expect_misfit "can only import functions", world, %((module (import "env" "memory" (memory 1))))
    end
  end

  it "knows modules that can be made into components" do
    mod = Awsm::Text::Parser.parse("(module)")
    WIT::Componentizer.metadata?(mod).should be_false
    mod.custom_sections << Awsm::AST::CustomSection.new("component-type", Bytes.empty)
    WIT::Componentizer.metadata?(mod).should be_true
  end
end
