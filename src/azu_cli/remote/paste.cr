require "c/termios"
require "./documents"

lib LibAzuTerm
  # Forgets what was typed on a terminal and not read yet.
  fun tcflush(fd : LibC::Int, queue : LibC::Int) : LibC::Int
end

module AzuCLI::Remote
  # Takes a text of `Documents` from a person: they paste it, in one or several lines, or copy it and press Enter. What is wrong with
  # it is said, and they can try again until they stop (Ctrl-C, or the end of the input).
  module Paste
    # A terminal hands a paste over at once; this is for a slow line.
    REST = 300.milliseconds

    # *clipboard* gives what was copied; the block reads the text and raises `Documents::Malformed` when it is not one.
    def self.read(input : IO, clipboard : -> String?, say : String -> Nil, & : String -> T) : T forall T
      problem = Documents::Malformed.new("Nothing was pasted")
      so_far = ""
      while line = input.gets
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
          say.call "#{ex.message}. Try again:" if copied || so_far.matches?(/azu-(?:request|approval):/)
          so_far = ""
        end
      end
      raise problem
    end

    # What came after the text was pasted with it. It must not answer the next question.
    def self.drop_rest(input : IO) : Nil
      return unless input.is_a?(IO::FileDescriptor) && input.tty?
      sleep REST
      LibAzuTerm.tcflush(input.fd, LibC::TCIFLUSH)
    end
  end
end
