require "../../../spec_helper"

describe "Awsm::Component::WIT::Parser" do
  describe "#parse" do
    it "parses empty document" do
      lexer = Awsm::Component::WIT::Lexer.new("")
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      doc.should be_a(Awsm::Component::WIT::AST::Document)
      doc.items.should be_empty
    end

    it "parses package declaration" do
      wit = "package wasi:http@0.1.0;"
      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      doc.package.should_not be_nil
      pkg = doc.package.not_nil!
      pkg.namespace.should eq("wasi")
      pkg.name.should eq("http")
      pkg.version.should eq("0.1.0")
    end

    it "parses package without version" do
      wit = "package myorg:mypackage;"
      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      pkg = doc.package.not_nil!
      pkg.namespace.should eq("myorg")
      pkg.name.should eq("mypackage")
      pkg.version.should be_nil
    end

    it "parses simple interface" do
      wit = <<-WIT
      interface foo {
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      doc.items.size.should eq(1)
      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      interface.name.should eq("foo")
      interface.items.should be_empty
    end

    it "parses interface with type definition" do
      wit = <<-WIT
      interface foo {
        type my-type = u32;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      interface.items.size.should eq(1)

      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)
      typedef.name.should eq("my-type")
      typedef.type.should eq(Awsm::Component::WIT::AST::PrimitiveType::U32)
    end

    it "parses interface with function" do
      wit = <<-WIT
      interface foo {
        greet: func(name: string) -> string;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      func = interface.items[0].as(Awsm::Component::WIT::AST::Function)

      func.name.should eq("greet")
      func.params.size.should eq(1)
      func.params[0].name.should eq("name")
      func.params[0].type.should eq(Awsm::Component::WIT::AST::PrimitiveType::String)
      func.results.size.should eq(1)
      func.results[0].should eq(Awsm::Component::WIT::AST::PrimitiveType::String)
    end

    it "parses function with no parameters" do
      wit = <<-WIT
      interface foo {
        get-value: func() -> u32;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      func = interface.items[0].as(Awsm::Component::WIT::AST::Function)

      func.name.should eq("get-value")
      func.params.should be_empty
      func.results.size.should eq(1)
    end

    it "parses function with multiple parameters" do
      wit = <<-WIT
      interface foo {
        add: func(a: u32, b: u32) -> u32;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      func = interface.items[0].as(Awsm::Component::WIT::AST::Function)

      func.params.size.should eq(2)
      func.params[0].name.should eq("a")
      func.params[0].type.should eq(Awsm::Component::WIT::AST::PrimitiveType::U32)
      func.params[1].name.should eq("b")
      func.params[1].type.should eq(Awsm::Component::WIT::AST::PrimitiveType::U32)
    end

    it "parses record type" do
      wit = <<-WIT
      interface foo {
        record person {
          name: string,
          age: u32,
        }
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      typedef.name.should eq("person")
      record = typedef.type.as(Awsm::Component::WIT::AST::RecordType)
      record.fields.size.should eq(2)
      record.fields[0].name.should eq("name")
      record.fields[1].name.should eq("age")
    end

    it "parses variant type" do
      wit = <<-WIT
      interface foo {
        variant option-value {
          some(u32),
          none,
        }
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      variant = typedef.type.as(Awsm::Component::WIT::AST::VariantType)
      variant.cases.size.should eq(2)
      variant.cases[0].name.should eq("some")
      variant.cases[0].type.should eq(Awsm::Component::WIT::AST::PrimitiveType::U32)
      variant.cases[1].name.should eq("none")
      variant.cases[1].type.should be_nil
    end

    it "parses enum type" do
      wit = <<-WIT
      interface foo {
        enum color {
          red,
          green,
          blue,
        }
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      enum_type = typedef.type.as(Awsm::Component::WIT::AST::EnumType)
      enum_type.cases.should eq(["red", "green", "blue"])
    end

    it "parses flags type" do
      wit = <<-WIT
      interface foo {
        flags permissions {
          read,
          write,
          execute,
        }
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      flags = typedef.type.as(Awsm::Component::WIT::AST::FlagsType)
      flags.flags.should eq(["read", "write", "execute"])
    end

    it "parses list type" do
      wit = <<-WIT
      interface foo {
        type string-list = list<string>;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      list_type = typedef.type.as(Awsm::Component::WIT::AST::ListType)
      list_type.element_type.should eq(Awsm::Component::WIT::AST::PrimitiveType::String)
    end

    it "parses option type" do
      wit = <<-WIT
      interface foo {
        type optional-number = option<u32>;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      option_type = typedef.type.as(Awsm::Component::WIT::AST::OptionType)
      option_type.some_type.should eq(Awsm::Component::WIT::AST::PrimitiveType::U32)
    end

    it "parses result type" do
      wit = <<-WIT
      interface foo {
        type operation-result = result<string, u32>;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      result_type = typedef.type.as(Awsm::Component::WIT::AST::ResultType)
      result_type.ok_type.should eq(Awsm::Component::WIT::AST::PrimitiveType::String)
      result_type.err_type.should eq(Awsm::Component::WIT::AST::PrimitiveType::U32)
    end

    it "parses tuple type" do
      wit = <<-WIT
      interface foo {
        type coordinate = tuple<f32, f32>;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      typedef = interface.items[0].as(Awsm::Component::WIT::AST::TypeDef)

      tuple_type = typedef.type.as(Awsm::Component::WIT::AST::TupleType)
      tuple_type.types.size.should eq(2)
      tuple_type.types[0].should eq(Awsm::Component::WIT::AST::PrimitiveType::F32)
      tuple_type.types[1].should eq(Awsm::Component::WIT::AST::PrimitiveType::F32)
    end

    it "parses simple world" do
      wit = <<-WIT
      world my-world {
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      doc.items.size.should eq(1)
      world = doc.items[0].as(Awsm::Component::WIT::AST::World)
      world.name.should eq("my-world")
      world.items.should be_empty
    end

    it "parses world with imports and exports" do
      wit = <<-WIT
      world my-world {
        import foo;
        export bar: func(y: string) -> string;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      world = doc.items[0].as(Awsm::Component::WIT::AST::World)
      world.items.size.should eq(2)

      import_item = world.items[0].as(Awsm::Component::WIT::AST::Import)
      import_item.name.should eq("foo")

      export_item = world.items[1].as(Awsm::Component::WIT::AST::Export)
      export_item.name.should eq("bar")
      export_func = export_item.type.as(Awsm::Component::WIT::AST::Function)
      export_func.name.should eq("bar")
    end

    it "parses complete WIT document" do
      wit = <<-WIT
      package example:calculator@1.0.0;

      interface math {
        add: func(a: u32, b: u32) -> u32;
        subtract: func(a: u32, b: u32) -> u32;
      }

      world calculator {
        export math;
      }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      parser = Awsm::Component::WIT::Parser.new(lexer.tokenize)
      doc = parser.parse

      doc.package.should_not be_nil
      doc.items.size.should eq(2)

      interface = doc.items[0].as(Awsm::Component::WIT::AST::Interface)
      interface.name.should eq("math")
      interface.items.size.should eq(2)

      world = doc.items[1].as(Awsm::Component::WIT::AST::World)
      world.name.should eq("calculator")
    end
  end
end
