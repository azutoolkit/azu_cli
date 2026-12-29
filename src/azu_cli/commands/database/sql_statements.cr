module AzuCLI
  module Commands
    # The statements of a SQL script, for a server that takes them one at a time (MySQL). A `;` in a string, a quoted
    # name or a comment ends nothing, and `DELIMITER` (as mysqldump writes around triggers and routines) changes what does.
    module SqlStatements
      # What a `;` can hide in: a comment, a string or a quoted name. `/*! ... */` is code to MySQL, so it is kept.
      SKIPPED   = /\G(?:(?<comment>--(?=[ \t\r\n]|\z)[^\n]*|\#[^\n]*|\/\*(?!!).*?\*\/)|\/\*!.*?\*\/|'(?:[^'\\]|\\.|'')*'|"(?:[^"\\]|\\.|"")*"|`(?:[^`]|``)*`)/m
      DELIMITER = /\G[ \t]*DELIMITER[ \t]+(\S+)[^\n]*/i

      def self.split(sql : String) : Array(String)
        statements = [] of String
        current = String::Builder.new
        delimiter = ";"
        reader = 0
        line_start = true
        finish = -> do
          text = current.to_s.strip
          statements << text unless text.empty?
          current = String::Builder.new
        end

        while reader < sql.bytesize
          if line_start && (change = DELIMITER.match_at_byte_index(sql, reader))
            finish.call
            delimiter = change[1]
            reader = change.byte_end(0)
          elsif skipped = SKIPPED.match_at_byte_index(sql, reader)
            current << (skipped["comment"]? ? ' ' : skipped[0])
            reader = skipped.byte_end(0)
          elsif sql.byte_slice(reader, delimiter.bytesize) == delimiter
            finish.call
            reader += delimiter.bytesize
          else
            byte = sql.byte_at(reader)
            line_start = byte === '\n'
            current.write_byte(byte)
            reader += 1
            next
          end
          line_start = false
        end
        finish.call
        statements
      end
    end
  end
end
