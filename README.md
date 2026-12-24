# awsm-wit

> [!WARNING]
> **Experimental.** It does **not** yet parse the official WASI WIT packages, and some inputs make the parser loop forever.

[![CI](https://github.com/awsm-cr/awsm-wit/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-wit/actions/workflows/ci.yml)

Zero-dependency **WebAssembly Interface Types (WIT 0.2 & 0.3)** lexer, AST, recursive-descent parser, and formatter/printer in pure Crystal.

Use `awsm-wit` to parse, inspect, validate syntax, format, or generate Crystal/guest bindings from `.wit` interface definitions without pulling in any WebAssembly binary or runtime dependencies.

## Features & Capabilities

- **Complete WIT 0.2 & 0.3 Grammar**:
  - `package` declarations with namespaces, names, and SemVer versions (`package wasi:http@0.3.0;`)
  - `interface` and `world` declarations (`import`, `export`, `use`, `include`)
  - **WASI 0.3 Async & Concurrency Types**: `async func`, `stream<T>`, `future<T>`, `error-context`
  - **Resources**: `resource` blocks with `constructor(...)`, `static func(...)`, instance methods, `async` methods, and `own<T>` / `borrow<T>` handle types
  - **Compound & Primitive Types**: `record`, `variant`, `enum`, `flags`, `tuple`, `list<T>`, `option<T>`, `result<T, E>` (including `result<_, E>` and `result`), and all scalar primitives (`bool`, `u8..u64`, `s8..s64`, `f32`, `f64`, `char`, `string`)
  - Doc comment preservation (`///`) and kebab-case / `%escaped` identifiers
- **Lossless Formatting (`Awsm::Component::WIT::Printer`)**:
  - Pretty-prints `WIT::AST::Document` back to canonical, roundtrip-parseable `.wit` source
- **Structured Errors**:
  - Raises `Awsm::Component::WIT::ParseError` with line and column numbers on syntax errors

## Installation

Add `awsm-wit` to your `shard.yml`:

```yaml
dependencies:
  awsm-wit:
    github: awsm-cr/awsm-wit
```

Run `shards install`.

## Usage

### Parsing and Inspecting a WIT 0.3 File

```crystal
require "awsm-wit"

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

puts "Package: #{doc.package.try(&.to_s)}"
doc.items.each do |item|
  case item
  when Awsm::Component::WIT::AST::Interface
    puts "Interface: #{item.name} (#{item.items.size} items)"
  when Awsm::Component::WIT::AST::World
    puts "World: #{item.name} (#{item.items.size} items)"
  end
end
```

### Pretty-Printing / Formatting WIT

```crystal
formatted = Awsm::Component::WIT::Printer.new.print(doc)
puts formatted
```

## Development & Testing

```bash
crystal spec
crystal tool format --check
```

## License

MIT — see [LICENSE](LICENSE).
