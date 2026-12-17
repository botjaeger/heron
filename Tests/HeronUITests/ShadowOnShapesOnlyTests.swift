import Testing

@testable import HeronUI

/// Class: a paper shadow on whole content. `.background(fill, in: shape).paperShadow()` shadows
/// every glyph, line and chart inside, and SwiftUI recomputes it for every frame the content moves:
/// the Heron window's page sheet did that around its ScrollView, so every page lagged when
/// scrolled. A shadow is drawn on a shape behind the content (`paperSheet`, or a shape's own
/// `.fill(...).paperShadow()`), never on the content itself.
@Suite struct ShadowOnShapesOnlyTests {
    @Test func everyShadowSitsOnAShape() {
        let shapes = ["RoundedRectangle(", "Rectangle(", "Circle(", "Capsule("]
        for file in sourceFiles("HeronUI") {
            let lines = file.text.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() where line.contains(".paperShadow(") {
                if line.contains("func paperShadow") { continue }
                // The shape this shadow belongs to: on its own line, or the chain started just above.
                let near = lines[max(0, i - 2)...i].joined(separator: "\n")
                let onShape = shapes.contains { near.contains($0) } && near.contains(".fill(")
                #expect(onShape, "HeronUI/\(file.name):\(i + 1) shadows content: use paperSheet(_:)")
            }
        }
    }
}
