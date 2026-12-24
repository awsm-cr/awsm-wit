module Awsm::Component::WIT
  # Orders things so that each comes after those it depends on.
  #
  # :nodoc:
  module Ordering
    # `cycle` is called for something that depends on itself and must raise.
    #
    # Works without recursion, because dependencies can form long chains.
    def self.sort(items : Array(T), dependencies : T -> Array(T), cycle : T -> NoReturn) : Array(T) forall T
      sorted = [] of T
      # Whether everything the item depends on was placed.
      done = {} of T => Bool
      items.each do |item|
        next if done.has_key?(item)
        done[item] = false
        stack = [{item, dependencies.call(item).each}]
        while top = stack.last?
          current, rest = top
          dependency = rest.next
          if dependency.is_a?(Iterator::Stop)
            stack.pop
            done[current] = true
            sorted << current
          elsif !done.has_key?(dependency)
            done[dependency] = false
            stack << {dependency, dependencies.call(dependency).each}
          elsif !done[dependency]
            cycle.call(dependency)
          end
        end
      end
      sorted
    end
  end
end
