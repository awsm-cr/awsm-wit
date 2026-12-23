require "./ast"

# WebAssembly Interface Types (WIT) AST pretty-printer.
module Awsm::Component::WIT
  # Printer for WIT (WebAssembly Interface Types) text format.
  #
  # Generates well-formatted WIT source code from AST nodes. The printer
  # handles indentation, comments, and proper spacing to produce readable output.
  #
  # ## Usage
  #
  # ```
  # # Build an AST
  # document = Awsm::Component::WIT::AST::Document.new
  # document.package = Awsm::Component::WIT::AST::Package.new("example", "demo", "0.1.0")
  # interface = Awsm::Component::WIT::AST::Interface.new("greeter")
  # interface.items << Awsm::Component::WIT::AST::Function.new(
  #   "greet",
  #   params: [Awsm::Component::WIT::AST::Param.new("name", Awsm::Component::WIT::AST::PrimitiveType::String)],
  #   results: [Awsm::Component::WIT::AST::PrimitiveType::String]
  # )
  # document.items << interface
  #
  # # Print to WIT format
  # printer = Awsm::Component::WIT::Printer.new
  # wit_source = printer.print(document)
  # ```
  #
  # The printer preserves documentation comments and formats code with
  # consistent indentation (default: 2 spaces per level).
  class Printer
    @indent_level : Int32
    @indent_string : String

    # Initializes a new `Printer` with the given indentation string.
    #
    # - `indent_string`: String repeated for each nesting level (defaults to two spaces `"  "`).
    def initialize(@indent_string = "  ")
      @indent_level = 0
    end

    # Formats an `AST::Document` into WIT source text.
    #
    # Emits the optional package declaration followed by all top-level items
    # separated by blank lines, preserving documentation comments and nested
    # indentation.
    #
    # - `doc`: The `AST::Document` to format.
    #
    # Returns the formatted WIT source `String`.
    #
    # ```
    # doc = Awsm::Component::WIT::AST::Document.new(
    #   package: Awsm::Component::WIT::AST::Package.new("example", "demo", "0.1.0")
    # )
    # Awsm::Component::WIT::Printer.new.print(doc) # => "package example:demo@0.1.0;\n\n"
    # ```
    def print(doc : AST::Document) : String
      String.build do |io|
        # Print package if present
        if pkg = doc.package
          print_package(io, pkg)
          io << "\n\n"
        end

        # Print top-level items
        doc.items.each_with_index do |item, index|
          print_top_level_item(io, item)
          io << "\n\n" unless index == doc.items.size - 1
        end
      end
    end

    # Print a package declaration
    private def print_package(io : IO, pkg : AST::Package) : Nil
      io << "package " << pkg.namespace << ":" << pkg.name
      if version = pkg.version
        io << "@" << version
      end
      io << ";"
    end

    # Print a top-level item
    private def print_top_level_item(io : IO, item : AST::TopLevelItem) : Nil
      case item
      when AST::Interface
        print_interface(io, item)
      when AST::World
        print_world(io, item)
      when AST::UseStatement
        print_use(io, item)
      end
    end

    # Print a use statement
    private def print_use(io : IO, use_stmt : AST::UseStatement) : Nil
      io << "use " << use_stmt.path
      unless use_stmt.items.empty?
        io << ".{" << use_stmt.items.join(", ") << "}"
      end
      io << ";"
    end

    # Print an interface
    private def print_interface(io : IO, interface : AST::Interface) : Nil
      print_doc_comment(io, interface.doc)
      io << "interface " << interface.name << " {\n"

      @indent_level += 1
      interface.items.each do |item|
        print_interface_item(io, item)
      end
      @indent_level -= 1

      io << "}"
    end

    # Print an interface item
    private def print_interface_item(io : IO, item : AST::InterfaceItem) : Nil
      case item
      when AST::TypeDef
        print_type_def(io, item)
      when AST::Function
        print_function(io, item)
      when AST::UseStatement
        indent(io)
        print_use(io, item)
        io << "\n"
      end
    end

    # Print a world
    private def print_world(io : IO, world : AST::World) : Nil
      print_doc_comment(io, world.doc)
      io << "world " << world.name << " {\n"

      @indent_level += 1
      world.items.each do |item|
        print_world_item(io, item)
      end
      @indent_level -= 1

      io << "}"
    end

    # Print a world item
    private def print_world_item(io : IO, item : AST::WorldItem) : Nil
      case item
      when AST::Import
        indent(io)
        io << "import " << item.name
        case type = item.type
        when AST::Function
          io << ": "
          print_function_signature(io, type)
        when AST::InterfaceRef
          io << ";"
        end
        io << "\n"
      when AST::Export
        indent(io)
        io << "export " << item.name
        case type = item.type
        when AST::Function
          io << ": "
          print_function_signature(io, type)
        when AST::InterfaceRef
          io << ";"
        end
        io << "\n"
      when AST::TypeDef
        print_type_def(io, item)
      when AST::UseStatement
        indent(io)
        print_use(io, item)
        io << "\n"
      end
    end

    # Print a type definition
    private def print_type_def(io : IO, typedef : AST::TypeDef) : Nil
      print_doc_comment(io, typedef.doc)

      case type = typedef.type
      when AST::RecordType
        indent(io)
        io << "record " << typedef.name << " {\n"
        @indent_level += 1
        type.fields.each do |field|
          print_field(io, field)
        end
        @indent_level -= 1
        indent(io)
        io << "}\n"
      when AST::VariantType
        indent(io)
        io << "variant " << typedef.name << " {\n"
        @indent_level += 1
        type.cases.each do |case_|
          print_case(io, case_)
        end
        @indent_level -= 1
        indent(io)
        io << "}\n"
      when AST::EnumType
        indent(io)
        io << "enum " << typedef.name << " {\n"
        @indent_level += 1
        type.cases.each do |case_name|
          indent(io)
          io << case_name << ",\n"
        end
        @indent_level -= 1
        indent(io)
        io << "}\n"
      when AST::FlagsType
        indent(io)
        io << "flags " << typedef.name << " {\n"
        @indent_level += 1
        type.flags.each do |flag|
          indent(io)
          io << flag << ",\n"
        end
        @indent_level -= 1
        indent(io)
        io << "}\n"
      when AST::ResourceType
        indent(io)
        io << "resource " << typedef.name << " {\n"
        @indent_level += 1
        type.methods.each do |method|
          print_resource_method(io, method)
        end
        @indent_level -= 1
        indent(io)
        io << "}\n"
      else
        # Simple type alias
        indent(io)
        io << "type " << typedef.name << " = "
        print_type(io, typedef.type)
        io << ";\n"
      end
    end

    # Print a function
    private def print_function(io : IO, func : AST::Function) : Nil
      print_doc_comment(io, func.doc)
      indent(io)
      io << func.name << ": "
      print_function_signature(io, func)
      io << "\n"
    end

    # Print a function signature
    private def print_function_signature(io : IO, func : AST::Function) : Nil
      io << "async " if func.is_async?
      io << "func("
      func.params.each_with_index do |param, index|
        io << param.name << ": "
        print_type(io, param.type)
        io << ", " unless index == func.params.size - 1
      end
      io << ")"

      unless func.results.empty?
        io << " -> "
        if func.results.size == 1
          print_type(io, func.results[0])
        else
          io << "("
          func.results.each_with_index do |result, index|
            print_type(io, result)
            io << ", " unless index == func.results.size - 1
          end
          io << ")"
        end
      end
      io << ";"
    end

    # Print a field
    private def print_field(io : IO, field : AST::Field) : Nil
      print_doc_comment(io, field.doc)
      indent(io)
      io << field.name << ": "
      print_type(io, field.type)
      io << ",\n"
    end

    # Print a variant case
    private def print_case(io : IO, case_ : AST::Case) : Nil
      print_doc_comment(io, case_.doc)
      indent(io)
      io << case_.name
      if type = case_.type
        io << "("
        print_type(io, type)
        io << ")"
      end
      io << ",\n"
    end

    # Print a resource method
    private def print_resource_method(io : IO, method : AST::ResourceMethod) : Nil
      print_doc_comment(io, method.doc)
      indent(io)

      case method.kind
      when .constructor?
        io << "constructor("
      when .static?
        io << method.name << ": static " << (method.is_async? ? "async func(" : "func(")
      when .method?
        io << method.name << ": " << (method.is_async? ? "async func(" : "func(")
      end

      method.params.each_with_index do |param, index|
        io << param.name << ": "
        print_type(io, param.type)
        io << ", " unless index == method.params.size - 1
      end
      io << ")"

      unless method.results.empty?
        io << " -> "
        if method.results.size == 1
          print_type(io, method.results[0])
        else
          io << "("
          method.results.each_with_index do |result, index|
            print_type(io, result)
            io << ", " unless index == method.results.size - 1
          end
          io << ")"
        end
      end
      io << ";\n"
    end

    # Print a type
    private def print_type(io : IO, type : AST::Type) : Nil
      case type
      when AST::PrimitiveType
        io << type.to_s.downcase
      when AST::TypeRef
        io << type.name
      when AST::ListType
        io << "list<"
        print_type(io, type.element_type)
        io << ">"
      when AST::OptionType
        io << "option<"
        print_type(io, type.some_type)
        io << ">"
      when AST::ResultType
        io << "result<"
        if ok_type = type.ok_type
          print_type(io, ok_type)
        else
          io << "_"
        end
        io << ", "
        if err_type = type.err_type
          print_type(io, err_type)
        else
          io << "_"
        end
        io << ">"
      when AST::TupleType
        io << "tuple<"
        type.types.each_with_index do |t, index|
          print_type(io, t)
          io << ", " unless index == type.types.size - 1
        end
        io << ">"
      when AST::StreamType
        io << "stream"
        if et = type.element_type
          io << "<"
          print_type(io, et)
          io << ">"
        end
      when AST::FutureType
        io << "future"
        if et = type.element_type
          io << "<"
          print_type(io, et)
          io << ">"
        end
      when AST::ErrorContextType
        io << "error-context"
      when AST::OwnType
        io << "own<" << type.resource_name << ">"
      when AST::BorrowType
        io << "borrow<" << type.resource_name << ">"
      else
        io << "/* unknown type */"
      end
    end

    # Print a doc comment
    private def print_doc_comment(io : IO, doc : String?) : Nil
      return unless doc

      doc.each_line do |line|
        indent(io)
        io << "///" << line << "\n"
      end
    end

    # Print indentation
    private def indent(io : IO) : Nil
      @indent_level.times { io << @indent_string }
    end
  end
end
