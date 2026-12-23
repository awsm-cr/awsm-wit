require "../../../spec_helper"

describe "Awsm::Component::WIT::Printer" do
  describe "#print" do
    it "prints empty document" do
      doc = Awsm::Component::WIT::AST::Document.new
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should eq("")
    end

    it "prints package declaration" do
      pkg = Awsm::Component::WIT::AST::Package.new("wasi", "http", "0.1.0")
      doc = Awsm::Component::WIT::AST::Document.new(pkg, [] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should eq("package wasi:http@0.1.0;\n\n")
    end

    it "prints package without version" do
      pkg = Awsm::Component::WIT::AST::Package.new("myorg", "mypackage")
      doc = Awsm::Component::WIT::AST::Document.new(pkg, [] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should eq("package myorg:mypackage;\n\n")
    end

    it "prints simple interface" do
      interface = Awsm::Component::WIT::AST::Interface.new("foo")
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should eq("interface foo {\n}")
    end

    it "prints interface with type alias" do
      typedef = Awsm::Component::WIT::AST::TypeDef.new(
        "my-type",
        Awsm::Component::WIT::AST::PrimitiveType::U32
      )
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("type my-type = u32;")
    end

    it "prints interface with function" do
      param = Awsm::Component::WIT::AST::Param.new(
        "name",
        Awsm::Component::WIT::AST::PrimitiveType::String
      )
      func = Awsm::Component::WIT::AST::Function.new(
        "greet",
        [param],
        [Awsm::Component::WIT::AST::PrimitiveType::String] of Awsm::Component::WIT::AST::Type
      )
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [func] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("greet: func(name: string) -> string;")
    end

    it "prints function with no parameters" do
      func = Awsm::Component::WIT::AST::Function.new(
        "get-value",
        [] of Awsm::Component::WIT::AST::Param,
        [Awsm::Component::WIT::AST::PrimitiveType::U32] of Awsm::Component::WIT::AST::Type
      )
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [func] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("get-value: func() -> u32;")
    end

    it "prints function with multiple parameters" do
      params = [
        Awsm::Component::WIT::AST::Param.new("a", Awsm::Component::WIT::AST::PrimitiveType::U32),
        Awsm::Component::WIT::AST::Param.new("b", Awsm::Component::WIT::AST::PrimitiveType::U32),
      ]
      func = Awsm::Component::WIT::AST::Function.new(
        "add",
        params,
        [Awsm::Component::WIT::AST::PrimitiveType::U32] of Awsm::Component::WIT::AST::Type
      )
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [func] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("add: func(a: u32, b: u32) -> u32;")
    end

    it "prints record type" do
      fields = [
        Awsm::Component::WIT::AST::Field.new("name", Awsm::Component::WIT::AST::PrimitiveType::String),
        Awsm::Component::WIT::AST::Field.new("age", Awsm::Component::WIT::AST::PrimitiveType::U32),
      ]
      record = Awsm::Component::WIT::AST::RecordType.new(fields)
      typedef = Awsm::Component::WIT::AST::TypeDef.new("person", record)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("record person {")
      result.should contain("name: string,")
      result.should contain("age: u32,")
    end

    it "prints variant type" do
      cases = [
        Awsm::Component::WIT::AST::Case.new("some", Awsm::Component::WIT::AST::PrimitiveType::U32),
        Awsm::Component::WIT::AST::Case.new("none"),
      ]
      variant = Awsm::Component::WIT::AST::VariantType.new(cases)
      typedef = Awsm::Component::WIT::AST::TypeDef.new("option-value", variant)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("variant option-value {")
      result.should contain("some(u32),")
      result.should contain("none,")
    end

    it "prints enum type" do
      enum_type = Awsm::Component::WIT::AST::EnumType.new(["red", "green", "blue"])
      typedef = Awsm::Component::WIT::AST::TypeDef.new("color", enum_type)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("enum color {")
      result.should contain("red,")
      result.should contain("green,")
      result.should contain("blue,")
    end

    it "prints flags type" do
      flags = Awsm::Component::WIT::AST::FlagsType.new(["read", "write", "execute"])
      typedef = Awsm::Component::WIT::AST::TypeDef.new("permissions", flags)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("flags permissions {")
      result.should contain("read,")
      result.should contain("write,")
      result.should contain("execute,")
    end

    it "prints list type" do
      list = Awsm::Component::WIT::AST::ListType.new(Awsm::Component::WIT::AST::PrimitiveType::String)
      typedef = Awsm::Component::WIT::AST::TypeDef.new("string-list", list)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("type string-list = list<string>;")
    end

    it "prints option type" do
      option = Awsm::Component::WIT::AST::OptionType.new(Awsm::Component::WIT::AST::PrimitiveType::U32)
      typedef = Awsm::Component::WIT::AST::TypeDef.new("optional-number", option)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("type optional-number = option<u32>;")
    end

    it "prints result type" do
      result_type = Awsm::Component::WIT::AST::ResultType.new(
        Awsm::Component::WIT::AST::PrimitiveType::String,
        Awsm::Component::WIT::AST::PrimitiveType::U32
      )
      typedef = Awsm::Component::WIT::AST::TypeDef.new("operation-result", result_type)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("type operation-result = result<string, u32>;")
    end

    it "prints tuple type" do
      types = [
        Awsm::Component::WIT::AST::PrimitiveType::F32,
        Awsm::Component::WIT::AST::PrimitiveType::F32,
      ] of Awsm::Component::WIT::AST::Type
      tuple = Awsm::Component::WIT::AST::TupleType.new(types)
      typedef = Awsm::Component::WIT::AST::TypeDef.new("coordinate", tuple)
      interface = Awsm::Component::WIT::AST::Interface.new(
        "foo",
        [typedef] of Awsm::Component::WIT::AST::InterfaceItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [interface] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("type coordinate = tuple<f32, f32>;")
    end

    it "prints simple world" do
      world = Awsm::Component::WIT::AST::World.new("my-world")
      doc = Awsm::Component::WIT::AST::Document.new(items: [world] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should eq("world my-world {\n}")
    end

    it "prints world with imports and exports" do
      import_item = Awsm::Component::WIT::AST::Import.new(
        "foo",
        Awsm::Component::WIT::AST::InterfaceRef.new("foo")
      )

      export_func = Awsm::Component::WIT::AST::Function.new(
        "bar",
        [Awsm::Component::WIT::AST::Param.new("y", Awsm::Component::WIT::AST::PrimitiveType::String)],
        [Awsm::Component::WIT::AST::PrimitiveType::String] of Awsm::Component::WIT::AST::Type
      )
      export_item = Awsm::Component::WIT::AST::Export.new("bar", export_func)

      world = Awsm::Component::WIT::AST::World.new(
        "my-world",
        [import_item, export_item] of Awsm::Component::WIT::AST::WorldItem
      )
      doc = Awsm::Component::WIT::AST::Document.new(items: [world] of Awsm::Component::WIT::AST::TopLevelItem)
      printer = Awsm::Component::WIT::Printer.new

      result = printer.print(doc)
      result.should contain("import foo;")
      result.should contain("export bar: func(y: string) -> string;")
    end

    it "round-trips WIT through parser and printer" do
      original_wit = <<-WIT
      package example:test@1.0.0;

      interface math {
        add: func(a: u32, b: u32) -> u32;
      }

      world calculator {
        export math;
      }
      WIT

      # Parse
      lexer = Awsm::Component::WIT::Lexer.new(original_wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      # Print
      printer = Awsm::Component::WIT::Printer.new
      generated_wit = printer.print(doc)

      # Verify structure
      generated_wit.should contain("package example:test@1.0.0;")
      generated_wit.should contain("interface math")
      generated_wit.should contain("add: func(a: u32, b: u32) -> u32;")
      generated_wit.should contain("world calculator")
      generated_wit.should contain("export math;")
    end
  end
end
