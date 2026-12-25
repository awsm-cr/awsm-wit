# Compares awsm-wit with wasm-tools on real WIT packages.
#
#     crystal build conformance/wit_runner.cr -o wit_runner
#     crystal run conformance/run.cr -- ./wit_runner
#
# README.md says where the packages come from, and what is checked. Any failure fails the
# run. Needs git, and `wasm-tools` on PATH (or WASM_TOOLS).
require "awsm-ast/conformance/driver"
require "json"
require "./corpus"
require "./resolved_packages"

# Results of wasm-tools: what it resolved a package to, or the first line of its error.
alias Resolved = JSON::Any | String

class Comparison
  KINDS = %w(rejected resolved printed written encoded decoded)
  # Processes of the runner. Each answers many jobs.
  BATCHES = 6

  @valid : Array(Corpus::Package)
  @invalid : Array(Corpus::Package)
  # What wasm-tools makes of the valid packages, by name.
  @expected = {} of String => JSON::Any
  # What went wrong, by package and kind of check. Nil for checks that succeeded.
  @results = {} of {String, String} => String?

  def initialize(@runner : String, @tools : String, @work : String, @jobs : Int32, @timeout : Time::Span, packages : Array(Corpus::Package))
    @valid, @invalid = packages.partition(&.valid)
  end

  # Checks everything. Returns whether all of it is as it should be.
  def run : Bool
    resolve
    encodings = Driver.map(@valid, @jobs) { |package| {package.name, encode(package)} }.to_h
    copies = copy_sources
    answers = ask(jobs(encodings, copies))
    @invalid.each { |package| record(package, "rejected", rejection(answers["rejected #{package.name}"])) }
    @valid.each { |package| record(package, "resolved", compare(answers["resolved #{package.name}"], @expected[package.name])) }
    check_printed(copies, answers)
    check(@valid, "written") { |package| same(output(package, "written.wit"), nil, @expected[package.name]) }
    check(@valid, "encoded") { |package| encodings[package.name] || same(output(package, "wasm"), nil, own_reading(package)) }
    check(@valid, "decoded") do |package|
      wanted = own_reading(package)
      answer = answers["resolved #{package.name}"]
      next encodings[package.name] if encodings[package.name]
      compare(answers["decoded #{package.name}"], wanted) || compare(answer, wanted, "decoded")
    end
    report
  end

  # Has wasm-tools resolve the packages that come without a result. Some releases of WASI
  # refer to versions that they do not contain, so those are invalid.
  private def resolve : Nil
    resolved = Driver.map(@valid, @jobs) do |package|
      path = package.expected
      path ? JSON.parse(File.read(path)) : read(package.path, package.features)
    end
    valid = [] of Corpus::Package
    @valid.zip(resolved) do |package, result|
      if result.is_a?(String)
        puts "#{package.name} is invalid: #{result}"
        @invalid << package
      else
        @expected[package.name] = result
        valid << package
      end
    end
    @valid = valid
  end

  # What wasm-tools says about a package.
  private def read(path : String, features : Array(String)?) : Resolved
    outcome = Driver.run(@tools, ["component", "wit", path, "--json"] + flags(features), timeout: 1.minute)
    outcome.success? ? JSON.parse(outcome.output) : outcome.error.strip.lines.first? || outcome.ending
  end

  private def flags(features : Array(String)?) : Array(String)
    return ["--all-features"] unless features
    features.empty? ? features : ["--features", features.join(',')]
  end

  # Has wasm-tools encode a package. Returns the error if there is one.
  private def encode(package : Corpus::Package) : String?
    outcome = Driver.run(@tools, ["component", "wit", package.path, "--wasm", "-o", output(package, "reference.wasm")] + flags(package.features), timeout: 1.minute)
    "wasm-tools cannot encode it: #{outcome.error.strip.presence || outcome.ending}" unless outcome.success?
  end

  @readings = {} of String => Resolved

  # What wasm-tools reads from its own encoding of a package.
  private def own_reading(package : Corpus::Package) : Resolved
    @readings[package.name] ||= read(output(package, "reference.wasm"), nil)
  end

  # Where something that is made of a package goes. What an earlier run has left there does
  # not count.
  private def output(package : Corpus::Package, extension : String) : String
    path = File.join(@work, "outputs", extension, "#{package.name}.#{extension}")
    Dir.mkdir_p(File.dirname(path))
    File.write(path, "") if @blank.add?(path)
    path
  end

  @blank = Set(String).new

  # Places for the printed files of all packages that consist of text, by package. Each
  # file has the original and where to print it.
  private def copy_sources : Hash(Corpus::Package, Array({String, String}))
    texts = @valid.select { |package| File.directory?(package.path) || package.path.ends_with?(".wit") }
    texts.to_h do |package|
      target = printed(package)
      files = Dir.exists?(package.path) ? Dir.glob(File.join(package.path, "**", "*")).select { |path| File.file?(path) } : [package.path]
      copies = files.map { |path| {path, target + path.lchop(package.path)} }
      copies.each do |path, copy|
        Dir.mkdir_p(File.dirname(copy))
        # Dependencies can be binary packages, too.
        path.ends_with?(".wit") ? File.write(copy, "") : FileUtils.cp(path, copy)
      end
      {package, copies.select { |path, _| path.ends_with?(".wit") }}
    end
  end

  private def printed(package : Corpus::Package) : String
    path = File.join(@work, "printed", package.name)
    File.file?(package.path) ? "#{path}.wit" : path
  end

  # Everything that the runner has to do, by a name for its answer.
  private def jobs(encodings : Hash(String, String?), copies : Hash(Corpus::Package, Array({String, String}))) : Hash(String, String)
    jobs = {} of String => String
    @valid.each do |package|
      jobs["resolved #{package.name}"] = {path: package.path, features: package.features, encode: output(package, "wasm"), write: output(package, "written.wit")}.to_json
      jobs["decoded #{package.name}"] = {path: output(package, "reference.wasm"), features: [] of String}.to_json unless encodings[package.name]
    end
    @invalid.each { |package| jobs["rejected #{package.name}"] = {path: package.path, features: package.features}.to_json }
    copies.each_value { |files| files.each { |path, copy| jobs["printed #{copy}"] = {print: path}.to_json } }
    jobs
  end

  # Has the runner answer all jobs. One that crashes or hangs only fails its own.
  private def ask(jobs : Hash(String, String)) : Hash(String, JSON::Any)
    batches = Array.new(BATCHES) { [] of {String, String} }
    jobs.each_with_index { |job, index| batches[index % BATCHES] << job }
    answers = {} of String => JSON::Any
    Driver.map(batches, @jobs) do |batch|
      until batch.empty?
        outcome = Driver.run(@runner, input: batch.join { |_, job| "#{job}\n" }, timeout: @timeout)
        lines = outcome.output.lines(chomp: false).select(&.ends_with?('\n')).first(batch.size)
        lines.each_with_index { |line, index| answers[batch[index][0]] = JSON.parse(line) }
        break if lines.size == batch.size && outcome.success?
        lines.pop if lines.size == batch.size
        answers[batch[lines.size][0]] = JSON.parse({crash: "the runner stopped early (#{outcome.ending})"}.to_json)
        batch = batch[lines.size + 1..]
      end
    end
    answers
  end

  private def rejection(answer : JSON::Any) : String?
    answer["crash"]?.try(&.as_s) || ("accepted" unless answer["error"]?)
  end

  # Compares *field* of an answer with what wasm-tools says.
  private def compare(answer : JSON::Any, expected : Resolved, field : String = "packages") : String?
    return "wasm-tools cannot read its own encoding: #{expected}" if expected.is_a?(String)
    return answer["crash"]?.try(&.as_s) || "rejected: #{answer["error"]?}" unless packages = answer[field]?
    Difference.find(packages, ResolvedPackages.packages(expected))
  end

  # Whether wasm-tools reads the same from *path* as it should.
  private def same(path : String, features : Array(String)?, expected : Resolved) : String?
    return "wasm-tools cannot read its own encoding: #{expected}" if expected.is_a?(String)
    actual = read(path, features)
    return "wasm-tools rejects it: #{actual}" if actual.is_a?(String)
    Difference.find(ResolvedPackages.packages(actual), ResolvedPackages.packages(expected))
  end

  private def check_printed(copies : Hash(Corpus::Package, Array({String, String})), answers : Hash(String, JSON::Any)) : Nil
    check(copies.keys, "printed", after: nil) do |package|
      problems = copies[package].compact_map do |_, copy|
        answer = answers["printed #{copy}"]
        text = answer["text"]?
        next answer["crash"]?.try(&.as_s) || answer["error"].as_s unless text
        File.write(copy, text.as_s)
        nil
      end
      problems.first? || same(printed(package), package.features, @expected[package.name])
    end
  end

  # Checks packages in one way. That makes no sense if they failed the check *after* which
  # it comes.
  private def check(packages : Array(Corpus::Package), kind : String, after : String? = "resolved", &block : Corpus::Package -> String?) : Nil
    problems = Driver.map(packages, @jobs) do |package|
      after && @results[{package.name, after}] ? "not checked, because it was not #{after}" : block.call(package)
    end
    packages.zip(problems) { |package, problem| record(package, kind, problem) }
  end

  private def record(package : Corpus::Package, kind : String, problem : String?) : Nil
    @results[{package.name, kind}] = problem
  end

  private def report : Bool
    @results.to_a.sort_by(&.[0]).each { |(name, kind), problem| puts "FAIL #{name} (#{kind}): #{problem}" if problem }
    groups = @results.group_by { |(name, kind), _| {name.partition('/')[0], kind} }
    %w(ui interfaces components wasi).each do |group|
      KINDS.each do |kind|
        next unless results = groups[{group, kind}]?
        puts "%-12s%-10s%5d/%d" % {"#{group}/", kind, results.count(&.[1].nil?), results.size}
      end
      Driver.fail("nothing was compared of #{group}") unless groups.has_key?({group, "decoded"})
    end
    @results.each_value.all?(&.nil?)
  end
end

timeout, jobs, work = 30.seconds, System.cpu_count.to_i, File.join(__DIR__, ".work")
parser = OptionParser.new do |options|
  options.banner = "Usage: run RUNNER [options], where RUNNER is built from conformance/wit_runner.cr"
  options.on("--timeout SECONDS", "for each batch of packages (30)") { |seconds| timeout = seconds.to_f.seconds }
  options.on("--work DIRECTORY", "where packages and results go") { |directory| work = directory }
  options.on("-j N", "processes at a time") { |number| jobs = number.to_i }
end
parser.parse
runner = File.expand_path(ARGV[0]? || Driver.fail(parser.to_s))
tools = Driver.tool("WASM_TOOLS", "wasm-tools")
Driver.locked(work) do |place|
  exit 1 unless Comparison.new(runner, tools, place, jobs, timeout, Corpus.packages(place)).run
end
