require "awsm-component-ast"
require "awsm-component-wasm"
require "awsm-component-validator"
require "./awsm/component/wit/errors"
require "./awsm/component/wit/syntax/source"
require "./awsm/component/wit/syntax/token"
require "./awsm/component/wit/syntax/lexer"
require "./awsm/component/wit/syntax/ast"
require "./awsm/component/wit/syntax/parser"
require "./awsm/component/wit/syntax/printer"
require "./awsm/component/wit/model/types"
require "./awsm/component/wit/model/definitions"
require "./awsm/component/wit/model/resolution"
require "./awsm/component/wit/model/syntax_builder"
require "./awsm/component/wit/resolver/ordering"
require "./awsm/component/wit/resolver/gates"
require "./awsm/component/wit/resolver/names"
require "./awsm/component/wit/resolver/packages"
require "./awsm/component/wit/resolver/union_cases"
require "./awsm/component/wit/resolver/type_scope"
require "./awsm/component/wit/resolver/functions"
require "./awsm/component/wit/resolver/inclusion"
require "./awsm/component/wit/resolver/elaboration"
require "./awsm/component/wit/resolver/resolver"
require "./awsm/component/wit/codec/package_docs"
require "./awsm/component/wit/codec/type_space"
require "./awsm/component/wit/codec/encoder"
require "./awsm/component/wit/codec/type_decoder"
require "./awsm/component/wit/codec/decoder"
require "./awsm/component/wit/loader"
require "./awsm/component/wit/componentize/module_metadata"
require "./awsm/component/wit/componentize/guest_module"
require "./awsm/component/wit/componentize/assembly"
require "./awsm/component/wit/componentize/shim"
require "./awsm/component/wit/componentize/adapter"
require "./awsm/component/wit/componentize/world_types"
require "./awsm/component/wit/componentize/intrinsics"
require "./awsm/component/wit/componentize/import_scope"
require "./awsm/component/wit/componentize/module_imports"
require "./awsm/component/wit/componentize/componentizer"

# WebAssembly in pure Crystal, made of the shards at https://github.com/awsm-cr.
module Awsm
  # The WebAssembly Component Model.
  module Component
    # WebAssembly Interface Types, the language that describes components.
    #
    # `.load` and `.parse` read and resolve packages, `Printer` writes them as text,
    # and `Encoder` and `Decoder` convert them to components and back. `Parser` only
    # reads the syntax of a file. `Componentizer` makes components from core modules
    # that were written for a world.
    module WIT
    end
  end
end
