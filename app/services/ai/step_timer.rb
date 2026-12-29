# Measures how long each step of an AI reply takes. A step nested inside another is
# only counted once: its time is subtracted from the outer step.
class Ai::StepTimer
  def initialize
    @started = now
    @steps = Hash.new(0.0)
    @nested = 0.0
  end

  def measure(step)
    started = now
    outer_nested = @nested
    @nested = 0.0
    yield
  ensure
    elapsed = now - started
    @steps[step] += elapsed - @nested
    @nested = outer_nested + elapsed
  end

  # => { total: 1234, setup: 12, ..., other: 3 } in milliseconds
  def summary
    total = now - @started
    { total: total }.merge(@steps).merge(other: total - @steps.values.sum).transform_values { |seconds| (seconds * 1000).round }
  end

  private

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
