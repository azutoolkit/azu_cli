require "./paste"

module AzuCLI::Remote
  # Reads the terminal while other things go on, and gives up on an answer after a while. What was typed before a question, or pasted,
  # does not answer it.
  class Answers
    @lines = Channel(String?).new(1)
    @reading = false

    def initialize(@input : IO)
    end

    # Prints *question* and waits for the answer, nil at the end of the input or when there was none in time.
    def next(question : String, within : Time::Span) : String?
      forget
      STDERR.print question
      over = Time.instant + within
      line = line(within) { Time.instant < over }
      line && Paste.pasted?(@input) ? nil : line
    end

    # The next line, nil at the end of the input. Asks the block after *every* so much time whether to go on waiting.
    def line(every : Time::Span, & : -> Bool) : String?
      read unless @reading
      loop do
        select
        when line = @lines.receive
          return line
        when timeout({every, Time::Span.zero}.max)
          return unless yield
        end
      end
    end

    private def forget : Nil
      select
      when @lines.receive
      else
      end
      Paste.flush(@input)
    end

    # It stays behind when nobody answered in time, and then reads the next line there is.
    private def read : Nil
      @reading = true
      spawn(name: "azu-answers") do
        line = @input.gets
        @reading = false
        @lines.send(line)
      end
    end
  end
end
