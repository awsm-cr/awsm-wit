module Awsm::Component::WIT
  # Writes resolved packages down as syntax trees.
  #
  # :nodoc:
  class SyntaxBuilder
    # A file with a package, and further packages nested in it. The name is where
    # errors will be said to be.
    def self.file(package : Package, name : String, nested : Array(Package) = [] of Package) : AST::File
      position = Position.new(Source.new(name, ""), 0)
      items = [] of AST::PackageItem | AST::NestedPackage
      builder = new(package, position)
      builder.items.each { |item| items << item }
      nested.each do |other|
        inner = new(other, position)
        items << AST::NestedPackage.new(inner.declaration, inner.items)
      end
      AST::File.new(builder.declaration, items)
    end

    protected def initialize(@package : Package, @position : Position)
    end

    protected def declaration : AST::PackageDeclaration
      AST::PackageDeclaration.new(Metadata.new(@package.docs), @package.name, @position)
    end

    protected def items : Array(AST::PackageItem)
      items = [] of AST::PackageItem
      @package.interfaces.each do |name, interface|
        items << AST::Interface.new(interface.metadata, identifier(name), interface_items(interface))
      end
      @package.worlds.each { |name, world| items << AST::World.new(world.metadata, identifier(name), world_items(world)) }
      items
    end

    private def identifier(name : String) : AST::Identifier
      AST::Identifier.new(name, @position)
    end

    private def path(interface : Interface) : AST::Path
      AST::Path.new(interface.package == @package.name ? nil : interface.package, identifier(interface.name.not_nil!))
    end

    private def interface_items(interface : Interface) : Array(AST::InterfaceItem)
      items = [] of AST::InterfaceItem
      functions = interface.functions.values
      types(interface, interface.types.values, functions) { |item| items << item }
      functions.each { |function| items << function(function) if function.resource.nil? }
      items
    end

    private def world_items(world : World) : Array(AST::WorldItem)
      items = [] of AST::WorldItem
      imports = world.imports.values
      functions = imports.select(Function)
      types(world, imports.select(TypeDef), functions) { |item| items << item }
      world.imports.each { |name, item| extern(name, item, export: false).try { |extern| items << extern } }
      world.exports.each { |name, item| extern(name, item, export: true).try { |extern| items << extern } }
      items
    end

    private def extern(name : String, item : World::Item, export : Bool) : AST::Extern?
      case item
      in TypeDef  then nil
      in Function then AST::Extern.new(item.metadata, export, identifier(item.label || ""), function(item)) if item.resource.nil?
      in InterfaceItem
        interface = item.interface
        if interface.name.nil?
          metadata = item.metadata.copy_with(docs: interface.metadata.docs)
          AST::Extern.new(metadata, export, identifier(name), AST::Interface.new(metadata, identifier(name), interface_items(interface)))
        else
          AST::Extern.new(item.metadata, export, name == interface.id ? nil : identifier(name), path(interface))
        end
      end
    end

    # Yields a `use` or definition for each type.
    private def types(owner : Interface | World, types : Array(TypeDef), functions : Array(Function), & : AST::Use | AST::TypeDefinition ->) : Nil
      methods = functions.group_by(&.resource)
      types.each do |type|
        original = type.definition
        if original.is_a?(TypeDef) && original.owner != owner
          interface = original.owner.as?(Interface) || raise ResolutionError.new("type `#{type.name}` comes from a world")
          name = AST::UseName.new(identifier(original.name), type.name == original.name ? nil : identifier(type.name))
          yield AST::Use.new(type.metadata, path(interface), [name])
        else
          yield AST::TypeDefinition.new(type.metadata, identifier(type.name), definition(type, methods[type]? || [] of Function))
        end
      end
    end

    private def definition(type : TypeDef, methods : Array(Function)) : AST::Definition
      case definition = type.definition
      in OwnType
        # The name alone would make this an alias of the resource.
        AST::AliasDef.new(AST::HandleType.new(identifier(definition.resource.name), borrow: false))
      in Type         then AST::AliasDef.new(type(definition))
      in ResourceType then AST::ResourceDef.new(methods.map { |method| function(method) })
      in RecordType   then AST::RecordDef.new(fields(definition.fields))
      in UnionType    then AST::UnionDef.new(fields(definition.cases))
      in VariantType  then AST::VariantDef.new(definition.cases.map { |item| AST::Case.new(identifier(item.name), type(item.type), item.docs) })
      in EnumType     then AST::EnumDef.new(labels(definition.cases))
      in FlagsType    then AST::FlagsDef.new(labels(definition.flags))
      end
    end

    private def fields(fields : Array(Field)) : Array(AST::Field)
      fields.map { |field| AST::Field.new(identifier(field.name), type(field.type), field.docs) }
    end

    private def labels(labels : Array(Label)) : Array(AST::Label)
      labels.map { |label| AST::Label.new(identifier(label.name), label.docs) }
    end

    private def function(function : Function) : AST::Function
      params = function.params
      params = params[1..] if function.kind.method?
      result = function.result
      # The own handle that a constructor returns is implied.
      result = nil if function.kind.constructor? && result.is_a?(OwnType)
      name = function.label || function.resource.try(&.name) || ""
      AST::Function.new(function.metadata, identifier(name), params.map { |param| AST::Param.new(identifier(param.name), type(param.type)) },
        type(result), function.async?, function.accessor, static: function.kind.static?, constructor: function.kind.constructor?)
    end

    private def type(type : Nil) : Nil
    end

    private def type(type : Type) : AST::Type
      case type
      in Primitive  then type
      in TypeDef    then identifier(type.name)
      in ListType   then AST::ListType.new(type(type.element), type.length)
      in MapType    then AST::MapType.new(type.key, type(type.value))
      in OptionType then AST::OptionType.new(type(type.payload))
      in ResultType then AST::ResultType.new(type(type.ok), type(type.error))
      in TupleType  then AST::TupleType.new(type.types.map { |item| type(item).as(AST::Type) })
      in StreamType then AST::StreamType.new(type(type.element))
      in FutureType then AST::FutureType.new(type(type.element))
      in OwnType    then identifier(type.resource.name)
      in BorrowType then AST::HandleType.new(identifier(type.resource.name), borrow: true)
      end
    end
  end
end
