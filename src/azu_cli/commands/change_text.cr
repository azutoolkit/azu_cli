require "../remote/change"
require "../remote/ssh_signer"

module AzuCLI::Commands
  # How `azu connect --edit` and `azu approve` show a change to whoever signs it, and sign it.
  module ChangeText
    # A person has to see all of it at once: a long value could push the rest out of sight.
    MAX_ROWS = 40
    # Below this a value is not readable.
    MIN_WIDTH = 20

    # The value of a fact goes on in rows with a `|` before them, and no row is longer than the terminal is wide: nothing in a value
    # can begin a row and look like a label.
    private def show(change : Remote::Documents::Change) : Nil
      labels = change.facts.max_of?(&.[0].size) || 0
      width = columns - 2 * labels - 6 # a label may be of wide characters
      rows = change.facts.map { |(label, value)| {label, Remote::Documents.rows(value, {width, MIN_WIDTH}.max)} }
      raise Remote::Documents::Malformed.new("The terminal is too narrow to show this change: make it wider and ask again") if width < MIN_WIDTH
      raise Remote::Documents::Malformed.new("The change is too long to read at once, so it cannot be signed here") if rows.sum(&.[1].size) > MAX_ROWS

      stdout.puts "#{change.environment.upcase}  #{change.app}, #{change.url}, instance #{change.instance}"
      stdout.puts "#{change.title}\n\n"
      rows.each do |(label, lines)|
        lines.each_with_index { |line, index| stdout.puts "  #{(index.zero? ? label : "").ljust(labels)} #{index.zero? ? ' ' : '|'} #{line}" }
      end
      stdout.puts
    end

    private def signed(document : String, signer : Remote::SSHSigner) : String
      STDERR.puts "Signing with #{signer.path}. A hardware key waits for your touch."
      Remote::Documents.encode(signer.sign(document, Remote::Documents::Change::NAMESPACE))
    end
  end
end
