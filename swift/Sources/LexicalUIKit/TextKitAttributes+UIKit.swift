#if canImport(UIKit)
  import UIKit
  import LexicalTextKit

  // The theme's platform-neutral descriptors as UIKit attributes.

  extension TextKitColor {
    /// `color` as it resolves in the light user interface style, with its
    /// dark style's resolution as the dark variant when that differs, so a
    /// dynamic color, such as `.label`, an asset catalog color, or a
    /// SwiftUI `Color` through `UIColor(_:)`, still follows the appearance.
    /// Only those two are kept: a high-contrast variant draws as its
    /// regular one. The components are extended sRGB, as
    /// `getRed(_:green:blue:alpha:)` gives them, so a Display P3 color keeps
    /// its gamut. A pattern color has no components and is clear.
    public init(uiColor color: UIColor) {
      func resolved(_ style: UIUserInterfaceStyle) -> TextKitColor {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        if !color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
          .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        {
          (red, green, blue, alpha) = (0, 0, 0, 0)
        }
        return TextKitColor(red: red, green: green, blue: blue, alpha: alpha)
      }
      let light = resolved(.light)
      let dark = resolved(.dark)
      self = dark == light ? light : light.withDark(dark)
    }

    /// The color, or with a dark variant, a dynamic color that resolves to
    /// it in the dark user interface style.
    @MainActor
    var uiColor: UIColor {
      if let cached = uiColorCache[self] { return cached }
      let (r, g, b, a) = (red, green, blue, alpha)
      let color: UIColor =
        if let dark {
          UIColor { traits in
            traits.userInterfaceStyle == .dark
              ? UIColor(red: dark.red, green: dark.green, blue: dark.blue, alpha: dark.alpha)
              : UIColor(red: r, green: g, blue: b, alpha: a)
          }
        } else {
          UIColor(red: r, green: g, blue: b, alpha: a)
        }
      if uiColorCache.count < 256 { uiColorCache[self] = color }
      return color
    }
  }

  extension UIBezierPath {
    /// `rect` with `border`'s rounded corners, a radius no more than half
    /// its shorter side, as CSS draws a radius too large for its box.
    convenience init(roundedRect rect: CGRect, border: TextKitBorder) {
      let radius = max(0, min(border.cornerRadius, rect.width / 2, rect.height / 2))
      self.init(roundedRect: rect, cornerRadius: radius)
    }
  }

  /// CSS weights as `UIFont.Weight`.
  private func uiFontWeight(_ weight: Int) -> UIFont.Weight {
    switch weight {
    case ..<150: .ultraLight
    case ..<250: .thin
    case ..<350: .light
    case ..<450: .regular
    case ..<550: .medium
    case ..<650: .semibold
    case ..<750: .bold
    case ..<850: .heavy
    default: .black
    }
  }

  /// Each family's faces, by name, read once: reading a face's traits
  /// means creating it.
  @MainActor
  private var familyFaces: [String: [TextKitFontFace]] = [:]

  /// The face of `family` that CSS font matching picks for the weight and
  /// slant.
  @MainActor
  private func namedFont(family: String, weight: Int, italic: Bool, size: CGFloat) -> UIFont? {
    let faces =
      familyFaces[family]
      ?? UIFont.fontNames(forFamilyName: family).compactMap { name -> TextKitFontFace? in
        guard let font = UIFont(name: name, size: 12) else { return nil }
        let descriptor = font.fontDescriptor
        let traits = descriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        return TextKitFontFace(
          name: name, width: traits?[.width] as? Double ?? 0,
          weight: cssFontWeight(traits?[.weight] as? CGFloat ?? 0),
          italic: descriptor.symbolicTraits.contains(.traitItalic))
      }
    familyFaces[family] = faces
    return faces.match(weight: weight, italic: italic).flatMap { UIFont(name: $0.name, size: size) }
  }

  /// A `UIFont.Weight` as the nearest CSS weight.
  private func cssFontWeight(_ weight: CGFloat) -> Int {
    let weights: [(UIFont.Weight, Int)] = [
      (.ultraLight, 100), (.thin, 200), (.light, 300), (.regular, 400), (.medium, 500),
      (.semibold, 600), (.bold, 700), (.heavy, 800), (.black, 900),
    ]
    return weights.min { abs($0.0.rawValue - weight) < abs($1.0.rawValue - weight) }?.1 ?? 400
  }

  @MainActor
  private var uiColorCache: [TextKitColor: UIColor] = [:]

  @MainActor
  private var themeScaleCache: [UIContentSizeCategory: CGFloat] = [:]

  @MainActor
  private var paragraphStyleCache: [UIParagraphStyleKey: NSParagraphStyle] = [:]

  private struct UIParagraphStyleKey: Hashable {
    var attributes: TextKitParagraphAttributes
    var fontSize: CGFloat
    var scale: CGFloat
    var fontName: String
  }

  @MainActor
  private var fontCache: [TextKitFontKey: UIFont] = [:]

  private struct TextKitFontKey: Hashable {
    var family: [String]
    var size: Double
    var weight: Int
    var italic: Bool
    var contentSize: UIContentSizeCategory
  }

  extension TextKitTextAttributes {
    /// The first family of the list the system has, at the weight and
    /// slant; the system font when none is. Its size is the theme's at the
    /// default content size category, scaled for `contentSize` as body text
    /// is (Dynamic Type): a heading keeps its ratio to the body text.
    @MainActor
    func uiFont(_ contentSize: UIContentSizeCategory) -> UIFont {
      let key = TextKitFontKey(
        family: fontFamily, size: fontSize, weight: fontWeight, italic: italic,
        contentSize: contentSize)
      if let font = fontCache[key] { return font }
      let size = CGFloat(fontSize)
      let weight = uiFontWeight(fontWeight)
      var font: UIFont?
      for family in fontFamily {
        switch family.lowercased() {
        case "monospace": font = .monospacedSystemFont(ofSize: size, weight: weight)
        case "sans-serif", "system-ui": font = .systemFont(ofSize: size, weight: weight)
        case "serif":
          let system = UIFont.systemFont(ofSize: size, weight: weight)
          font = system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) }
        default:
          font = namedFont(family: family, weight: fontWeight, italic: italic, size: size)
        }
        if font != nil { break }
      }
      var result = font ?? .systemFont(ofSize: size, weight: weight)
      var traits = result.fontDescriptor.symbolicTraits
      if bold { traits.insert(.traitBold) }
      if italic { traits.insert(.traitItalic) }
      if traits != result.fontDescriptor.symbolicTraits,
        let descriptor = result.fontDescriptor.withSymbolicTraits(traits)
      {
        result = UIFont(descriptor: descriptor, size: size)
      }
      result = UIFontMetrics(forTextStyle: .body).scaledFont(
        for: result, compatibleWith: UITraitCollection(preferredContentSizeCategory: contentSize))
      fontCache[key] = result
      return result
    }

    @MainActor
    func uiAttributes(_ contentSize: UIContentSizeCategory) -> [NSAttributedString.Key: Any] {
      var attributes: [NSAttributedString.Key: Any] = [
        .font: uiFont(contentSize), .foregroundColor: foregroundColor.uiColor,
      ]
      if let backgroundColor { attributes[.backgroundColor] = backgroundColor.uiColor }
      if underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
      if strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
      if baselineOffset != 0 {
        attributes[.baselineOffset] = baselineOffset * contentSize.themeScale
      }
      if tracking != 0 { attributes[.tracking] = tracking * contentSize.themeScale }
      return attributes
    }
  }

  extension UIContentSizeCategory {
    /// How much Dynamic Type scales the theme at this category: body
    /// text's size here over its size at the default category. The theme's
    /// fonts scale by it (`uiFont(_:)`), and so do its lengths (indents,
    /// paragraph spacing, list markers, quote bars, code boxes and rules),
    /// so a document keeps its proportions at every text size.
    @MainActor
    var themeScale: CGFloat {
      if let cached = themeScaleCache[self] { return cached }
      let scale =
        UIFontMetrics(forTextStyle: .body).scaledValue(
          for: 100, compatibleWith: UITraitCollection(preferredContentSizeCategory: self)) / 100
      themeScaleCache[self] = scale
      return scale
    }
  }

  extension TextKitListMarkerLayout {
    /// The layout with its lengths `scale` times as long.
    func scaled(by scale: CGFloat) -> Self {
      var layout = self
      layout.headIndent *= scale
      if case .points(let side) = layout.checkbox?.size {
        layout.checkbox?.size = .points(side * scale)
      }
      layout.checkbox?.border?.width *= scale
      layout.checkbox?.border?.cornerRadius *= scale
      return layout
    }
  }

  extension TextKitBlockBar {
    func scaled(by scale: CGFloat) -> Self {
      var bar = self
      bar.offset *= scale
      bar.width *= scale
      return bar
    }
  }

  extension TextKitBlockBoxLayout {
    func scaled(by scale: CGFloat) -> Self {
      var layout = self
      layout.box.offset *= scale
      layout.box.paddingTop *= scale
      layout.box.paddingBottom *= scale
      layout.box.gutter?.width *= scale
      layout.box.gutter?.padding *= scale
      layout.box.gutter?.borderWidth *= scale
      layout.box.border?.width *= scale
      layout.box.border?.cornerRadius *= scale
      return layout
    }
  }

  extension TextKitRule {
    func scaled(by scale: CGFloat) -> Self {
      var rule = self
      rule.thickness *= scale
      rule.padding *= scale
      rule.margin *= scale
      rule.selectedOutlineWidth *= scale
      return rule
    }
  }

  extension TextKitParagraphAttributes {
    /// The paragraph style of a block whose text is in `font`, with the
    /// theme's indent and spacing `scale` times as long (Dynamic Type). A
    /// CSS `line-height` number is that many times the font size: the line
    /// is at least that tall, and its text is centered in it by
    /// `CenteredLineLayoutFragment`. A `tab-size` is that many of the
    /// font's spaces.
    @MainActor
    func uiParagraphStyle(font: UIFont, scale: CGFloat) -> NSParagraphStyle {
      let fontSize = font.pointSize
      let key = UIParagraphStyleKey(
        attributes: self, fontSize: fontSize, scale: scale,
        fontName: tabSize == nil ? "" : font.fontName)
      if let cached = paragraphStyleCache[key] { return cached }
      let style = NSMutableParagraphStyle()
      let isRTL = writingDirection == .rightToLeft
      style.alignment =
        switch alignment {
        case .natural: .natural
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        // `end` is the side opposite the writing direction's start.
        case .end: isRTL ? .left : .right
        }
      style.baseWritingDirection =
        switch writingDirection {
        case .natural: .natural
        case .leftToRight: .leftToRight
        case .rightToLeft: .rightToLeft
        }
      style.firstLineHeadIndent = headIndent * scale
      style.headIndent = headIndent * scale
      style.paragraphSpacingBefore = spacingBefore * scale
      style.paragraphSpacing = spacingAfter * scale
      if let lineHeightMultiple { style.minimumLineHeight = lineHeightMultiple * fontSize }
      if let tabSize {
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        style.tabStops = []
        style.defaultTabInterval = tabSize * space
      }
      let immutable = (style.copy() as? NSParagraphStyle) ?? style
      if paragraphStyleCache.count < 256 { paragraphStyleCache[key] = immutable }
      return immutable
    }
  }

  extension TextKitStyledEdit {
    /// The edit's text with its runs' attributes, and `base` elsewhere (the
    /// separators).
    @MainActor
    func attributedString(
      base: [NSAttributedString.Key: Any], contentSize: UIContentSizeCategory
    ) -> NSAttributedString {
      let result = NSMutableAttributedString(string: edit.string, attributes: base)
      for run in runs where run.range.length > 0 {
        result.addAttributes(
          run.attributes.uiAttributes(contentSize),
          range: NSRange(location: run.range.location - edit.location, length: run.range.length))
      }
      return result
    }
  }
#endif
