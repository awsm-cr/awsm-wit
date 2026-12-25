require "../src/awsm-wit"

# Makes a component from a core module, or prints why that is not possible.
# usage: componentize INPUT OUTPUT [NAME=ADAPTER]...
adapters = ARGV[2..].to_h do |argument|
  name, _, path = argument.partition('=')
  {name, File.open(path, &.getb_to_end)}
end
begin
  core = File.open(ARGV[0], &.getb_to_end)
  File.write(ARGV[1], Awsm::Component::WIT::Componentizer.componentize(core, adapters))
rescue error : Awsm::Error::Base
  puts error.message
  exit 3
end
