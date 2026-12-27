///|
/// The parser returns the spelling inside quotes. Decode only string escapes
/// supported by the compiler, including its deprecated byte escapes.
fn decode(raw : String) -> String? {
  if !raw.contains("\\") {
    return Some(raw)
  }
  let input = raw.to_array()
  let out = StringBuilder()
  let mut i = 0
  while i < input.length() {
    let c = input[i]
    i += 1
    if c != '\\' {
      out.write_char(c)
      continue
    }
    guard i < input.length() else { return None }
    let esc = input[i]
    i += 1
    match esc {
      '\\' | '"' | '\'' | '/' => out.write_char(esc)
      'b' => out.write_char('\u{8}')
      'f' => out.write_char('\u{c}')
      't' => out.write_char('\t')
      'r' => out.write_char('\r')
      'n' => out.write_char('\n')
      'u' | 'x' | 'o' => {
        let braced = esc == 'u' && i < input.length() && input[i] == '{'
        if braced {
          i += 1
        }
        let start = i
        let width = if esc == 'u' { 4 } else if esc == 'x' { 2 } else { 3 }
        let base = if esc == 'o' { 8 } else { 16 }
        let mut value = 0
        while i < input.length() &&
              (if braced { input[i] != '}' } else { i - start < width }) {
          let digit = match input[i].to_ascii_lowercase() {
            '0'..<='9' as d => d.to_int() - 48
            'a'..<='f' as d => d.to_int() - 87
            _ => return None
          }
          if digit >= base {
            return None
          }
          value = value * base + digit
          if value > 0x10FFFF {
            return None
          }
          i += 1
        }
        if braced {
          if i == start || i == input.length() {
            return None
          }
          i += 1
        } else if i - start != width || (esc == 'o' && value > 255) {
          return None
        }
        guard value.to_char() is Some(decoded) else { return None }
        out.write_char(decoded)
      }
      _ => return None
    }
  }
  Some(out.to_string())
}
