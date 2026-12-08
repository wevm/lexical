/// The `Record<string, string>` of CSS properties that
/// `getStyleObjectFromCSS` returns: properties keep a JS object's key
/// order, array-index keys first in ascending order, then the others in the
/// order they were first set in.
public struct StyleObject: Equatable, Sequence, ExpressibleByDictionaryLiteral {
  public private(set) var keys: [String] = []
  private var values: [String: String] = [:]

  public init() {}

  public init(dictionaryLiteral elements: (String, String)...) {
    for (key, value) in elements { self[key] = value }
  }

  public var count: Int { keys.count }
  public var isEmpty: Bool { keys.isEmpty }

  /// Reads a property; setting `nil` deletes it, and setting an existing
  /// property keeps its position.
  public subscript(key: String) -> String? {
    get { values[key] }
    set {
      if let newValue {
        if values.updateValue(newValue, forKey: key) == nil {
          if let index = arrayIndex(key) {
            let position =
              keys.firstIndex { other in arrayIndex(other).map { $0 > index } ?? true }
              ?? keys.count
            keys.insert(key, at: position)
          } else {
            keys.append(key)
          }
        }
      } else if values.removeValue(forKey: key) != nil {
        keys.removeAll { $0 == key }
      }
    }
  }

  public func makeIterator() -> some IteratorProtocol<(key: String, value: String)> {
    keys.lazy.map { (key: $0, value: values[$0]!) }.makeIterator()
  }

  /// Compares the properties, not their order, as `toEqual` does.
  public static func == (lhs: StyleObject, rhs: StyleObject) -> Bool { lhs.values == rhs.values }
}

/// `getStyleObjectFromCSS(css)`: parses inline CSS text into its
/// properties. Comments are dropped; `:` and `;` inside quotes or
/// parentheses are not delimiters.
public func getStyleObjectFromCSS(_ css: String) -> StyleObject {
  var styles = StyleObject()
  for (property, value) in cssDeclarations(css) { styles[property] = value }
  return styles
}

/// The declarations of inline CSS text in order, a repeated property each
/// time it appears, as `getStyleObjectFromCSS` reads them.
func cssDeclarations(_ css: String) -> [(String, String)] {
  var styles: [(String, String)] = []
  let units = Array(css.utf16)
  if units.isEmpty { return styles }
  let colon = UInt16(UInt8(ascii: ":"))
  let semicolon = UInt16(UInt8(ascii: ";"))
  let slash = UInt16(UInt8(ascii: "/"))
  let star = UInt16(UInt8(ascii: "*"))
  let backslash = UInt16(UInt8(ascii: "\\"))
  let doubleQuote = UInt16(UInt8(ascii: "\""))
  let singleQuote = UInt16(UInt8(ascii: "'"))
  let openParen = UInt16(UInt8(ascii: "("))
  let closeParen = UInt16(UInt8(ascii: ")"))

  var currentProperty: [UInt16] = []
  var currentValue: [UInt16] = []
  var currentQuote: UInt16? = nil
  var inComment = false
  var isEscaped = false
  var isParsingValue = false
  var parenthesisDepth = 0
  var chunkStart = -1
  // Whether the text kept just before the current comment ends with `/`. It
  // is set when a comment directly follows kept text and carried across
  // consecutive comments. Dropping a comment between that `/` and a following
  // `*` would glue them into a new `/*`. (When it is stale after `:` or `;`,
  // the space lands at the start of a property or value and is trimmed.)
  var keptEndsWithSlash = false
  let length = units.count
  let space = UInt16(UInt8(ascii: " "))

  func flush(_ end: Int) {
    if chunkStart != -1 {
      if isParsingValue {
        currentValue += units[chunkStart..<end]
      } else {
        currentProperty += units[chunkStart..<end]
      }
      chunkStart = -1
    }
  }
  func commit() {
    let property = String(decoding: jsTrim(currentProperty[...]), as: UTF16.self)
    let value = String(decoding: jsTrim(currentValue[...]), as: UTF16.self)
    if !property.isEmpty && !value.isEmpty {
      styles.append((property, value))
    }
  }

  var i = 0
  while i < length {
    defer { i += 1 }
    let char = units[i]
    let next: UInt16? = i + 1 < length ? units[i + 1] : nil
    if inComment {
      if char == star && next == slash {
        inComment = false
        i += 1
        if keptEndsWithSlash && i + 1 < length && units[i + 1] == star {
          if isParsingValue {
            currentValue.append(space)
          } else {
            currentProperty.append(space)
          }
        }
      }
      continue
    }
    if isEscaped {
      if chunkStart == -1 { chunkStart = i }
      isEscaped = false
      continue
    }
    if let quote = currentQuote {
      if chunkStart == -1 { chunkStart = i }
      if char == backslash {
        isEscaped = true
      } else if char == quote {
        currentQuote = nil
      }
      continue
    }
    if char == slash && next == star {
      // The comment is dropped, so flush everything accumulated before it.
      if chunkStart != -1 {
        keptEndsWithSlash = i > 0 && units[i - 1] == slash
      }
      flush(i)
      inComment = true
      i += 1
      continue
    }
    if char == doubleQuote || char == singleQuote {
      if chunkStart == -1 { chunkStart = i }
      currentQuote = char
      continue
    }
    if char == openParen {
      if chunkStart == -1 { chunkStart = i }
      parenthesisDepth += 1
      continue
    }
    if char == closeParen {
      if chunkStart == -1 { chunkStart = i }
      parenthesisDepth = max(0, parenthesisDepth - 1)
      continue
    }
    if !isParsingValue && char == colon && parenthesisDepth == 0 {
      if chunkStart != -1 {
        currentProperty += units[chunkStart..<i]
        chunkStart = -1
      }
      isParsingValue = true
      continue
    }
    if char == semicolon && parenthesisDepth == 0 {
      flush(i)
      commit()
      currentProperty = []
      currentValue = []
      isParsingValue = false
      continue
    }
    if chunkStart == -1 { chunkStart = i }
  }
  // A backslash at the very end escapes nothing, so a string ending there
  // drops it, as CSS does.
  flush(isEscaped ? length - 1 : length)
  // CSS closes a string or parentheses still open at the end of the input.
  // Close them here too, so that serializing the value and appending another
  // declaration doesn't put that declaration inside them.
  if isParsingValue {
    if let currentQuote {
      currentValue.append(currentQuote)
    }
    currentValue += Array(repeating: closeParen, count: parenthesisDepth)
  }
  commit()
  return styles
}
