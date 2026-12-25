require "awsm-ast/conformance/driver"
require "file_utils"

# The WIT packages that awsm-wit is compared with wasm-tools on. All are pinned.
module Corpus
  extend self

  TOOLS      = {"bytecodealliance/wasm-tools", "9929c14cfcaf56a0024eb43f7e41495bcda14cbc"} # v1.264.0
  UI         = "crates/wit-parser/tests/ui"
  INTERFACES = "crates/wit-component/tests/interfaces"
  COMPONENTS = "crates/wit-component/tests/components"
  WASI       = "WebAssembly/WASI"
  RELEASES   = {
    "v0.2.0"  => "70214b878af4ce45889b4ad9d26a7ac98db8931b",
    "v0.2.1"  => "f922a15d49f9e79e9184b5da6eca7a6f863981df",
    "v0.2.2"  => "8777909de3d1cb5cdaee16f98d76c572d4b88b16",
    "v0.2.3"  => "d93b745005555dd952fa22956c48df7bb37f822d",
    "v0.2.4"  => "980ca88612e567d41d50edac9d67ae2717f0ab18",
    "v0.2.5"  => "350457d624159902088c45e08d434d76575635fa",
    "v0.2.6"  => "3e5d10e2c785e82341e9c29e37e5b3d090e1f8ec",
    "v0.2.7"  => "8a69f1ed6ce7bfd3cfe72270b787d4d4598b721d",
    "v0.2.8"  => "b26023f7d540bc7f0faae24052ca887421541acf",
    "v0.2.9"  => "34c0258951fbd31b2e7591c5d4cdc5ebc760bcfc",
    "v0.2.10" => "35ff7b69b337dc706b81a30d3025de5e4d1b10f1",
    "v0.2.11" => "ed73919426173babd88ae145e31deca3d484bbd0",
    "v0.2.12" => "281ba75fafcd50961ef55f9e52747afcc9b71ede",
    "v0.3.0"  => "3ee2a590c766594ae44a54730fc74fc27da5c609",
    "v0.3.1"  => "59e48bfe3fae9bf2480eb15abd8f55999eb3b395",
    "v0.3.2"  => "bdadbbb8cadd287cc5014c4b5a0bf76efc60291c",
    "v0.3.3"  => "b21c0a17b777e13af68e2a34dd4e3b4ec4523b3e",
  }
  # These modules have memories with custom page sizes. That is a proposal, not part of
  # WebAssembly 3.0, and has nothing to do with WIT.
  EXCLUDED = %w(adapt-custom-page-sizes custom-page-sizes)

  # A package at *path*, a file or directory. All features are active unless they are
  # named. *expected* is a file with what it resolves to, if it comes with one.
  record Package, name : String, path : String, features : Array(String)?, valid : Bool = true, expected : String? = nil

  # Fetches everything that is missing, and returns all packages.
  def packages(work : String) : Array(Package)
    tools = Driver.checkout(work, TOOLS[0], TOOLS[1], [UI, INTERFACES, COMPONENTS])
    found = parser_tests(File.join(tools, UI)) + interfaces(File.join(tools, INTERFACES)) + components(File.join(tools, COMPONENTS))
    releases = Driver.map(RELEASES, 4) { |release, commit| {release, Driver.checkout(File.join(work, "wasi", release), WASI, commit)} }
    releases.each { |release, checkout| found.concat(assemble(work, release, checkout)) }
    found
  end

  # The directories of wit-component's tests.
  def component_tests(work : String) : Array(String)
    tools = Driver.checkout(work, TOOLS[0], TOOLS[1], [UI, INTERFACES, COMPONENTS])
    children(File.join(tools, COMPONENTS)).reject { |path| File.basename(path).in?(EXCLUDED) }
  end

  # Tests of the reference parser: what comes with a result is valid, and what is in
  # `parse-fail` is not.
  private def parser_tests(directory : String) : Array(Package)
    valid = children(directory).select(&.ends_with?(".wit.json")).map do |expected|
      base = expected.rchop(".wit.json")
      path = {"#{base}.wit", base, "#{base}.wat"}.find { |path| File.exists?(path) } || Driver.fail("nothing belongs to #{expected}")
      Package.new("ui/#{File.basename(base)}", path, ["active"], expected: expected)
    end
    invalid = children(File.join(directory, "parse-fail")).reject(&.ends_with?(".result")).map do |path|
      Package.new("ui/parse-fail/#{File.basename(path, ".wit")}", path, ["active"], valid: false)
    end
    valid + invalid
  end

  private def interfaces(directory : String) : Array(Package)
    paths = children(directory).select { |path| File.directory?(path) || path.ends_with?(".wit") || path.ends_with?(".wat") }
    paths.map { |path| Package.new("interfaces/#{File.basename(path)}", path, [] of String) }
  end

  private def components(directory : String) : Array(Package)
    children(directory).compact_map do |test|
      name, path = File.basename(test), File.join(test, "component.wat")
      Package.new("components/#{name}", path, [] of String) if File.exists?(path) && !name.in?(EXCLUDED)
    end
  end

  # Gives each package of a release a directory with all others in `deps`.
  private def assemble(work : String, release : String, checkout : String) : Array(Package)
    layouts(checkout).flat_map do |variant, sources|
      sources.map do |name, source|
        target = File.join(work, "packages", release, variant, name)
        copy(source, target)
        sources.each { |other, path| copy(path, File.join(target, "deps", other)) unless other == name }
        Package.new("wasi/#{release}/#{variant}/#{name}", target, nil)
      end
    end
  end

  # Directories with the packages of a release by name. There can be several variants, such
  # as one for each preview.
  private def layouts(checkout : String) : Hash(String, Hash(String, String))
    found = Hash(String, Hash(String, String)).new { |hash, variant| hash[variant] = {} of String => String }
    Dir.glob(File.join(checkout, "**", "*.wit")).map { |path| File.dirname(path) }.uniq!.sort!.each do |directory|
      parts = Path[directory].relative_to(checkout).parts
      found[parts[2]? || parts[0]][parts[1]] = directory
    end
    found
  end

  private def copy(source : String, target : String) : Nil
    Dir.mkdir_p(target)
    Dir.glob(File.join(source, "*.wit")) { |path| FileUtils.cp(path, target) }
  end

  private def children(directory : String) : Array(String)
    Dir.children(directory).sort!.map { |name| File.join(directory, name) }
  end
end
