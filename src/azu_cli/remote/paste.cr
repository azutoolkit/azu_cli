require "./documents"

module AzuCLI::Remote
  # Reads a text that somebody pastes into the terminal, which may come in several lines. An empty line gives up.
  module Paste
    def self.read(input : IO, & : String -> T) : T forall T
      problem = nil
      so_far = ""
      while (line = input.gets) && !(line.blank? && !so_far.empty?)
        next if line.blank?
        so_far += line
        begin
          return yield so_far
        rescue ex : Documents::Malformed
          problem = ex
        end
      end
      raise(problem || Documents::Malformed.new("Nothing was pasted"))
    end
  end
end
