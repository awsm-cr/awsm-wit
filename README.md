# awsm-wit

[![CI](https://github.com/awsm-cr/awsm-wit/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-wit/actions/workflows/ci.yml)

[WIT](https://github.com/WebAssembly/component-model/blob/5a1a972d35f3583bc818577cf787ecf21f8bc0a2/design/mvp/WIT.md) in pure Crystal: parses, resolves and prints packages, converts them from and to WebAssembly components, and makes components from core modules.

```yaml
dependencies:
  awsm-wit:
    github: awsm-cr/awsm-wit
    version: ~> 0.1.0
```

## Usage

`WIT.load` reads a file, or a directory with the package's `*.wit` files and its dependencies in `deps`. `WIT.parse` does the same for a string.

```crystal
require "awsm-wit"

resolution = Awsm::Component::WIT.parse(<<-WIT)
  package example:app@1.0.0;

  interface files {
    resource file {
      constructor(path: string);
      read: async func(size: u64) -> stream<u8>;
    }
  }

  world app {
    import files;
    export run: func();
  }
  WIT

resolution.world.imports.keys # => ["example:app/files@1.0.0"]
resolution.root.interfaces["files"].functions.each_value do |function|
  puts function.name # => [constructor]file, [method]file.read
end
```

In the result every name is linked to what it refers to, `include`s are expanded, and worlds import what their interfaces depend on. Invalid input raises `WIT::ParseError` or `WIT::ResolutionError`, which know the line and column.

Items behind `@unstable` are left out unless their feature is enabled: `WIT.load("wit", features: ["fancy"])`, or `features: nil` for all.

### Components

`WIT::Encoder` writes a package in the binary form that registries distribute. `WIT::Decoder` reads that form, and also the world of any other component. `WIT.load` accepts `*.wasm` and `*.wat` files as well, also in `deps`.

```crystal
File.write("app.wasm", Awsm::Component::WIT::Encoder.encode(resolution.root))
puts Awsm::Component::WIT::Printer.print(Awsm::Component::WIT.load("app.wasm"))
```

### Components from core modules

Compilers make core modules. `WIT::Componentizer` turns one that was written for a world, with bindings by [awsm-bindgen](https://github.com/awsm-cr/awsm-bindgen) or `wit-bindgen`, into a component:

```crystal
adapter = File.read("wasi_snapshot_preview1.reactor.wasm").to_slice
component = Awsm::Component::WIT::Componentizer.componentize(core, {"wasi_snapshot_preview1" => adapter})
```

This is what `wasm-tools component new` does. The adapters provide functions which the module imports, but which are not in its world, such as those of the first version of WASI; [wasmtime](https://github.com/bytecodealliance/wasmtime/releases) publishes some. A module that does not fit its world raises `WIT::ComponentizeError`.

Not supported, and rejected with an error: 64-bit memories, modules that import their memory, threads, the `cm32p2` style of names, and libraries for dynamic linking.

### Formatting

`WIT::Printer` also prints a file that was only parsed, for which no dependencies are needed. Comments that are not documentation are lost.

```crystal
file = Awsm::Component::WIT::Parser.parse(File.read("app.wit"), "app.wit")
puts Awsm::Component::WIT::Printer.print(file)
```

## Conformance

On every push, the results are compared with `wasm-tools` 1.264.0 for the tests of its parser and encoder and for the WASI packages of every release from 0.2.0 to 0.3.3. `WIT::Componentizer` is compared with `wasm-tools component new` for the tests of that. See [`conformance/`](conformance/README.md).

`union` types and nested namespaces and packages are supported as specified, although `wasm-tools` does not know them. Packages with such names have no binary form.

## Development

```bash
crystal spec
crystal spec -Dmt
crystal tool format --check
```

## License

MIT, see [LICENSE](LICENSE).
