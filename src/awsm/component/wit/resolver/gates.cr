module Awsm::Component::WIT
  # Decides which gated definitions of a package exist.
  #
  # :nodoc:
  class Gates
    @version : Semver::Version?

    # `features` are the unstable features to enable, or nil to enable all.
    def initialize(@package : PackageName, @features : Set(String)?)
      @version = @package.version.try { |version| Semver.parse(version) }
    end

    # Raises `ResolutionError` for a gate that makes no sense in the package.
    def active?(metadata : Metadata, position : Position) : Bool
      metadata.since.try { |since| check_since(since, position) }
      feature = metadata.unstable
      features = @features
      feature.nil? || features.nil? || features.includes?(feature)
    end

    private def check_since(text : String, position : Position) : Nil
      version = @version || raise ResolutionError.new("package `#{@package}` needs a version because it has gates with versions", position.location)
      since = Semver.parse(text)
      return unless since && since > version
      raise ResolutionError.new("version #{text} of package `#{@package}` is not released yet", position.location)
    end
  end
end
