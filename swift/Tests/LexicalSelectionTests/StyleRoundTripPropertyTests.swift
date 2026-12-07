import Lexical
import LexicalExtension
import LexicalSelection
import LexicalTesting
import Testing

// Port of packages/lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts.
//
// `patchStyle` parses a style with `getStyleObjectFromCSS`, changes the
// object, and writes it back with `getCSSFromStyleObject`. Property test over
// styles of up to three declarations whose values are built from pieces that
// are easy to get wrong (quotes, parentheses, comments, `;`, `:`,
// backslashes), well formed or not:
//
// - parsing what was written gives back what was parsed;
// - a patched property reads back with its new value, and the others keep
//   theirs;
// - patching again with the same value writes the same string.
//
// Upstream draws the styles with fast-check (seed 42, 200 runs); Swift draws
// them from the same distributions with the seeded mulberry32, so the run is
// the same every time, without shrinking. Upstream's STYLE_ROUND_TRIP_RUNS
// override is not ported.

private let RUNS = 200

private let VALUE_PIECES = [
  "red", "Arial", "\"Courier New\"", "'A'", "12px", "url(a.png)", "calc(1px + 2px)",
  "!important", "\"", "'", "(", ")", ";", ":", " ", "\\", "/*c*/", "/*", "*/", "/", "*",
]

private let PROPERTIES = ["color", "font-family", "margin"]

/// `mulberry32(seed)`.
private func mulberry32(_ seed: UInt32) -> () -> Double {
  var a = seed
  return {
    a = a &+ 0x6d2b_79f5
    var t = a
    t = (t ^ (t >> 15)) &* (t | 1)
    t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
    return Double(t ^ (t >> 14)) / 4_294_967_296
  }
}

/// `styleArbitrary`: up to three declarations (`property: value`, the value
/// up to six pieces), joined with `; `.
private func styles(_ count: Int) -> [String] {
  let rnd = mulberry32(42)
  func pick(_ n: Int) -> Int { Int(rnd() * Double(n)) }
  return (0..<count).map { _ in
    (0..<pick(4)).map { _ in
      let property = PROPERTIES[pick(PROPERTIES.count)]
      let value = (0..<pick(7)).map { _ in VALUE_PIECES[pick(VALUE_PIECES.count)] }.joined()
      return "\(property): \(value)"
    }.joined(separator: "; ")
  }
}

private func patch(_ css: String, _ key: String, _ value: String) -> String {
  var styles = getStyleObjectFromCSS(css)
  styles[key] = value
  return getCSSFromStyleObject(styles)
}

@Suite struct StyleRoundTripPropertyTests {
  @Test(
    .upstream(
      "lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::style round trip > parsing what was written gives back what was parsed"
    ))
  func parsingWhatWasWrittenGivesBackWhatWasParsed() {
    for css in styles(RUNS) {
      let parsed = getStyleObjectFromCSS(css)
      #expect(getStyleObjectFromCSS(getCSSFromStyleObject(parsed)) == parsed, "\(css)")
    }
  }

  @Test(
    .upstream(
      "lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::style round trip > a patch reads back, keeps the other properties and is stable"
    ))
  func aPatchReadsBackKeepsTheOtherPropertiesAndIsStable() {
    for css in styles(RUNS) {
      var expected = getStyleObjectFromCSS(css)
      expected["color"] = "blue"
      let once = patch(css, "color", "blue")
      #expect(getStyleObjectFromCSS(once) == expected, "\(css)")
      #expect(patch(once, "color", "blue") == once, "\(css)")
    }
  }

  @Test(
    .upstream(
      "lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::$patchStyleText on a style left open at the end > font-family: \"Arial"
    ))
  func patchStyleTextOnAnOpenString() throws {
    try patchStyleTextOnAStyleLeftOpen("font-family: \"Arial")
  }

  @Test(
    .upstream(
      "lexical-selection/src/__tests__/unit/StyleRoundTrip.property.test.ts::$patchStyleText on a style left open at the end > background-image: url(a.png"
    ))
  func patchStyleTextOnAnOpenURL() throws {
    try patchStyleTextOnAStyleLeftOpen("background-image: url(a.png")
  }

  private func patchStyleTextOnAStyleLeftOpen(_ style: String) throws {
    let editor = try buildEditorFromExtensions(defineExtension(name: "style-round-trip"))
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try getRoot().append(
        createParagraphNode().append(createTextNode("hello").setStyle(style)))
    }
    var styles: [String] = []
    var seen: [String?] = []
    for color in ["red", "blue", "blue"] {
      try editor.update(discrete: true) {
        let text = try getRoot().getAllTextNodes()[0]
        try patchStyleText(
          text.select(0, text.getTextContentSize()),
          [
            "color": .compute { current, _ in
              seen.append(current)
              return color
            }
          ])
      }
      styles.append(try editor.read { try getRoot().getAllTextNodes()[0].getStyle() })
    }
    #expect(getStyleObjectFromCSS(styles[0])["color"] == "red")
    #expect(getStyleObjectFromCSS(styles[1])["color"] == "blue")
    // The patch function sees the color the previous patch wrote.
    #expect(seen == [nil, "red", "blue"])
    #expect(styles[2] == styles[1])
  }
}
