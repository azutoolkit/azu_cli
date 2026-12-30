module AzuCLI
  module UI
    enum KeyCode
      Char
      Enter
      Tab
      BackTab
      Esc
      Up
      Down
      Left
      Right
      Home
      End
      PageUp
      PageDown
      Backspace
      Delete
      CtrlC
      CtrlD
      CtrlK
      CtrlS
      CtrlU
      CtrlA
      CtrlE
      CtrlL
      CtrlO
      CtrlP
      # Alt-Enter (ESC, then CR): a new line in an editor where Enter runs
      AltEnter
      AltLeft
      AltRight
      Paste
    end

    # A key press; `char` for printable keys, `text` for a bracketed paste.
    record Key, code : KeyCode, char : Char? = nil, text : String? = nil do
      def char?(value : Char) : Bool
        code.char? && char == value
      end
    end

    # Turns the bytes read from a raw-mode terminal into keys. Terminals send one escape sequence per write, so a read
    # that holds only ESC is the Escape key. `Decoder` reads a stream; `parse` one complete piece of it.
    module Input
      CSI = {
        "A" => KeyCode::Up, "B" => KeyCode::Down, "C" => KeyCode::Right, "D" => KeyCode::Left,
        "H" => KeyCode::Home, "F" => KeyCode::End, "Z" => KeyCode::BackTab, "1~" => KeyCode::Home,
        "4~" => KeyCode::End, "3~" => KeyCode::Delete, "5~" => KeyCode::PageUp, "6~" => KeyCode::PageDown,
      }
      CONTROL = {
        0x03_u8 => KeyCode::CtrlC, 0x04_u8 => KeyCode::CtrlD, 0x09_u8 => KeyCode::Tab, 0x0A_u8 => KeyCode::Enter,
        0x0B_u8 => KeyCode::CtrlK, 0x0D_u8 => KeyCode::Enter, 0x13_u8 => KeyCode::CtrlS, 0x15_u8 => KeyCode::CtrlU,
        0x08_u8 => KeyCode::Backspace, 0x7F_u8 => KeyCode::Backspace, 0x01_u8 => KeyCode::CtrlA, 0x05_u8 => KeyCode::CtrlE,
        0x0C_u8 => KeyCode::CtrlL, 0x0F_u8 => KeyCode::CtrlO, 0x10_u8 => KeyCode::CtrlP,
      }
      PASTE_START = "\e[200~"
      PASTE_END   = "\e[201~"

      # Keys from successive reads. What a read cut off is kept for the next one: a paste, which is one key however many
      # reads it takes (its lines must never arrive as presses of Enter), and half a character or escape sequence.
      class Decoder
        CTRL_C = 0x03_u8

        @held = Bytes.empty
        @paste : IO::Memory?

        # *more*: the read filled its buffer, so an escape sequence at its end may go on.
        def feed(bytes : Bytes, more : Bool = false) : Array(Key)
          keys = [] of Key
          data = @held.empty? ? bytes : join(@held, bytes)
          @held = Bytes.empty
          until data.empty?
            data = (paste = @paste) ? continue(paste, data, keys) : read(data, more, keys)
          end
          keys
        end

        # Adds *data* to the open paste; what follows its end is left to read.
        private def continue(paste : IO::Memory, data : Bytes, keys : Array(Key)) : Bytes
          if data.size == 1 && data[0] == CTRL_C # the terminal never sent the end: Ctrl-C must still work
            @paste = nil
            return data
          end
          from = Math.max(0, paste.size - PASTE_END.bytesize + 1)
          paste.write(data)
          written = paste.to_slice
          return Bytes.empty unless finish = Decoder.index(written, PASTE_END.to_slice, from)

          keys << Key.new(KeyCode::Paste, text: String.new(written[0, finish]))
          @paste = nil
          written[finish + PASTE_END.bytesize..]
        end

        # Reads up to the next paste; a cut-off end is held.
        private def read(data : Bytes, more : Bool, keys : Array(Key)) : Bytes
          if start = Decoder.index(data, PASTE_START.to_slice)
            keys.concat(Input.parse(data[0, start]))
            @paste = IO::Memory.new
            return data[start + PASTE_START.bytesize..]
          end
          size = complete_size(data, more)
          @held = data[size..].dup
          keys.concat(Input.parse(data[0, size]))
          Bytes.empty
        end

        # How much of *data* is whole characters and, when more follows, whole escape sequences.
        private def complete_size(data : Bytes, more : Bool) : Int32
          if more && (escape = data.rindex(0x1B_u8)) && String.new(data[escape..]).matches?(/\A\e(?:[\[O][0-9;]*)?\z/)
            return escape
          end
          lead = data.rindex { |byte| byte & 0xC0 != 0x80 } || return data.size
          length = case data[lead]
                   when 0xC2..0xDF then 2
                   when 0xE0..0xEF then 3
                   when 0xF0..0xF4 then 4
                   else                 1
                   end
          data.size - lead < length ? lead : data.size
        end

        private def join(first : Bytes, second : Bytes) : Bytes
          Bytes.new(first.size + second.size).tap do |both|
            first.copy_to(both)
            second.copy_to(both + first.size)
          end
        end

        def self.index(data : Bytes, pattern : Bytes, from : Int32 = 0) : Int32?
          (from..data.size - pattern.size).find { |position| data[position, pattern.size] == pattern }
        end
      end

      def self.parse(bytes : Bytes) : Array(Key)
        parse(String.new(bytes))
      end

      def self.parse(input : String) : Array(Key)
        keys = [] of Key
        pos = 0
        while pos < input.bytesize
          rest = input.byte_slice(pos)
          if rest.byte_at(0) == 0x1B
            if rest.starts_with?(PASTE_START)
              body = rest.byte_slice(PASTE_START.bytesize)
              finish = body.index(PASTE_END)
              text = finish ? body.byte_slice(0, body.char_index_to_byte_index(finish) || 0) : body
              keys << Key.new(KeyCode::Paste, text: text)
              pos += PASTE_START.bytesize + text.bytesize + (finish ? PASTE_END.bytesize : 0)
              next
            end
            consumed, key = escape(rest)
            keys << key if key
            pos += consumed
            next
          end
          char = rest[0]
          if char.ord < 0x80 && (code = CONTROL[char.ord.to_u8]?)
            keys << Key.new(code)
          elsif char.ord >= 0x20 && char != '\u{7F}' && char != Char::REPLACEMENT
            keys << Key.new(KeyCode::Char, char)
          end
          pos += Math.max(1, char.bytesize)
        end
        keys
      end

      # {bytes consumed, key}: CSI (ESC [) and SS3 (ESC O) sequences; an unknown sequence is consumed and dropped.
      private def self.escape(rest : String) : {Int32, Key?}
        return {1, Key.new(KeyCode::Esc)} if rest.bytesize == 1
        second = rest.byte_at(1).chr
        if second == '[' || second == 'O'
          index = 2
          while index < rest.bytesize
            byte = rest.byte_at(index)
            index += 1
            break if 0x40 <= byte <= 0x7E
          end
          body = rest.byte_slice(2, index - 2)
          return {index, Key.new(KeyCode::AltLeft)} if body == "1;3D"
          return {index, Key.new(KeyCode::AltRight)} if body == "1;3C"
          body = body.sub(/\A1;\d+/, "") if body.size > 1 && body.starts_with?("1;") # modifiers: treat as the plain key
          return {index, CSI[body]?.try { |code| Key.new(code) }}
        end
        return {2, Key.new(KeyCode::Esc)} if second == '\e'
        return {2, Key.new(KeyCode::AltEnter)} if second == '\r' || second == '\n'
        {1, Key.new(KeyCode::Esc)} # Alt+key: Esc, then the key on the next round
      end
    end
  end
end
