# Collects the LLM calls made inside a block (per thread), so a request can be tagged and its cost summed.
module Ai
  class LlmCallTracker
    KEY = :ai_llm_call_tracker

    attr_reader :source, :calls, :cost

    def self.track(source)
      tracker = new(source)
      previous = Thread.current[KEY]
      Thread.current[KEY] = tracker
      [yield, tracker]
    ensure
      Thread.current[KEY] = previous
    end

    def self.current
      Thread.current[KEY]
    end

    def initialize(source)
      @source = source
      @calls = 0
      @cost = 0.to_d
    end

    def add(cost)
      @calls += 1
      @cost += cost.to_d
    end
  end
end
