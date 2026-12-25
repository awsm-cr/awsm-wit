require "spec"

# `crystal spec -Dmt` spreads the fibers of the specs over several threads.
{% if flag?(:mt) %}
  Fiber::ExecutionContext.default.resize(4)
{% end %}

require "file_utils"
require "../src/awsm-wit"

include Awsm::Component

# Prints what a text means after its names were resolved.
def resolved(text : String, features : Array(String)? = nil) : String
  WIT::Printer.print(WIT.parse(text, features: features))
end

def expect_error(message : String | Regex, text : String, features : Array(String)? = nil, error : Exception.class = WIT::ResolutionError) : Nil
  expect_raises(error, message) { WIT.parse(text, features: features) }
end

# Yields a directory with the given files.
def with_files(files : Hash(String, String | Bytes), & : Path ->) : Nil
  directory = Path[File.tempname("awsm-wit")]
  files.each do |name, content|
    Dir.mkdir_p((directory / name).parent)
    File.write(directory / name, content)
  end
  yield directory
ensure
  FileUtils.rm_rf(directory) if directory
end
