require "c/termios"
require "./documents"

lib LibAzuTerm
  # Forgets what was typed on a terminal and not read yet.
  fun tcflush(fd : LibC::Int, queue : LibC::Int) : LibC::Int

  POLLIN = 1_i16

  struct PollFd
    fd : LibC::Int
    events : Int16
    revents : Int16
  end

  # Whether something was typed and not read yet.
  fun poll(fds : PollFd*, count : LibC::ULong, timeout : LibC::Int) : LibC::Int
end

module AzuCLI::Remote
  # Takes a text of `Documents` from a person: they paste it, in one or several lines, or copy it and press Enter. What is wrong with
  # it is said, and they can try again until they stop (Ctrl-C, or the end of the input).
  module Paste
    # A terminal hands a paste over at once; this is for a slow line.
    REST = 300.milliseconds

    # *clipboard* gives what was copied; the block reads the text and raises `Documents::Malformed` when it is not one.
    # *lines* gives what is typed, line by line.
    def self.read(input : IO, clipboard : -> String?, say : String -> Nil, lines : -> String? = -> { input.gets }, & : String -> T) : T forall T
      problem = Documents::Malformed.new("Nothing was pasted")
      so_far = ""
      while line = lines.call
        copied = line.blank? && so_far.empty?
        so_far = copied ? clipboard.call || "" : so_far + line
        begin
          found = yield so_far
          drop_rest(input) unless copied
          return found
        rescue ex : Documents::Malformed
          problem = ex
          next unless line.blank?
          # the sentences above the text end with an empty line too
          say.call "#{ex.message}. Try again:" if copied || so_far.matches?(/azu-(?:request|approval|change|signed):/)
          so_far = ""
        end
      end
      raise problem
    end

    # What came after the text was pasted with it. It must not answer the next question.
    def self.drop_rest(input : IO) : Nil
      return unless terminal?(input)
      sleep REST
      flush(input)
    end

    # Forgets what was typed so far.
    def self.flush(input : IO) : Nil
      LibAzuTerm.tcflush(input.fd, LibC::TCIFLUSH) if input.is_a?(IO::FileDescriptor) && terminal?(input)
    end

    # Prints *question* and reads the answer. What was typed or pasted before it does not count, nor does a line that came with more
    # behind it: that is a paste, and nobody's answer.
    def self.answer(input : IO, question : String) : String?
      flush(input)
      STDERR.print question
      line = input.gets
      pasted?(input) ? nil : line
    end

    def self.pasted?(input : IO) : Bool
      return false unless input.is_a?(IO::FileDescriptor) && terminal?(input)
      sleep REST
      waiting = LibAzuTerm::PollFd.new(fd: input.fd, events: LibAzuTerm::POLLIN)
      return false unless LibAzuTerm.poll(pointerof(waiting), 1, 0) > 0
      flush(input)
      true
    end

    private def self.terminal?(input : IO) : Bool
      input.is_a?(IO::FileDescriptor) && input.tty?
    end
  end
end
