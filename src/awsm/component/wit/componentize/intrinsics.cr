module Awsm::Component::WIT
  # :nodoc:
  # Where the functions that access the memory of a core module find it, and how
  # they allocate. The indices are known once the module has an instance.
  record MemoryOptions, encoding : Component::AST::StringEncoding, memory : UInt32?, realloc : UInt32? do
    def canon(async : Bool = false, allocates : Bool = true) : Component::AST::CanonOptions
      Component::AST::CanonOptions.new(string_encoding: encoding, memory: memory, realloc: memory && allocates ? realloc : nil, async: async)
    end

    def memory! : UInt32
      memory || raise ComponentizeError.new("the module does not export its memory")
    end
  end

  # :nodoc:
  # A function that a core module imports from the component model: a lowered one,
  # or a builtin.
  class CoreImport
    private alias Canon = Component::AST::CoreFuncCanon

    # Whether the definition needs the memory of the module.
    getter? indirect : Bool

    def initialize(@indirect : Bool = false, &@definition : MemoryOptions? -> Canon)
    end

    # The definition of a function that needs no memory.
    def definition : Canon
      @definition.call(nil)
    end

    # :ditto:
    def definition(options : MemoryOptions) : Canon
      @definition.call(options)
    end
  end

  # :nodoc:
  # Builtins that are the same for all functions and types.
  module Intrinsics
    private alias Syntax = Component::AST

    SIMPLE = {
      "[task-cancel]"         => Syntax::SimpleBuiltin::TaskCancel,
      "[subtask-drop]"        => Syntax::SimpleBuiltin::SubtaskDrop,
      "[error-context-drop]"  => Syntax::SimpleBuiltin::ErrorContextDrop,
      "[waitable-set-new]"    => Syntax::SimpleBuiltin::WaitableSetNew,
      "[waitable-set-drop]"   => Syntax::SimpleBuiltin::WaitableSetDrop,
      "[waitable-join]"       => Syntax::SimpleBuiltin::WaitableJoin,
      "[backpressure-inc]"    => Syntax::SimpleBuiltin::BackpressureInc,
      "[backpressure-dec]"    => Syntax::SimpleBuiltin::BackpressureDec,
      "[thread-index]"        => Syntax::SimpleBuiltin::ThreadIndex,
      "[thread-resume-later]" => Syntax::SimpleBuiltin::ThreadResumeLater,
    }

    THREADS = {
      "[thread-yield]"                => Syntax::ThreadBuiltin::Yield,
      "[thread-suspend]"              => Syntax::ThreadBuiltin::Suspend,
      "[thread-suspend-then-resume]"  => Syntax::ThreadBuiltin::SuspendThenResume,
      "[thread-yield-then-resume]"    => Syntax::ThreadBuiltin::YieldThenResume,
      "[thread-suspend-then-promote]" => Syntax::ThreadBuiltin::SuspendThenPromote,
      "[thread-yield-then-promote]"   => Syntax::ThreadBuiltin::YieldThenPromote,
    }

    ERROR_ENCODINGS = {
      "utf8"         => Syntax::StringEncoding::UTF8,
      "utf16"        => Syntax::StringEncoding::UTF16,
      "latin1+utf16" => Syntax::StringEncoding::Latin1UTF16,
    }

    # Finds a builtin by its name.
    def self.find(name : String) : CoreImport?
      if builtin = SIMPLE[name]?
        return CoreImport.new { Syntax::CanonSimple.new(builtin) }
      end
      if switch = THREADS[name]?
        return CoreImport.new { Syntax::CanonThread.new(switch) }
      end
      case name
      when "[subtask-cancel]"              then CoreImport.new { Syntax::CanonSubtaskCancel.new(false) }
      when "[async-lower][subtask-cancel]" then CoreImport.new { Syntax::CanonSubtaskCancel.new(true) }
      when "[waitable-set-wait]"           then waitable_set(:wait)
      when "[waitable-set-poll]"           then waitable_set(:poll)
      else                                      context(name) || error_context(name)
      end
    end

    private def self.waitable_set(builtin : Syntax::WaitableSetBuiltin) : CoreImport
      CoreImport.new(indirect: true) { |options| Syntax::CanonWaitableSet.new(builtin, options.not_nil!.memory!) }
    end

    private def self.context(name : String) : CoreImport?
      {"[context-get-" => false, "[context-set-" => true}.each do |prefix, set|
        slot = name.lchop?(prefix).try(&.rchop?(']')).try(&.to_u32?(whitespace: false, underscore: false)) || next
        return CoreImport.new { Syntax::CanonContext.new(set, ::Awsm::Types::ValueType::I32, slot) }
      end
    end

    private def self.error_context(name : String) : CoreImport?
      { {"[error-context-new-", Syntax::ErrorContextBuiltin::New}, {"[error-context-debug-message-", Syntax::ErrorContextBuiltin::DebugMessage} }.each do |prefix, builtin|
        encoding = name.lchop?(prefix).try(&.rchop?(']')).try { |text| ERROR_ENCODINGS[text]? } || next
        return CoreImport.new(indirect: true) do |options|
          options = options.not_nil!.copy_with(encoding: encoding)
          Syntax::CanonErrorContext.new(builtin, options.canon(allocates: builtin.debug_message?))
        end
      end
    end
  end
end
