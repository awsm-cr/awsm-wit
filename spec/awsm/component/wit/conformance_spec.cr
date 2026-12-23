require "../../../spec_helper"

describe "WIT 0.2 & 0.3 Specification Conformance" do
  it "parses and roundtrip-prints WASI 0.3 async interfaces, streams, futures, and resources" do
    wit = <<-WIT
    package wasi:http@0.3.0;

    interface types {
      resource fields {
        constructor();
        get: func(name: string) -> list<list<u8>>;
        append: func(name: string, value: list<u8>) -> result<_, error-context>;
      }

      record request {
        headers: own<fields>,
        body: stream<u8>,
        trailers: future<option<own<fields>>>,
      }

      handle: async func(req: request) -> result<request, error-context>;
    }

    world proxy {
      import types;
      export types;
    }
    WIT

    tokens = Awsm::Component::WIT::Lexer.new(wit).tokenize
    doc = Awsm::Component::WIT::Parser.new(tokens).parse
    doc.package.should_not be_nil
    doc.items.size.should eq(2)

    printed = Awsm::Component::WIT::Printer.new.print(doc)
    printed.should contain("async func")
    printed.should contain("stream<u8>")
    printed.should contain("future<option<own<fields>>>")

    # Roundtrip parse of printed output succeeds cleanly
    tokens2 = Awsm::Component::WIT::Lexer.new(printed).tokenize
    doc2 = Awsm::Component::WIT::Parser.new(tokens2).parse
    doc2.items.size.should eq(2)
  end

  it "raises WIT::ParseError on malformed syntax" do
    tokens = Awsm::Component::WIT::Lexer.new("interface broken { foo: func( -> }").tokenize
    expect_raises(Awsm::Component::WIT::ParseError) do
      Awsm::Component::WIT::Parser.new(tokens).parse
    end
  end
end
