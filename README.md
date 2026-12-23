# awsm-wit

[![CI](https://github.com/awsm-cr/awsm-wit/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-wit/actions/workflows/ci.yml)

Zero-dependency WebAssembly Interface Types (**WIT 0.2 & 0.3**) lexer, AST, parser, and printer for Crystal — supporting `async func`, `stream<T>`, `future<T>`, `error-context`, `resource` (`constructor`, `static`, methods), `own<T>`, `borrow<T>`, records, variants, flags, enums, and worlds.

Part of the [`awsm-cr`](https://github.com/awsm-cr) ecosystem.

## Installation

```yaml
dependencies:
  awsm-wit:
    github: awsm-cr/awsm-wit
```

## Usage

```crystal
require "awsm-wit"

wit = <<-WIT
package example:greeter@0.3.0;

interface greet {
  say-hello: async func(name: string) -> result<string, error-context>;
}
WIT

tokens = Awsm::Component::WIT::Lexer.new(wit).tokenize
doc = Awsm::Component::WIT::Parser.new(tokens).parse
puts Awsm::Component::WIT::Printer.new.print(doc)
```

## License

MIT — see [LICENSE](LICENSE).
