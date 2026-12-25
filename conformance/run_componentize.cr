# Compares the components that awsm-wit makes of core modules with those of wasm-tools.
#
#     crystal build conformance/componentize.cr -o componentize
#     crystal run conformance/run_componentize.cr -- ./componentize
#
# - `cases`: the tests of `wit-component`, which is what `wasm-tools component new` uses.
#   The component must be valid and have the same world and canonical definitions as the
#   one that comes with the test. Modules that do not fit their world must be rejected.
# - `dummies`: a module that does nothing for each world of these tests, as made by
#   `wasm-tools component embed --dummy-names`: with functions that are called
#   synchronously, asynchronously with callbacks, and without them.
#
# Any difference fails the run, and so does an unsupported case that works. Needs git, and
# `wasm-tools` on PATH (or WASM_TOOLS). All inputs are pinned.
require "awsm-ast/conformance/driver"
require "json"
require "./corpus"

class Failed < Exception
end

class Comparison
  STYLES  = {"sync" => [] of String, "callback" => ["--async-callback"], "stackful" => ["--async-stackful"]}
  TIMEOUT = 1.minute
  # Exit code of componentize.cr for modules that it rejects.
  REJECTED = 3

  # What the module must be rejected with if a test needs something that awsm-wit does not
  # support.
  UNSUPPORTED = {
    /cm64-.*/                                                         => "modules with a 64-bit memory are not supported",
    /cm32-names|deduplicate-imports/                                  => "a style of names that is not supported",
    /import-memory.*|realloc-shim-import-memory/                      => "but can only import functions",
    /wasm-init-task|realloc-task-hook.*|return-call-ref-realloc-shim/ => "threads are not supported",
    /threading/                                                       => "imports `[thread-new-indirect",
    /threading-wasm-ld-symbols.*/                                     => "imports `__wasm_get_",
  }

  # A world of a test's WIT files, and how its functions are called.
  record Dummy, test : String, world : String, style : String do
    def name : String
      "#{File.basename(test)} #{world} #{style}"
    end
  end

  def initialize(@runner : String, @tools : String, @work : String, @jobs : Int32)
  end

  # Checks all *tests* and their worlds. Returns whether everything is as it should be.
  def run(tests : Array(String)) : Bool
    cases = report("cases", tests, ->(test : String) { File.basename(test) }) { |test| check_case(test) }
    dummies = Driver.map(tests, @jobs) { |test| dummies(test) }.flatten
    report("dummies", dummies, ->(dummy : Dummy) { dummy.name }) { |dummy| check_dummy(dummy) } && cases
  end

  # Prints how many had which result, and what failed.
  private def report(title : String, items : Array(T), name : T -> String, &block : T -> String) : Bool forall T
    results = Driver.map(items, @jobs) do |item|
      {block.call(item), nil}
    rescue failure : Failed
      {"FAILED", "FAILED #{name.call(item)}: #{failure.message}"}
    end
    results.each { |_, problem| puts problem if problem }
    counts = results.map(&.[0]).tally
    puts "#{title}: #{counts.to_a.sort.join(", ") { |result, count| "#{count} #{result}" }}"
    !counts.has_key?("FAILED") && counts.has_key?("same")
  end

  private def check_case(test : String) : String
    name, wat = File.basename(test), File.join(test, "module.wat")
    return "libraries (not run: they need a dynamic linker)" unless File.exists?(wat)
    core, component = place(name, "core.wasm"), place(name, "component.wasm")
    embed(test, wat, core)
    adapters = Dir.glob(File.join(test, "adapt-*.wat")).sort!.map do |path|
      output = place(name, "#{File.basename(path)}.wasm")
      embed(test, path, output)
      "#{adapter_name(path)}=#{output}"
    end
    command = [core, component] + adapters
    if name.starts_with?("error-")
      execute(@runner, command, REJECTED)
      return "rejected"
    end
    if unsupported = UNSUPPORTED.find { |pattern, _| name.matches_full?(pattern) }
      answer = execute(@runner, command, REJECTED)
      raise Failed.new("should be rejected with #{unsupported[1].inspect}, not #{answer.inspect}") unless answer.includes?(unsupported[1])
      return "unsupported"
    end
    execute(@runner, command)
    compare(component, File.join(test, "component.wat"))
  end

  private def dummies(test : String) : Array(Dummy)
    json = JSON.parse(Driver.run!(@tools, ["component", "wit", "--json", "--all-features", test], timeout: TIMEOUT).output)
    json["packages"].as_a.last["worlds"].as_h.keys.flat_map { |world| STYLES.keys.map { |style| Dummy.new(test, world, style) } }
  end

  private def check_dummy(dummy : Dummy) : String
    name = dummy.name.gsub(' ', '-')
    core, expected, component = {"core", "expected", "component"}.map { |file| place(name, "#{file}.wasm") }
    execute(@tools, ["component", "embed", "--dummy-names", "legacy", *STYLES[dummy.style], "--all-features", "--world", "%#{dummy.world}", dummy.test, "-o", core])
    begin
      execute(@tools, ["component", "new", core, "-o", expected])
    rescue Failed
      execute(@runner, [core, component], REJECTED)
      return "rejected"
    end
    execute(@runner, [core, component])
    compare(component, expected)
  end

  # Whether a component is valid, and has the same world and canonical definitions as the
  # one of wasm-tools.
  private def compare(component : String, expected : String) : String
    execute(@tools, ["validate", "--features", "all", component])
    worlds = {component, expected}.map { |path| execute(@tools, ["component", "wit", path]) }
    raise Failed.new("the worlds differ:\n#{difference(*worlds)}") unless worlds[0] == worlds[1]
    ours, theirs = canonical_definitions(component), canonical_definitions(expected)
    raise Failed.new("canonical definitions differ: wasm-tools has #{theirs.to_a - ours.to_a}, awsm-wit has #{ours.to_a - theirs.to_a}") unless ours == theirs
    "same"
  end

  # Lines that only one of two texts has.
  private def difference(ours : String, theirs : String) : String
    ours, theirs = ours.lines, theirs.lines
    ((theirs - ours).map { |line| "-#{line}" } + (ours - theirs).map { |line| "+#{line}" }).join('\n').presence || "in the order of their lines"
  end

  # Counts the canonical definitions of a component by what they do. How they find memory
  # is left out, as awsm-wit also says so where it is not needed.
  private def canonical_definitions(component : String) : Hash(String, Int32)
    found = execute(@tools, ["print", component]).each_line.compact_map do |line|
      next unless match = line.match(/\(canon ([a-z.-]+)(.*)/)
      options = match[2].scan(/ async\b|\(callback|\(post-return/).map(&.[0].lstrip(" ("))
      [match[1], *options.sort!].join(' ')
    end
    # Functions that are imported in two versions may be lowered once or twice.
    found.to_a.tally.to_h { |name, count| {name, name.starts_with?("lower") ? 1 : count} }
  end

  # Adds the metadata, for the world that is named like the module.
  private def embed(test : String, wat : String, output : String) : Nil
    execute(@tools, ["component", "embed", test, wat, "--world", File.basename(wat, ".wat"), "-o", output])
  end

  # What an adapter is called: the comment at its beginning says so, or its file.
  private def adapter_name(path : String) : String
    File.each_line(path) do |line|
      line = line.strip
      line.lchop?(";; module name: ").try { |name| return name }
      break unless line.empty? || line.starts_with?(";;")
    end
    File.basename(path, ".wat").lchop("adapt-")
  end

  # Path of a file that belongs to a test. What an earlier run has left there does not
  # count.
  private def place(test : String, file : String) : String
    path = File.join(@work, "out", test, file)
    Dir.mkdir_p(File.dirname(path))
    File.write(path, "")
    path
  end

  # Runs a program, which has to exit as expected, and returns what it prints.
  private def execute(program : String, arguments : Array(String), code : Int32 = 0) : String
    outcome = Driver.run(program, arguments, timeout: TIMEOUT)
    return outcome.output if outcome.status.try(&.exit_code?) == code
    raise Failed.new("#{File.basename(program)} #{arguments[0]} ended with #{outcome.ending}: #{(outcome.error.presence || outcome.output).strip}")
  end
end

only, jobs, work = "", System.cpu_count.to_i, File.join(__DIR__, ".work")
parser = OptionParser.new do |options|
  options.banner = "Usage: run_componentize RUNNER [options], where RUNNER is built from conformance/componentize.cr"
  options.on("--only TEXT", "only tests whose name contains this") { |text| only = text }
  options.on("--work DIRECTORY", "where tests and components go") { |directory| work = directory }
  options.on("-j N", "processes at a time") { |number| jobs = number.to_i }
end
parser.parse
runner = File.expand_path(ARGV[0]? || Driver.fail(parser.to_s))
tools = Driver.tool("WASM_TOOLS", "wasm-tools")
tests = Driver.locked(work) { |place| Corpus.component_tests(place) }.select { |test| File.basename(test).includes?(only) }
Driver.locked(File.join(work, "componentize")) do |place|
  exit 1 unless Comparison.new(runner, tools, place, jobs).run(tests)
end
