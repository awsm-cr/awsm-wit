module Awsm::Component::WIT
  # Resolves functions against the types around them.
  #
  # :nodoc:
  class FunctionResolver
    def initialize(@scope : TypeScope, @gates : Gates)
    end

    private def fail(message : String, function : AST::Function) : NoReturn
      raise ResolutionError.new(message, function.name.position.location)
    end

    # The active methods, static functions and constructors of all resources.
    def methods : Array(Function)
      @scope.resources.flat_map do |type, definition|
        active(definition.methods).map { |method| resolve(method, type) }
      end
    end

    # The functions whose features are active.
    def active(functions : Array(AST::Function)) : Array(AST::Function)
      functions.each { |function| @scope.check_names(function) }
      functions.select { |function| @gates.active?(function.metadata, function.name.position) }
    end

    def resolve(function : AST::Function, resource : TypeDef? = nil) : Function
      kind = case
             when resource.nil?        then Function::Kind::Freestanding
             when function.constructor then Function::Kind::Constructor
             when function.static      then Function::Kind::Static
             else                           Function::Kind::Method
             end
      fail("only functions of resources can be static", function) if function.static && resource.nil?
      check_accessor(function)
      result = resource && kind.constructor? ? constructed(function, resource) : @scope.resolve(function.result)
      fail("function `#{function.name}` cannot return a borrowed handle", function) if result && borrows?(result)
      Function.new(kind.constructor? ? nil : function.name.name, function.metadata, params(function, kind.method? ? resource : nil), result,
        async: function.async, kind: kind, accessor: function.accessor, resource: resource)
    end

    private def params(function : AST::Function, receiver : TypeDef?) : Array(Param)
      names = UniqueNames.new("parameter")
      params = [] of Param
      if receiver
        names.add("self")
        params << Param.new("self", BorrowType.new(receiver))
      end
      function.params.each do |param|
        names.add(param.name)
        params << Param.new(param.name.name, @scope.resolve(param.type))
      end
      params
    end

    private def constructed(function : AST::Function, resource : TypeDef) : Type
      own = OwnType.new(resource)
      return own unless type = function.result
      result = @scope.resolve(type).as?(ResultType) || fail("a constructor can only return a `result`", function)
      fail("the constructor of `#{resource.name}` must return it", function) unless result.ok == own
      result
    end

    private def check_accessor(function : AST::Function) : Nil
      case function.accessor
      in .none? then nil
      in .get?
        fail("getter `#{function.name}` cannot have parameters", function) unless function.params.empty?
        fail("getter `#{function.name}` must return a value", function) unless function.result
      in .set?
        fail("setter `#{function.name}` must have one parameter", function) unless function.params.size == 1
        result = function.result
        fail("setter `#{function.name}` can only return a `result` without a value", function) unless result.nil? || (result.is_a?(AST::ResultType) && result.ok.nil?)
      end
    end

    private def borrows?(type : Type) : Bool
      found = false
      TypeDef.each_name(type) { |named, handle| found ||= handle ? handle.is_a?(BorrowType) : named.borrows? }
      found
    end
  end
end
